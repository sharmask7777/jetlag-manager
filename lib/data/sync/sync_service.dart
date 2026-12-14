import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart';
import 'package:jetlag_manager/core/plan_controller.dart';
import 'package:jetlag_manager/core/time/tz_resolver.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/repository_support.dart';
import 'package:jetlag_manager/data/sync/api_client.dart';

/// Typed sync failure (offline / unauthenticated / server error). Sync is
/// offline-first: callers catch this and show "will retry", never an
/// uncaught crash — queued outbox rows stay put with backoff applied.
final class SyncUnavailable implements Exception {
  const new(this.message);

  final String message;

  @override
  String toString() => 'SyncUnavailable: $message';
}

/// In-memory sync cursor store.
///
/// Limitation (documented follow-up): the cursor is NOT persisted — the
/// §3.2 schema has no key-value table and this task does not silently add
/// one. After an app restart the cursor is null, which the §4.2 contract
/// treats as "changes since epoch", so the server replays changes and the
/// revision guard in the apply path makes replays idempotent. Persisting
/// the cursor (e.g. a settings table in a future schema version) removes
/// the replay cost.
final class InMemorySyncCursorStore {
  /// Current sync cursor; null before the first successful round (and
  /// after a restart — see the class docs on replay semantics).
  String? cursor;
}

/// Outcome of one [SyncService.pushOutbox] round.
final class SyncPushResult {
  const new({
    required this.appliedCount,
    required this.lwwConflictCount,
    required this.tripConflictCount,
    required this.failedCount,
    required this.serverChangesApplied,
    required this.conflictedTripIds,
    required this.newCursor,
  });

  /// Mutations the server applied (outbox rows deleted).
  final int appliedCount;

  /// LWW-entity conflicts (PROFILE/ADHERENCE/SURVEY): the local mutation
  /// was dropped and the server revision recorded as the new base.
  final int lwwConflictCount;

  /// TRIP conflicts retained in the outbox for explicit resolution.
  final int tripConflictCount;

  /// Mutations left pending with backoff (unknown/missing server verdict).
  final int failedCount;

  /// `server_changes` from the same response applied locally.
  final int serverChangesApplied;

  /// Entity ids of trips whose push conflicted (the retention surface).
  final List<String> conflictedTripIds;

  /// Cursor after this round (echoes the store when the server sent none).
  final String? newCursor;
}

/// Outcome of one [SyncService.pullChanges] round.
final class SyncPullResult {
  const new({required this.appliedCount, required this.skippedCount, required this.cursor});

  final int appliedCount;
  final int skippedCount;
  final String? cursor;
}

/// Offline-first delta sync (§4.2): push the `sync_outbox` queue and pull
/// server changes. Implementations throw [SyncUnavailable] (typed) on
/// transport failure, missing configuration, or missing auth — never a
/// fake success.
abstract interface class SyncService {
  /// Pushes every eligible outbox row (`next_retry_utc_ms <= now`) in
  /// creation order as one batched `POST /api/v1/sync`, applies the
  /// response's `server_changes`, and advances the stored cursor.
  Future<SyncPushResult> pushOutbox();

  /// Pulls server changes since [cursor] (null = stored cursor, else
  /// since epoch). §4.2 defines no standalone pull GET: this rides
  /// `POST /api/v1/sync` with an empty mutation list.
  Future<SyncPullResult> pullChanges(String? cursor);

  /// Fire-and-forget anonymous survey telemetry (§4.4): uploads each
  /// not-yet-sent local survey as `{severity, adherence, usedMelatonin,
  /// submittedAt}` only (no notes, ids, or profile data). Returns the
  /// number uploaded; returns 0 (never throws) when unconfigured,
  /// offline, or when everything was already sent by this instance.
  /// The §3.2 schema has no telemetry-sent flag, so de-duplication is
  /// in-memory per service instance (a restart may re-upload; the
  /// payload is aggregate-only by design).
  Future<int> pushSurveyTelemetry();
}

/// The production/isolate default when no backend is configured
/// (`JETLAG_API_BASE_URL` unset): every operation is typed-unavailable
/// and telemetry is a quiet no-op — the app simply stays offline.
final class OfflineSyncService implements SyncService {
  const new();

  @override
  Future<SyncPushResult> pushOutbox() async {
    throw const SyncUnavailable('sync is not configured (no JETLAG_API_BASE_URL)');
  }

  @override
  Future<SyncPullResult> pullChanges(String? cursor) async {
    throw const SyncUnavailable('sync is not configured (no JETLAG_API_BASE_URL)');
  }

  @override
  Future<int> pushSurveyTelemetry() async => 0;
}

/// Exponential backoff after [retryCount] failures: 30 s doubling
/// (30 s, 60 s, 120 s, …) capped at 1 h.
int syncBackoffDelayMs(int retryCount) {
  final exponent = (retryCount - 1).clamp(0, 10);
  final delayMs = 30000 << exponent;
  return delayMs > 3600000 ? 3600000 : delayMs;
}

/// Dio-backed [SyncService] (§4.2).
///
/// Behaviour, precisely:
///
/// * **Auth/configuration**: empty [baseUrl] or a null/empty token from
///   [authTokenProvider] throws [SyncUnavailable] before any HTTP call —
///   user-data sync is never sent unauthenticated and never faked.
/// * **Request**: one `POST /api/v1/sync` with every eligible outbox row
///   (creation order), `device_id`, the stored `last_sync_cursor`, and
///   per-mutation `{outbox_id, idempotency_key (= outbox id), entity_type,
///   entity_id, operation, base_revision, payload}`. `base_revision` is
///   the Task 7 payload's local `revision` minus one (0 for the first
///   write; ADHERENCE/SURVEY payloads carry no revision and use 0).
///   Payloads are translated from the drift `toJson()` shapes stored by
///   Task 7 repositories to the snake_case §4.2 shape; TRIP payloads gain
///   the spec's `legs` array from the local legs table.
/// * **Headers**: §4 common headers via [apiHeaders]; the
///   `Idempotency-Key` header is the single mutation's outbox id for a
///   one-mutation batch, else a fresh UUIDv7 per attempt (per-mutation
///   idempotency rides in `idempotency_key` in the body).
/// * **APPLIED**: outbox row deleted; local entity `revision` adopts
///   `new_revision` when it is strictly greater (never rewinds).
/// * **CONFLICT_REVISION_MISMATCH** (per-mutation result, or an
///   attributable 409 envelope): LWW entities (PROFILE, ADHERENCE,
///   SURVEY) drop the local mutation — row deleted, server revision
///   recorded on the local entity as the new base for the next write.
///   TRIP conflicts keep the local fork: the outbox row is retained with
///   backoff and surfaced via [SyncPushResult.conflictedTripIds] (the
///   §3.2 schema has no conflict-flag column; retention in the outbox
///   plus the result count is the surface). Local trip data is NOT
///   overwritten by the server object.
/// * **Failures**: transport errors, HTTP 5xx, and unattributable 4xx
///   increment `retry_count` and set `next_retry_utc_ms =
///   now + syncBackoffDelayMs(retry_count)` on every attempted row, then
///   throw [SyncUnavailable]. Rows whose verdict is missing/unknown get
///   the same backoff without throwing.
/// * **Server changes** (push response and pull alike): PROFILE/TRIP
///   upserts applied by revision guard (strictly newer wins) as direct
///   writes — NOT via the repositories, whose transactional outbox
///   enqueue would echo the pulled change straight back. TRIP legs are
///   replaced only when the payload legs carry dual-store UTC fields;
///   spec-minimal legs (walls only, no zones/offsets) leave local legs
///   untouched (documented limitation). Other entity types are skipped.
final class DioSyncService implements SyncService {
  new({
    required this.baseUrl,
    required this.db,
    this.authTokenProvider,
    Dio? dio,
    NowUtcMsProvider? nowUtcMs,
    InMemorySyncCursorStore? cursorStore,
    String? deviceId,
    this.engineVersion = planEngineVersion,
    this.tzdataVersion = bundledTzdataVersion,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               baseUrl: baseUrl,
               connectTimeout: const Duration(seconds: 10),
               receiveTimeout: const Duration(seconds: 30),
             ),
           ),
       _nowUtcMs = nowUtcMs ?? systemNowUtcMs,
       _cursorStore = cursorStore ?? InMemorySyncCursorStore(),
       _deviceId = deviceId ?? newUuidV7();

  final String baseUrl;
  final AppDatabase db;
  final AuthTokenProvider? authTokenProvider;
  final String engineVersion;
  final String tzdataVersion;
  final Dio _dio;
  final NowUtcMsProvider _nowUtcMs;
  final InMemorySyncCursorStore _cursorStore;
  final String _deviceId;
  final Set<String> _telemetrySentIds = {};

  bool get _configured => baseUrl.trim().isNotEmpty;

  /// The §4.2 gate: configured base URL AND an auth token, else typed
  /// unavailable without touching the network.
  String _requireToken() {
    if (!_configured) {
      throw const SyncUnavailable('sync is not configured (no JETLAG_API_BASE_URL)');
    }
    final token = authTokenProvider?.call();
    if (token == null || token.isEmpty) {
      throw const SyncUnavailable('sync requires authentication (no token configured)');
    }
    return token;
  }

  @override
  Future<SyncPushResult> pushOutbox() async {
    final token = _requireToken();
    final now = _nowUtcMs();
    final rows = await _eligibleRows(now);
    if (rows.isEmpty) {
      return SyncPushResult(
        appliedCount: 0,
        lwwConflictCount: 0,
        tripConflictCount: 0,
        failedCount: 0,
        serverChangesApplied: 0,
        conflictedTripIds: const [],
        newCursor: _cursorStore.cursor,
      );
    }
    final mutations = <Map<String, dynamic>>[];
    for (final row in rows) {
      mutations.add(await _mutationFor(row));
    }
    final outcome = await _postSync(
      token: token,
      cursor: _cursorStore.cursor,
      mutations: mutations,
      attempted: rows,
    );
    final resolved = await _applyMutationResults(outcome.body, rows, outcome.backedOffIds);
    final changes = await _applyServerChanges(_listField(outcome.body, 'server_changes'));
    final newCursor = _advanceCursor(outcome.body);
    return SyncPushResult(
      appliedCount: resolved.applied,
      lwwConflictCount: resolved.lwwConflicts,
      tripConflictCount: resolved.tripConflicts,
      failedCount: rows.length - resolved.resolvedIds.length,
      serverChangesApplied: changes.applied,
      conflictedTripIds: resolved.conflictedTripIds,
      newCursor: newCursor,
    );
  }

  @override
  Future<SyncPullResult> pullChanges(String? cursor) async {
    final token = _requireToken();
    final effectiveCursor = cursor ?? _cursorStore.cursor;
    final outcome = await _postSync(
      token: token,
      cursor: effectiveCursor,
      mutations: const [],
      attempted: const [],
    );
    final changes = await _applyServerChanges(_listField(outcome.body, 'server_changes'));
    final newCursor = _advanceCursor(outcome.body);
    return SyncPullResult(
      appliedCount: changes.applied,
      skippedCount: changes.skipped,
      cursor: newCursor ?? effectiveCursor,
    );
  }

  @override
  Future<int> pushSurveyTelemetry() async {
    if (!_configured) {
      return 0;
    }
    final rows = await db.select(db.postTripSurveys).get();
    final pending = [
      for (final row in rows)
        if (!_telemetrySentIds.contains(row.id)) row,
    ];
    if (pending.isEmpty) {
      return 0;
    }
    final payload = <String, dynamic>{
      'surveys': [
        for (final row in pending)
          <String, dynamic>{
            'severity': row.jetLagSeverity,
            'adherence': row.selfAdherencePct,
            'usedMelatonin': row.usedMelatonin == 1,
            'submittedAt': row.submittedAtUtcMs,
          },
      ],
    };
    try {
      await _dio.post<dynamic>(
        '/api/v1/telemetry/surveys',
        data: payload,
        options: Options(
          headers: apiHeaders(engineVersion: engineVersion, tzdataVersion: tzdataVersion),
        ),
      );
    } on DioException {
      // Fire-and-forget (§4.4): stay unsent for a future attempt/session.
      return 0;
    }
    _telemetrySentIds.addAll([for (final row in pending) row.id]);
    return pending.length;
  }

  Future<List<SyncOutboxData>> _eligibleRows(int nowMs) {
    return (db.select(db.syncOutbox)
          ..where((row) => row.nextRetryUtcMs.isSmallerOrEqualValue(nowMs))
          ..orderBy([(row) => OrderingTerm.asc(row.createdAtUtcMs)]))
        .get();
  }

  String? _advanceCursor(Map<String, dynamic> body) {
    final cursor = _stringValue(body['new_sync_cursor']);
    if (cursor != null) {
      _cursorStore.cursor = cursor;
    }
    return cursor;
  }

  /// One POST /sync attempt. Returns the decoded 200 body plus the ids
  /// already backed off (the attributable-409 path backs off every other
  /// attempted row because the server rejected the batch as a whole).
  /// Transport/5xx/other-4xx: backs off every attempted row, then throws
  /// [SyncUnavailable].
  Future<({Map<String, dynamic> body, Set<String> backedOffIds})> _postSync({
    required String token,
    required String? cursor,
    required List<Map<String, dynamic>> mutations,
    required List<SyncOutboxData> attempted,
  }) async {
    final body = <String, dynamic>{
      'device_id': _deviceId,
      'last_sync_cursor': cursor,
      'mutations': mutations,
    };
    try {
      final response = await _dio.post<dynamic>(
        '/api/v1/sync',
        data: body,
        options: Options(
          headers: apiHeaders(
            authToken: token,
            idempotencyKey: mutations.length == 1
                ? mutations.single['outbox_id']?.toString()
                : newUuidV7(),
            engineVersion: engineVersion,
            tzdataVersion: tzdataVersion,
          ),
        ),
      );
      final decoded = _mapValue(response.data);
      if (decoded == null) {
        await _backoffRows(attempted);
        throw const SyncUnavailable('malformed sync response');
      }
      return (body: decoded, backedOffIds: const <String>{});
    } on DioException catch (error) {
      final conflict = _attributableConflict(error, attempted);
      if (conflict != null) {
        return await conflict;
      }
      await _backoffRows(attempted);
      throw SyncUnavailable(_failureMessage(error));
    }
  }

  /// A 409 CONFLICT_REVISION_MISMATCH envelope that names its outbox row:
  /// back off every other attempted row and synthesise the per-mutation
  /// conflict result the 200 path would have returned.
  Future<({Map<String, dynamic> body, Set<String> backedOffIds})>? _attributableConflict(
    DioException error,
    List<SyncOutboxData> attempted,
  ) {
    if (error.response?.statusCode != 409) {
      return null;
    }
    final envelope = _mapValue(error.response?.data);
    final apiError = _mapValue(envelope?['error']);
    if (_stringValue(apiError?['code']) != 'CONFLICT_REVISION_MISMATCH') {
      return null;
    }
    final details = _mapValue(apiError?['details']);
    final outboxId = _stringValue(details?['outbox_id']);
    if (outboxId == null || !attempted.any((row) => row.id == outboxId)) {
      return null;
    }
    final others = [
      for (final row in attempted)
        if (row.id != outboxId) row,
    ];
    return _backoffOthers(others, outboxId, _intValue(details?['server_revision']));
  }

  Future<({Map<String, dynamic> body, Set<String> backedOffIds})> _backoffOthers(
    List<SyncOutboxData> others,
    String conflictedOutboxId,
    int? serverRevision,
  ) async {
    await _backoffRows(others);
    return (
      body: <String, dynamic>{
        'new_sync_cursor': _cursorStore.cursor,
        'mutation_results': [
          <String, dynamic>{
            'outbox_id': conflictedOutboxId,
            'status': 'CONFLICT_REVISION_MISMATCH',
            'server_revision': serverRevision,
          },
        ],
        'server_changes': <dynamic>[],
      },
      backedOffIds: <String>{for (final row in others) row.id},
    );
  }

  String _failureMessage(DioException error) {
    final status = error.response?.statusCode;
    if (status != null) {
      return 'sync failed with HTTP $status';
    }
    return 'sync unavailable (network error)';
  }

  /// Applies per-mutation verdicts; rows with no/unknown verdict (and not
  /// already backed off by the 409 path) are backed off as failed.
  Future<
    ({
      int applied,
      int lwwConflicts,
      int tripConflicts,
      Set<String> resolvedIds,
      List<String> conflictedTripIds,
    })
  >
  _applyMutationResults(
    Map<String, dynamic> body,
    List<SyncOutboxData> rows,
    Set<String> backedOffIds,
  ) async {
    final byId = <String, SyncOutboxData>{for (final row in rows) row.id: row};
    var applied = 0;
    var lwwConflicts = 0;
    var tripConflicts = 0;
    final resolvedIds = <String>{};
    final conflictedTripIds = <String>[];
    for (final raw in _listField(body, 'mutation_results')) {
      final outcome = await _applyOneResult(_mapValue(raw), byId, resolvedIds);
      switch (outcome.outcome) {
        case _ResultOutcome.applied:
          applied++;
        case _ResultOutcome.lwwConflict:
          lwwConflicts++;
        case _ResultOutcome.tripConflict:
          tripConflicts++;
          if (outcome.tripId != null) {
            conflictedTripIds.add(outcome.tripId!);
          }
        case _ResultOutcome.ignored:
          break;
      }
    }
    final leftover = [
      for (final row in rows)
        if (!resolvedIds.contains(row.id) && !backedOffIds.contains(row.id)) row,
    ];
    await _backoffRows(leftover);
    return (
      applied: applied,
      lwwConflicts: lwwConflicts,
      tripConflicts: tripConflicts,
      resolvedIds: resolvedIds,
      conflictedTripIds: conflictedTripIds,
    );
  }

  Future<({_ResultOutcome outcome, String? tripId})> _applyOneResult(
    Map<String, dynamic>? resultMap,
    Map<String, SyncOutboxData> byId,
    Set<String> resolvedIds,
  ) async {
    const ignored = (outcome: _ResultOutcome.ignored, tripId: null);
    if (resultMap == null) {
      return ignored;
    }
    final outboxId = _stringValue(resultMap['outbox_id']);
    final row = outboxId == null ? null : byId[outboxId];
    if (row == null) {
      return ignored;
    }
    final status = _stringValue(resultMap['status']);
    if (status == 'APPLIED') {
      resolvedIds.add(row.id);
      await _deleteOutboxRow(row.id);
      await _adoptRevision(row, _intValue(resultMap['new_revision']));
      return (outcome: _ResultOutcome.applied, tripId: null);
    }
    if (status == 'CONFLICT_REVISION_MISMATCH') {
      return await _applyConflict(row, resultMap, resolvedIds);
    }
    return ignored;
  }

  Future<({_ResultOutcome outcome, String? tripId})> _applyConflict(
    SyncOutboxData row,
    Map<String, dynamic> resultMap,
    Set<String> resolvedIds,
  ) async {
    resolvedIds.add(row.id);
    if (row.entityType == 'TRIP') {
      // Server-wins-with-local-fork (§4.2): keep the local mutation
      // queued (backed off) and visible via conflictedTripIds.
      await _backoffRow(row);
      return (outcome: _ResultOutcome.tripConflict, tripId: row.entityId);
    }
    // LWW (profile/adherence/survey): drop the local mutation, record
    // the server revision as the new base for the next local write.
    await _deleteOutboxRow(row.id);
    await _adoptRevision(row, _conflictServerRevision(resultMap));
    return (outcome: _ResultOutcome.lwwConflict, tripId: null);
  }

  int? _conflictServerRevision(Map<String, dynamic> resultMap) {
    final direct = _intValue(resultMap['server_revision']);
    if (direct != null) {
      return direct;
    }
    return _intValue(_mapValue(resultMap['details'])?['server_revision']);
  }

  Future<void> _deleteOutboxRow(String id) async {
    await (db.delete(db.syncOutbox)..where((row) => row.id.equals(id))).go();
  }

  /// Monotone revision adoption: only ever moves the local counter up.
  Future<void> _adoptRevision(SyncOutboxData row, int? newRevision) async {
    if (newRevision == null) {
      return;
    }
    if (row.entityType == 'PROFILE') {
      final current = await _profileById(row.entityId);
      if (current != null && newRevision > current.revision) {
        await (db.update(db.userProfiles)..where((t) => t.id.equals(row.entityId))).write(
          UserProfilesCompanion(revision: Value(newRevision)),
        );
      }
    } else if (row.entityType == 'TRIP') {
      final current = await _tripById(row.entityId);
      if (current != null && newRevision > current.revision) {
        await (db.update(db.trips)..where((t) => t.id.equals(row.entityId))).write(
          TripsCompanion(revision: Value(newRevision)),
        );
      }
    }
  }

  Future<void> _backoffRows(List<SyncOutboxData> rows) async {
    for (final row in rows) {
      await _backoffRow(row);
    }
  }

  Future<void> _backoffRow(SyncOutboxData row) async {
    final retryCount = row.retryCount + 1;
    final nextRetry = _nowUtcMs() + syncBackoffDelayMs(retryCount);
    await (db.update(db.syncOutbox)..where((t) => t.id.equals(row.id))).write(
      SyncOutboxCompanion(retryCount: Value(retryCount), nextRetryUtcMs: Value(nextRetry)),
    );
  }

  Future<Map<String, dynamic>> _mutationFor(SyncOutboxData row) async {
    final payload = _decodePayload(row.payloadJson);
    final specPayload = switch (row.entityType) {
      'PROFILE' => _profilePayload(payload),
      'TRIP' => await _tripPayload(row.entityId, payload),
      'SURVEY' => _surveyPayload(payload),
      _ => payload,
    };
    return <String, dynamic>{
      'outbox_id': row.id,
      'idempotency_key': row.id,
      'entity_type': row.entityType,
      'entity_id': row.entityId,
      'operation': row.operation,
      'base_revision': _baseRevision(row, payload),
      'payload': specPayload,
    };
  }

  int _baseRevision(SyncOutboxData row, Map<String, dynamic> payload) {
    if (row.entityType != 'PROFILE' && row.entityType != 'TRIP') {
      return 0;
    }
    final revision = _intValue(payload['revision']) ?? 1;
    return revision > 0 ? revision - 1 : 0;
  }

  Map<String, dynamic> _profilePayload(Map<String, dynamic> p) => <String, dynamic>{
    'sleep_start_min': _payloadInt(p, 'sleep_start_min', 'sleepStartMin'),
    'sleep_end_min': _payloadInt(p, 'sleep_end_min', 'sleepEndMin'),
    'chronotype': _payloadString(p, 'chronotype', 'chronotype'),
    'age_years': _payloadInt(p, 'age_years', 'ageYears'),
    'sex': _payloadString(p, 'sex', 'sex'),
    'caffeine_metabolism': _payloadString(p, 'caffeine_metabolism', 'caffeineMetabolism'),
    'default_use_melatonin': _payloadFlagBool(p, 'default_use_melatonin', 'defaultUseMelatonin'),
    'melatonin_consent_utc_ms': _payloadInt(p, 'melatonin_consent_utc_ms', 'melatoninConsentUtc'),
    'default_use_caffeine': _payloadFlagBool(p, 'default_use_caffeine', 'defaultUseCaffeine'),
    'default_use_pre_travel': _payloadFlagBool(p, 'default_use_pre_travel', 'defaultUsePreTravel'),
    'default_use_naps': _payloadFlagBool(p, 'default_use_naps', 'defaultUseNaps'),
    'display_tz_mode': _payloadString(p, 'display_tz_mode', 'displayTzMode'),
    'updated_at_utc_ms': _payloadInt(p, 'updated_at_utc_ms', 'updatedAtUtcMs'),
  };

  Map<String, dynamic> _surveyPayload(Map<String, dynamic> p) => <String, dynamic>{
    'plan_id': _payloadString(p, 'plan_id', 'planId'),
    'jet_lag_severity': _payloadInt(p, 'jet_lag_severity', 'jetLagSeverity'),
    'self_adherence_pct': _payloadInt(p, 'self_adherence_pct', 'selfAdherencePct'),
    'used_melatonin': _payloadFlagBool(p, 'used_melatonin', 'usedMelatonin'),
    'notes': _payloadString(p, 'notes', 'notes'),
    'submitted_at_utc_ms': _payloadInt(p, 'submitted_at_utc_ms', 'submittedAtUtcMs'),
  };

  Future<Map<String, dynamic>> _tripPayload(String tripId, Map<String, dynamic> p) async {
    final legs = await _legsForTrip(tripId);
    return <String, dynamic>{
      'title': _payloadString(p, 'title', 'title'),
      'status': _payloadString(p, 'status', 'status'),
      'home_iana_tz': _payloadString(p, 'home_iana_tz', 'homeIanaTz'),
      'profile_id': _payloadString(p, 'profile_id', 'profileId'),
      'created_at_utc_ms': _payloadInt(p, 'created_at_utc_ms', 'createdAtUtcMs'),
      'updated_at_utc_ms': _payloadInt(p, 'updated_at_utc_ms', 'updatedAtUtcMs'),
      'deleted_at_utc_ms': _payloadInt(p, 'deleted_at_utc_ms', 'deletedAtUtcMs'),
      'legs': [for (final leg in legs) _specLeg(leg)],
    };
  }

  Map<String, dynamic> _specLeg(FlightLeg leg) => <String, dynamic>{
    'id': leg.id,
    'leg_order': leg.legOrder,
    'origin_iata': leg.originIata,
    'dest_iata': leg.destIata,
    'carrier_iata': leg.carrierIata,
    'flight_number': leg.flightNumber,
    'dep_local_wall': leg.depLocalWall,
    'arr_local_wall': leg.arrLocalWall,
    'dep_utc_ms': leg.depUtcMs,
    'arr_utc_ms': leg.arrUtcMs,
    'dep_tz_offset_min': leg.depTzOffsetMin,
    'arr_tz_offset_min': leg.arrTzOffsetMin,
    'tzdata_version': leg.tzdataVersion,
    'status': leg.status,
  };

  Future<({int applied, int skipped})> _applyServerChanges(List<dynamic> changes) async {
    var applied = 0;
    var skipped = 0;
    for (final raw in changes) {
      final ok = await _applyServerChange(_mapValue(raw));
      if (ok) {
        applied++;
      } else {
        skipped++;
      }
    }
    return (applied: applied, skipped: skipped);
  }

  Future<bool> _applyServerChange(Map<String, dynamic>? change) async {
    if (change == null) {
      return false;
    }
    final entityType = _stringValue(change['entity_type']);
    final entityId = _stringValue(change['entity_id']);
    if (entityType == null || entityId == null) {
      return false;
    }
    final payload = _mapValue(change['payload']) ?? const <String, dynamic>{};
    final revision = _intValue(change['revision']) ?? _intValue(payload['revision']) ?? 0;
    if (entityType == 'PROFILE') {
      return await _applyProfileChange(entityId, revision, payload);
    }
    if (entityType == 'TRIP') {
      return await _applyTripChange(entityId, revision, payload);
    }
    return false;
  }

  /// Direct write (no outbox enqueue — repositories would echo the pull).
  Future<bool> _applyProfileChange(
    String entityId,
    int revision,
    Map<String, dynamic> payload,
  ) async {
    final existing = await _profileById(entityId);
    if (revision <= (existing?.revision ?? 0)) {
      return false;
    }
    final sleepStart =
        _payloadInt(payload, 'sleep_start_min', 'sleepStartMin') ?? existing?.sleepStartMin;
    final sleepEnd = _payloadInt(payload, 'sleep_end_min', 'sleepEndMin') ?? existing?.sleepEndMin;
    final chronotype = _payloadString(payload, 'chronotype', 'chronotype') ?? existing?.chronotype;
    final ageYears = _payloadInt(payload, 'age_years', 'ageYears') ?? existing?.ageYears;
    final sex = _payloadString(payload, 'sex', 'sex') ?? existing?.sex;
    if (sleepStart == null || sleepEnd == null || chronotype == null) {
      return false;
    }
    if (ageYears == null || sex == null) {
      return false;
    }
    final companion = UserProfilesCompanion.insert(
      id: entityId,
      sleepStartMin: sleepStart,
      sleepEndMin: sleepEnd,
      chronotype: chronotype,
      ageYears: ageYears,
      sex: sex,
      caffeineMetabolism: Value(
        _payloadString(payload, 'caffeine_metabolism', 'caffeineMetabolism') ??
            existing?.caffeineMetabolism ??
            'NORMAL',
      ),
      defaultUseMelatonin: Value(
        _payloadFlag(payload, 'default_use_melatonin', 'defaultUseMelatonin') ??
            existing?.defaultUseMelatonin ??
            0,
      ),
      melatoninConsentUtc: Value(
        _payloadInt(payload, 'melatonin_consent_utc_ms', 'melatoninConsentUtc') ??
            existing?.melatoninConsentUtc,
      ),
      defaultUseCaffeine: Value(
        _payloadFlag(payload, 'default_use_caffeine', 'defaultUseCaffeine') ??
            existing?.defaultUseCaffeine ??
            1,
      ),
      defaultUsePreTravel: Value(
        _payloadFlag(payload, 'default_use_pre_travel', 'defaultUsePreTravel') ??
            existing?.defaultUsePreTravel ??
            1,
      ),
      defaultUseNaps: Value(
        _payloadFlag(payload, 'default_use_naps', 'defaultUseNaps') ??
            existing?.defaultUseNaps ??
            1,
      ),
      displayTzMode: Value(
        _payloadString(payload, 'display_tz_mode', 'displayTzMode') ??
            existing?.displayTzMode ??
            'AUTO',
      ),
      revision: Value(revision),
      updatedAtUtcMs: _payloadInt(payload, 'updated_at_utc_ms', 'updatedAtUtcMs') ?? _nowUtcMs(),
    );
    if (existing == null) {
      await db.into(db.userProfiles).insert(companion);
    } else {
      await (db.update(db.userProfiles)..where((row) => row.id.equals(entityId))).write(companion);
    }
    return true;
  }

  /// Direct write (no outbox enqueue). Legs are replaced only when the
  /// payload legs carry the dual-store UTC fields; spec-minimal
  /// walls-only legs leave the local leg set untouched.
  Future<bool> _applyTripChange(String entityId, int revision, Map<String, dynamic> payload) async {
    final existing = await _tripById(entityId);
    if (revision <= (existing?.revision ?? 0)) {
      return false;
    }
    final title = _payloadString(payload, 'title', 'title') ?? existing?.title;
    final status = _payloadString(payload, 'status', 'status') ?? existing?.status;
    final homeIanaTz =
        _payloadString(payload, 'home_iana_tz', 'homeIanaTz') ?? existing?.homeIanaTz;
    final profileId = _payloadString(payload, 'profile_id', 'profileId') ?? existing?.profileId;
    if (title == null || status == null || homeIanaTz == null || profileId == null) {
      return false;
    }
    final now = _nowUtcMs();
    final updatedAt = _payloadInt(payload, 'updated_at_utc_ms', 'updatedAtUtcMs') ?? now;
    final deletedAt = _payloadInt(payload, 'deleted_at_utc_ms', 'deletedAtUtcMs');
    final createdAt = _payloadInt(payload, 'created_at_utc_ms', 'createdAtUtcMs') ?? now;
    if (existing == null) {
      await db
          .into(db.trips)
          .insert(
            TripsCompanion.insert(
              id: entityId,
              profileId: profileId,
              title: title,
              status: status,
              homeIanaTz: homeIanaTz,
              revision: Value(revision),
              createdAtUtcMs: createdAt,
              updatedAtUtcMs: updatedAt,
              deletedAtUtcMs: Value(deletedAt),
            ),
          );
    } else {
      await (db.update(db.trips)..where((row) => row.id.equals(entityId))).write(
        TripsCompanion(
          title: Value(title),
          status: Value(status),
          homeIanaTz: Value(homeIanaTz),
          profileId: Value(profileId),
          revision: Value(revision),
          updatedAtUtcMs: Value(updatedAt),
          deletedAtUtcMs: Value(deletedAt),
        ),
      );
    }
    await _applyTripLegs(entityId, payload, now);
    return true;
  }

  Future<void> _applyTripLegs(String tripId, Map<String, dynamic> payload, int now) async {
    final rawLegs = _listValue(payload['legs']);
    if (rawLegs.isEmpty) {
      return;
    }
    final companions = <FlightLegsCompanion>[];
    for (var i = 0; i < rawLegs.length; i++) {
      final companion = _serverLegCompanion(_mapValue(rawLegs[i]), i, now, tripId);
      if (companion == null) {
        // Walls-only (spec-minimal) legs: keep the local leg set.
        return;
      }
      companions.add(companion);
    }
    await (db.delete(db.flightLegs)..where((row) => row.tripId.equals(tripId))).go();
    for (final companion in companions) {
      await db.into(db.flightLegs).insert(companion);
    }
  }

  FlightLegsCompanion? _serverLegCompanion(
    Map<String, dynamic>? leg,
    int index,
    int now,
    String tripId,
  ) {
    if (leg == null) {
      return null;
    }
    final origin = _payloadString(leg, 'origin_iata', 'originIata');
    final dest = _payloadString(leg, 'dest_iata', 'destIata');
    final depWall = _payloadString(leg, 'dep_local_wall', 'depLocalWall');
    final arrWall = _payloadString(leg, 'arr_local_wall', 'arrLocalWall');
    final depUtc = _payloadInt(leg, 'dep_utc_ms', 'depUtcMs');
    final arrUtc = _payloadInt(leg, 'arr_utc_ms', 'arrUtcMs');
    final depOffset = _payloadInt(leg, 'dep_tz_offset_min', 'depTzOffsetMin');
    final arrOffset = _payloadInt(leg, 'arr_tz_offset_min', 'arrTzOffsetMin');
    if (origin == null || dest == null || depWall == null || arrWall == null) {
      return null;
    }
    if (depUtc == null || arrUtc == null || depOffset == null || arrOffset == null) {
      return null;
    }
    return FlightLegsCompanion.insert(
      id: _payloadString(leg, 'id', 'id') ?? newUuidV7(),
      tripId: tripId,
      legOrder: _payloadInt(leg, 'leg_order', 'legOrder') ?? index,
      carrierIata: Value(_payloadString(leg, 'carrier_iata', 'carrierIata')),
      flightNumber: Value(_payloadString(leg, 'flight_number', 'flightNumber')),
      originIata: origin,
      destIata: dest,
      depLocalWall: depWall,
      arrLocalWall: arrWall,
      depUtcMs: depUtc,
      arrUtcMs: arrUtc,
      depTzOffsetMin: depOffset,
      arrTzOffsetMin: arrOffset,
      tzdataVersion: _payloadString(leg, 'tzdata_version', 'tzdataVersion') ?? tzdataVersion,
      status: Value(_payloadString(leg, 'status', 'status') ?? 'SCHEDULED'),
      updatedAtUtcMs: _payloadInt(leg, 'updated_at_utc_ms', 'updatedAtUtcMs') ?? now,
    );
  }

  Future<UserProfile?> _profileById(String id) {
    return (db.select(db.userProfiles)..where((row) => row.id.equals(id))).getSingleOrNull();
  }

  Future<Trip?> _tripById(String id) {
    return (db.select(db.trips)..where((row) => row.id.equals(id))).getSingleOrNull();
  }

  Future<List<FlightLeg>> _legsForTrip(String tripId) {
    return (db.select(db.flightLegs)
          ..where((row) => row.tripId.equals(tripId))
          ..orderBy([(row) => OrderingTerm.asc(row.legOrder)]))
        .get();
  }
}

enum _ResultOutcome { applied, lwwConflict, tripConflict, ignored }

/// Lenient dynamic decoders (strict-casts): server JSON arrives as
/// `dynamic`; anything unexpected degrades to null/empty, never a crash.
Map<String, dynamic>? _mapValue(Object? value) {
  if (value is Map<dynamic, dynamic>) {
    return value.cast<String, dynamic>();
  }
  return null;
}

List<dynamic> _listValue(Object? value) {
  if (value is List<dynamic>) {
    return value;
  }
  return const [];
}

List<dynamic> _listField(Map<String, dynamic> map, String key) => _listValue(map[key]);

int? _intValue(Object? value) {
  if (value is int) {
    return value;
  }
  return value is num ? value.toInt() : null;
}

String? _stringValue(Object? value) => value is String ? value : null;

Map<String, dynamic> _decodePayload(String payloadJson) {
  try {
    return _mapValue(jsonDecode(payloadJson)) ?? const <String, dynamic>{};
  } on Object {
    return const <String, dynamic>{};
  }
}

/// Reads [snake] then [camel] (drift `toJson`) keys — server payloads use
/// snake_case (§4), our stored payloads camelCase (Task 7).
int? _payloadInt(Map<String, dynamic> payload, String snake, String camel) =>
    _intValue(payload[snake]) ?? _intValue(payload[camel]);

String? _payloadString(Map<String, dynamic> payload, String snake, String camel) =>
    _stringValue(payload[snake]) ?? _stringValue(payload[camel]);

int? _payloadFlag(Map<String, dynamic> payload, String snake, String camel) {
  final value = payload[snake] ?? payload[camel];
  if (value is bool) {
    return value ? 1 : 0;
  }
  return _intValue(value);
}

bool _payloadFlagBool(Map<String, dynamic> payload, String snake, String camel) =>
    (_payloadFlag(payload, snake, camel) ?? 0) == 1;
