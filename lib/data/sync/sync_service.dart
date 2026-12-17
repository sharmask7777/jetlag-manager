import 'dart:convert';

import 'package:circadian_engine/circadian_engine.dart' show isValidSleepWindow;
import 'package:dio/dio.dart';
import 'package:drift/drift.dart';
import 'package:jetlag_manager/core/plan_controller.dart';
import 'package:jetlag_manager/core/time/tz_resolver.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/airport_repository.dart';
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
/// revision/pending guards in the apply path make replays idempotent.
/// Persisting the cursor (e.g. a settings table in a future schema
/// version) removes the replay cost. The cursor also does not advance
/// past deferred/errored changes in a round (see [DioSyncService]).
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
    required this.serverChangesDeferred,
    required this.serverChangesErrors,
    required this.conflictedTripIds,
    required this.newCursor,
  });

  /// Mutations the server applied (outbox rows deleted).
  final int appliedCount;

  /// LWW-entity conflicts (PROFILE/ADHERENCE/SURVEY): the authoritative
  /// server object (when present) was applied locally and the local
  /// mutation dropped.
  final int lwwConflictCount;

  /// TRIP conflicts: server object applied and the local fork re-enqueued
  /// on top of the server revision, or (no server object) retained.
  final int tripConflictCount;

  /// Mutations left pending with backoff (unknown/missing verdict).
  final int failedCount;

  /// `server_changes` from push responses applied locally.
  final int serverChangesApplied;

  /// Server changes deferred because the entity has a pending local
  /// outbox edit (cursor held for those rounds).
  final int serverChangesDeferred;

  /// Server changes that failed to apply (e.g. unresolvable legs).
  final int serverChangesErrors;

  /// Entity ids of trips whose push conflicted this round.
  final List<String> conflictedTripIds;

  /// Cursor after this round (echoes the store when held/absent).
  final String? newCursor;
}

/// Outcome of one [SyncService.pullChanges] round.
final class SyncPullResult {
  const new({
    required this.appliedCount,
    required this.skippedCount,
    required this.deferredCount,
    required this.errorCount,
    required this.cursor,
  });

  final int appliedCount;
  final int skippedCount;

  /// Changes skipped because the entity has a pending local edit.
  final int deferredCount;

  /// Changes that failed to apply (e.g. unresolvable legs); the cursor
  /// is held so the change is re-offered next round.
  final int errorCount;
  final String? cursor;
}

/// Offline-first delta sync (§4.2): push the `sync_outbox` queue and pull
/// server changes. Implementations throw [SyncUnavailable] (typed) on
/// transport failure, missing configuration, or missing auth — never a
/// fake success.
abstract interface class SyncService {
  /// Pushes each eligible outbox row (`next_retry_utc_ms <= now`) in
  /// creation order — one mutation per `POST /api/v1/sync` (see
  /// [DioSyncService] docs for the spec-literal idempotency rationale) —
  /// applying each response's `server_changes` as it lands.
  Future<SyncPushResult> pushOutbox();

  /// Pulls server changes since [cursor] (null = stored cursor, else
  /// since epoch). §4.2 defines no standalone pull GET: this rides
  /// `POST /api/v1/sync` with an empty mutation list.
  Future<SyncPullResult> pullChanges(String? cursor);

  /// Fire-and-forget anonymous survey telemetry (§4.4): uploads each
  /// not-yet-sent local survey as `{severity, adherence, usedMelatonin,
  /// submittedAt}` only (no notes, ids, or profile data), one POST per
  /// survey with `Idempotency-Key` = the survey row's UUIDv7 (stable
  /// across retries). Returns the number uploaded; returns the count
  /// sent before a failure (never throws) when unconfigured/offline.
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

/// Dio-backed [SyncService] (§4.2). Behaviour, precisely:
///
/// * **Auth/configuration**: empty [baseUrl] or a null/empty token from
///   [authTokenProvider] throws [SyncUnavailable] before any HTTP call —
///   user-data sync is never sent unauthenticated and never faked.
/// * **Sequential push + spec-literal idempotency (fix C1)**: mutations
///   are pushed ONE per `POST /api/v1/sync` (in creation order). §4
///   mandates `Idempotency-Key` on every POST and it must be STABLE per
///   outbox row across retries so a lost response can be deduped; a
///   batched header cannot represent N rows (and inventing a fresh key
///   per attempt destroys dedup). So: header = the row's outbox UUIDv7,
///   body exactly the §4.2 shape (device_id, last_sync_cursor, and a
///   mutations list containing one entry) with per-mutation `{outbox_id, entity_type,
///   entity_id, operation, base_revision, payload}` — no extra fields.
///   `base_revision` is the Task 7 payload's local `revision` − 1 (0 for
///   ADHERENCE/SURVEY). Payloads translate drift `toJson()` → snake_case;
///   TRIP payloads prefer the legs snapshot stored in the outbox payload
///   at mutation time (fix I7), falling back to the legs table only for
///   legacy rows. A transport failure stops the round: earlier rows are
///   already applied, the failed row is backed off, later rows wait.
/// * **409 (fix C3)**: pushes are single-mutation, so a literal §4
///   envelope (`error.code=CONFLICT_REVISION_MISMATCH`,
///   `details:{server_revision}` only) attributes trivially to the one
///   attempted row. A `details.outbox_id` naming a different row is
///   unattributable → fail-loud backoff + [SyncUnavailable].
/// * **Conflicts return the authoritative object (fix C2)**: per-mutation
///   conflict results (or 409s) resolve against the server object carried
///   in the same response's `server_changes` (or the result's
///   `payload`/`details.payload`). LWW entities (PROFILE/ADHERENCE/
///   SURVEY) FORCE-APPLY those fields locally (bypassing revision and
///   pending guards — the server object is authoritative), adopt the
///   server revision, then drop the outbox row; when no server object is
///   present, local fields are kept, the revision is adopted, and the
///   row is dropped (documented). ADHERENCE applies `adherence_status`
///   onto the block named by the payload's `block_id` (Task 7 payloads
///   carry it); SURVEY upserts the survey row's fields by id.
/// * **TRIP conflicts = server-wins-with-local-fork (fix I4)**: with a
///   server object: snapshot the local fork (trip + legs) BEFORE applying,
///   force-apply the server trip (fields + legs resolved per fix I5),
///   delete the conflicted row, SUPERSEDE any other pending rows for the
///   same trip (fix NEW-1b: the fork snapshot is the latest local DB
///   state, which already includes every queued mutation's effects since
///   repositories write DB+outbox atomically — the push loop re-checks
///   row existence before each attempt so superseded rows are never
///   sent), and RE-ENQUEUE the fork as the next revision on top (payload
///   revision = server revision + 1, so its push bases on exactly the
///   server revision and the loop breaks). When that fork APPLIES, its
///   payload is force-reapplied locally (fix NEW-1a) so local content ==
///   server content at the adopted revision; plain APPLIED rows never
///   reapply (payload revision ≤ local revision). Without a usable
///   server object the row is retained with backoff and surfaced via
///   `conflictedTripIds`.
/// * **Server changes (fix I5/I6)**: PROFILE/TRIP/ADHERENCE/SURVEY applied
///   as direct writes (repositories would echo an outbox row). Guards:
///   (a) entities with a PENDING outbox row are DEFERRED (local unsynced
///   edits win this round) and the cursor does not advance past them;
///   (b) non-force applies require a strictly newer revision for
///   PROFILE/TRIP; (c) spec-shaped TRIP legs (walls only) are resolved via
///   Task 6 `resolveWall` against the airport DB timezone — an
///   unresolvable leg fails the trip change BEFORE any write (revision
///   and cursor held, counted as an error, never stamped over stale legs);
///   (d) `operation: DELETE` tombstones a TRIP locally (soft-delete at the
///   change revision); a PROFILE DELETE is a documented no-op (the local
///   singleton profile is never deleted by a remote tombstone). The
///   cursor advances only when a round has no deferred/error changes.
/// * **Failures**: transport errors, HTTP 5xx, other 4xx, and malformed
///   bodies back off the attempted row (`retry_count`+1,
///   `next_retry_utc_ms = now + syncBackoffDelayMs(retry_count)`) and
///   throw [SyncUnavailable]; unknown/missing verdicts back off without
///   throwing.
final class DioSyncService implements SyncService {
  new({
    required this.baseUrl,
    required this.db,
    this.airportRepository,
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
  final AirportRepository? airportRepository;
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
    final rows = await _eligibleRows(_nowUtcMs());
    var applied = 0;
    var lwwConflicts = 0;
    var tripConflicts = 0;
    var failed = 0;
    var changesApplied = 0;
    var changesDeferred = 0;
    var changesErrors = 0;
    final conflictedTripIds = <String>[];
    for (final snapshotRow in rows) {
      // A fork created earlier this round supersedes other snapshot rows
      // for the same trip (fix NEW-1b): never attempt a deleted row.
      final row = await _outboxRowById(snapshotRow.id);
      if (row == null) {
        continue;
      }
      final body = await _pushOne(token, row);
      final verdict = await _applyVerdict(row, body);
      switch (verdict.outcome) {
        case _ResultOutcome.applied:
          applied++;
        case _ResultOutcome.lwwConflict:
          lwwConflicts++;
        case _ResultOutcome.tripConflict:
          tripConflicts++;
          if (verdict.tripId != null) {
            conflictedTripIds.add(verdict.tripId!);
          }
        case _ResultOutcome.failed:
          failed++;
      }
      final changes = await _applyServerChangesList(
        _listField(body, 'server_changes'),
        excludeKeys: verdict.forceKeys,
      );
      changesApplied += changes.applied;
      changesDeferred += changes.deferred;
      changesErrors += changes.errors;
      _advanceCursorIfClean(body, changes);
    }
    return SyncPushResult(
      appliedCount: applied,
      lwwConflictCount: lwwConflicts,
      tripConflictCount: tripConflicts,
      failedCount: failed,
      serverChangesApplied: changesApplied,
      serverChangesDeferred: changesDeferred,
      serverChangesErrors: changesErrors,
      conflictedTripIds: conflictedTripIds,
      newCursor: _cursorStore.cursor,
    );
  }

  @override
  Future<SyncPullResult> pullChanges(String? cursor) async {
    final token = _requireToken();
    final effectiveCursor = cursor ?? _cursorStore.cursor;
    final body = await _postSync(token: token, cursor: effectiveCursor);
    final changes = await _applyServerChangesList(_listField(body, 'server_changes'));
    _advanceCursorIfClean(body, changes);
    return SyncPullResult(
      appliedCount: changes.applied,
      skippedCount: changes.skipped,
      deferredCount: changes.deferred,
      errorCount: changes.errors,
      cursor: _cursorStore.cursor,
    );
  }

  @override
  Future<int> pushSurveyTelemetry() async {
    if (!_configured) {
      return 0;
    }
    final rows = await (db.select(
      db.postTripSurveys,
    )..orderBy([(row) => OrderingTerm.asc(row.submittedAtUtcMs)])).get();
    var sent = 0;
    for (final row in rows) {
      if (_telemetrySentIds.contains(row.id)) {
        continue;
      }
      try {
        await _dio.post<dynamic>(
          '/api/v1/telemetry/surveys',
          data: <String, dynamic>{
            'surveys': [
              <String, dynamic>{
                'severity': row.jetLagSeverity,
                'adherence': row.selfAdherencePct,
                'usedMelatonin': row.usedMelatonin == 1,
                'submittedAt': row.submittedAtUtcMs,
              },
            ],
          },
          options: Options(
            headers: apiHeaders(
              engineVersion: engineVersion,
              tzdataVersion: tzdataVersion,
              // Stable per-survey key (§4: mandatory on POSTs): retries of
              // the same row reuse it, so the server can dedupe.
              idempotencyKey: row.id,
            ),
          ),
        );
      } on DioException {
        // Fire-and-forget (§4.4): keep this and later rows unsent.
        return sent;
      }
      _telemetrySentIds.add(row.id);
      sent++;
    }
    return sent;
  }

  Future<List<SyncOutboxData>> _eligibleRows(int nowMs) {
    return (db.select(db.syncOutbox)
          ..where((row) => row.nextRetryUtcMs.isSmallerOrEqualValue(nowMs))
          ..orderBy([(row) => OrderingTerm.asc(row.createdAtUtcMs)]))
        .get();
  }

  /// Advances the stored cursor from [body] only when the round applied
  /// cleanly (no deferred/error changes the cursor would skip past).
  void _advanceCursorIfClean(
    Map<String, dynamic> body,
    ({int applied, int skipped, int deferred, int errors}) changes,
  ) {
    if (changes.deferred > 0 || changes.errors > 0) {
      return;
    }
    final cursor = _stringValue(body['new_sync_cursor']);
    if (cursor != null) {
      _cursorStore.cursor = cursor;
    }
  }

  /// Pushes ONE outbox row. Transport/5xx/other-4xx/malformed: backs off
  /// the row and throws [SyncUnavailable] (round stops; earlier rows in
  /// the round are already applied). A literal-spec 409 conflict returns
  /// a synthesised single-result body instead of throwing.
  Future<Map<String, dynamic>> _pushOne(String token, SyncOutboxData row) async {
    final body = await _postSync(
      token: token,
      cursor: _cursorStore.cursor,
      mutation: await _mutationFor(row),
      row: row,
    );
    return body;
  }

  /// One `POST /api/v1/sync`. With [row] null this is a pull (empty
  /// mutations, fresh idempotency key — no row to be stable for).
  Future<Map<String, dynamic>> _postSync({
    required String token,
    required String? cursor,
    Map<String, dynamic>? mutation,
    SyncOutboxData? row,
  }) async {
    try {
      final response = await _dio.post<dynamic>(
        '/api/v1/sync',
        data: <String, dynamic>{
          'device_id': _deviceId,
          'last_sync_cursor': cursor,
          'mutations': mutation == null ? const <dynamic>[] : [mutation],
        },
        options: Options(
          headers: apiHeaders(
            authToken: token,
            idempotencyKey: row?.id ?? newUuidV7(),
            engineVersion: engineVersion,
            tzdataVersion: tzdataVersion,
          ),
        ),
      );
      final decoded = _mapValue(response.data);
      if (decoded == null) {
        if (row != null) {
          await _backoffRow(row);
        }
        throw const SyncUnavailable('malformed sync response');
      }
      return decoded;
    } on DioException catch (error) {
      final conflict = _singleConflictBody(error, row);
      if (conflict != null) {
        return conflict;
      }
      if (row != null) {
        await _backoffRow(row);
      }
      throw SyncUnavailable(_failureMessage(error));
    }
  }

  /// Literal §4 envelope on a single-mutation push attributes to that
  /// row (fix C3). `details.outbox_id` naming another row is
  /// unattributable → null (fail-loud generic path).
  Map<String, dynamic>? _singleConflictBody(DioException error, SyncOutboxData? row) {
    if (row == null || error.response?.statusCode != 409) {
      return null;
    }
    final envelope = _mapValue(error.response?.data);
    final apiError = _mapValue(envelope?['error']);
    if (_stringValue(apiError?['code']) != 'CONFLICT_REVISION_MISMATCH') {
      return null;
    }
    final details = _mapValue(apiError?['details']);
    final namedId = _stringValue(details?['outbox_id']);
    if (namedId != null && namedId != row.id) {
      return null;
    }
    final result = <String, dynamic>{
      'outbox_id': row.id,
      'status': 'CONFLICT_REVISION_MISMATCH',
      'server_revision': _intValue(details?['server_revision']),
    };
    final detailsPayload = _mapValue(details?['payload']);
    if (detailsPayload != null) {
      result['payload'] = detailsPayload;
    }
    return <String, dynamic>{
      'new_sync_cursor': _cursorStore.cursor,
      'mutation_results': [result],
      'server_changes': envelope?['server_changes'] ?? const <dynamic>[],
    };
  }

  String _failureMessage(DioException error) {
    final status = error.response?.statusCode;
    if (status != null) {
      return 'sync failed with HTTP $status';
    }
    return 'sync unavailable (network error)';
  }

  Future<({_ResultOutcome outcome, String? tripId, Set<String> forceKeys})> _applyVerdict(
    SyncOutboxData row,
    Map<String, dynamic> body,
  ) async {
    Map<String, dynamic>? match;
    for (final raw in _listField(body, 'mutation_results')) {
      final candidate = _mapValue(raw);
      if (candidate != null && _stringValue(candidate['outbox_id']) == row.id) {
        match = candidate;
      }
    }
    if (match == null) {
      await _backoffRow(row);
      return (outcome: _ResultOutcome.failed, tripId: null, forceKeys: const <String>{});
    }
    final status = _stringValue(match['status']);
    if (status == 'APPLIED') {
      await _deleteOutboxRow(row.id);
      final newRevision = _intValue(match['new_revision']);
      if (row.entityType == 'TRIP') {
        // Fork APPLIED (fix NEW-1a): the local row currently holds the
        // SERVER object from conflict resolution; reapply the fork
        // payload so local content == server content at the adopted
        // revision. Plain rows skip this (payload revision <= local
        // revision: local already holds that content, possibly newer).
        final reapplied = await _reapplyTripOnApplied(row, newRevision);
        if (!reapplied) {
          await _adoptRevision(row, newRevision);
        }
      } else {
        await _adoptRevision(row, newRevision);
      }
      return (outcome: _ResultOutcome.applied, tripId: null, forceKeys: const <String>{});
    }
    if (status == 'CONFLICT_REVISION_MISMATCH') {
      return await _applyConflict(row, match, body);
    }
    await _backoffRow(row);
    return (outcome: _ResultOutcome.failed, tripId: null, forceKeys: const <String>{});
  }

  Future<({_ResultOutcome outcome, String? tripId, Set<String> forceKeys})> _applyConflict(
    SyncOutboxData row,
    Map<String, dynamic> resultMap,
    Map<String, dynamic> body,
  ) async {
    final key = '${row.entityType}:${row.entityId}';
    if (row.entityType == 'TRIP') {
      return await _applyTripConflict(row, resultMap, body, key);
    }
    // LWW: force-apply the authoritative object when present, adopt the
    // server revision, drop the local mutation (fix C2).
    final serverRevision = _conflictServerRevision(resultMap);
    final authoritative = _authoritativeFor(row, resultMap, body);
    if (authoritative != null) {
      await _applyChange(
        row.entityType,
        row.entityId,
        authoritative.payload,
        revision: authoritative.revision ?? serverRevision,
        force: true,
      );
    }
    await _deleteOutboxRow(row.id);
    await _adoptRevision(row, serverRevision ?? authoritative?.revision);
    return (
      outcome: _ResultOutcome.lwwConflict,
      tripId: null,
      forceKeys: authoritative == null ? const <String>{} : {key},
    );
  }

  /// TRIP conflict = server-wins-with-local-fork (fix I4): apply the
  /// server trip, then re-enqueue the pre-apply local snapshot based on
  /// the server revision. No usable server object → retain + backoff.
  Future<({_ResultOutcome outcome, String? tripId, Set<String> forceKeys})> _applyTripConflict(
    SyncOutboxData row,
    Map<String, dynamic> resultMap,
    Map<String, dynamic> body,
    String key,
  ) async {
    final retained = (
      outcome: _ResultOutcome.tripConflict,
      tripId: row.entityId,
      forceKeys: const <String>{},
    );
    final serverRevision = _conflictServerRevision(resultMap);
    final authoritative = _authoritativeFor(row, resultMap, body);
    if (authoritative == null) {
      await _backoffRow(row);
      return retained;
    }
    final targetRevision = authoritative.revision ?? serverRevision;
    final forkPayload = await _tripForkPayload(row.entityId, targetRevision);
    if (forkPayload == null) {
      await _backoffRow(row);
      return retained;
    }
    final applied = await _applyTripChange(
      row.entityId,
      targetRevision,
      authoritative.payload,
      force: true,
    );
    if (applied != _ApplyOutcome.applied) {
      await _backoffRow(row);
      return retained;
    }
    await _deleteOutboxRow(row.id);
    // Supersede other pending rows for this trip (fix NEW-1b): the fork
    // snapshot was taken from the latest local DB state, which already
    // includes every queued mutation's effects (repositories write DB +
    // outbox atomically), so those rows are redundant — attempting them
    // would stale-conflict and mint a second, divergent fork. Dropping
    // them is sound for exactly that reason; the fork is the single
    // carrier of all local effects. The push loop re-checks row
    // existence before each attempt, so superseded snapshot rows are
    // never sent.
    await _deletePendingForTrip(row.entityId);
    await OutboxWriter(db, nowUtcMs: _nowUtcMs).enqueue(
      entityType: 'TRIP',
      entityId: row.entityId,
      operation: 'UPSERT',
      payloadJson: jsonEncode(forkPayload),
    );
    return (outcome: _ResultOutcome.tripConflict, tripId: row.entityId, forceKeys: {key});
  }

  /// Local trip + legs snapshot as a fork outbox payload: the fork is
  /// the NEXT revision on top of the server object, so its payload
  /// revision is `serverRevision + 1` and its push bases on exactly
  /// `serverRevision` (payload revision − 1).
  Future<Map<String, dynamic>?> _tripForkPayload(String tripId, int? serverRevision) async {
    final trip = await _tripById(tripId);
    if (trip == null) {
      return null;
    }
    final legs = await _legsForTrip(tripId);
    return <String, dynamic>{
      ...trip.toJson(),
      'revision': serverRevision == null ? trip.revision : serverRevision + 1,
      'legs': [for (final leg in legs) leg.toJson()],
    };
  }

  /// The authoritative server object for a conflicted row, from the same
  /// response's `server_changes` (preferred) or the result payload.
  ({Map<String, dynamic> payload, int? revision})? _authoritativeFor(
    SyncOutboxData row,
    Map<String, dynamic> resultMap,
    Map<String, dynamic> body,
  ) {
    final serverRevision = _conflictServerRevision(resultMap);
    for (final raw in _listField(body, 'server_changes')) {
      final change = _mapValue(raw);
      if (change != null &&
          _stringValue(change['entity_type']) == row.entityType &&
          _stringValue(change['entity_id']) == row.entityId) {
        return (
          payload: _mapValue(change['payload']) ?? const <String, dynamic>{},
          revision: _intValue(change['revision']) ?? serverRevision,
        );
      }
    }
    final details = _mapValue(resultMap['details']);
    for (final candidate in [resultMap['payload'], details?['payload']]) {
      final payload = _mapValue(candidate);
      if (payload != null) {
        return (payload: payload, revision: serverRevision ?? _intValue(payload['revision']));
      }
    }
    return null;
  }

  int? _conflictServerRevision(Map<String, dynamic> resultMap) {
    final direct = _intValue(resultMap['server_revision']);
    if (direct != null) {
      return direct;
    }
    return _intValue(_mapValue(resultMap['details'])?['server_revision']);
  }

  /// Applies one server object. [force] (conflict resolution) bypasses
  /// the revision guard — the server object is authoritative; the pull
  /// path passes force: false (strictly-newer revision required) but has
  /// already applied the pending-outbox guard.
  Future<_ApplyOutcome> _applyChange(
    String entityType,
    String entityId,
    Map<String, dynamic> payload, {
    int? revision,
    bool force = false,
  }) async {
    final effectiveRevision = revision ?? _intValue(payload['revision']);
    if (entityType == 'PROFILE') {
      final ok = await _applyProfileChange(entityId, effectiveRevision, payload, force: force);
      return ok ? _ApplyOutcome.applied : _ApplyOutcome.skipped;
    }
    if (entityType == 'TRIP') {
      return await _applyTripChange(entityId, effectiveRevision, payload, force: force);
    }
    if (entityType == 'ADHERENCE') {
      final ok = await _applyAdherenceChange(entityId, payload);
      return ok ? _ApplyOutcome.applied : _ApplyOutcome.skipped;
    }
    if (entityType == 'SURVEY') {
      final ok = await _applySurveyChange(entityId, payload);
      return ok ? _ApplyOutcome.applied : _ApplyOutcome.skipped;
    }
    return _ApplyOutcome.skipped;
  }

  Future<void> _deleteOutboxRow(String id) async {
    await (db.delete(db.syncOutbox)..where((row) => row.id.equals(id))).go();
  }

  Future<SyncOutboxData?> _outboxRowById(String id) {
    return (db.select(db.syncOutbox)..where((row) => row.id.equals(id))).getSingleOrNull();
  }

  /// Drops every pending outbox row for [tripId] (fork supersede, fix
  /// NEW-1b — see `_applyTripConflict` for why this is sound).
  Future<void> _deletePendingForTrip(String tripId) async {
    await (db.delete(
      db.syncOutbox,
    )..where((row) => row.entityType.equals('TRIP') & row.entityId.equals(tripId))).go();
  }

  /// On a TRIP APPLIED verdict, reapplies the mutation's payload locally
  /// when the payload is NEWER than the local row (fix NEW-1a — the fork
  /// case: local holds the server object at the base revision, the fork
  /// payload is the next revision on top). Returns false for plain rows
  /// (payload revision ≤ local revision: local content already matches or
  /// is newer, so nothing may be overwritten) — callers then just adopt
  /// the server revision as before.
  Future<bool> _reapplyTripOnApplied(SyncOutboxData row, int? newRevision) async {
    final payload = _decodePayload(row.payloadJson);
    final payloadRevision = _intValue(payload['revision']);
    final local = await _tripById(row.entityId);
    if (payloadRevision == null || local == null || payloadRevision <= local.revision) {
      return false;
    }
    final outcome = await _applyTripChange(
      row.entityId,
      newRevision ?? payloadRevision,
      payload,
      force: true,
    );
    return outcome == _ApplyOutcome.applied;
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
    'work_sleep_start_min': _payloadInt(p, 'work_sleep_start_min', 'workSleepStartMin'),
    'work_sleep_end_min': _payloadInt(p, 'work_sleep_end_min', 'workSleepEndMin'),
    'free_sleep_start_min': _payloadInt(p, 'free_sleep_start_min', 'freeSleepStartMin'),
    'free_sleep_end_min': _payloadInt(p, 'free_sleep_end_min', 'freeSleepEndMin'),
    'meq_score': _payloadInt(p, 'meq_score', 'meqScore'),
    'chronotype': _payloadString(p, 'chronotype', 'chronotype'),
    'age_years': _payloadInt(p, 'age_years', 'ageYears'),
    'sex': _payloadString(p, 'sex', 'sex'),
    'caffeine_metabolism': _payloadString(p, 'caffeine_metabolism', 'caffeineMetabolism'),
    'body_weight_kg': p['body_weight_kg'] ?? p['bodyWeightKg'],
    'habitual_caffeine_mg': p['habitual_caffeine_mg'] ?? p['habitualCaffeineMg'],
    'bipolar_history': _payloadFlagBool(p, 'bipolar_history', 'bipolarHistory'),
    'retinal_disease': _payloadFlagBool(p, 'retinal_disease', 'retinalDisease'),
    'photosensitizing_meds': _payloadFlagBool(p, 'photosensitizing_meds', 'photosensitizingMeds'),
    'melatonin_contraindications_json': _payloadString(
      p,
      'melatonin_contraindications_json',
      'melatoninContraindicationsJson',
    ),
    'light_perception': _payloadFlagBool(p, 'light_perception', 'lightPerception'),
    'caffeine_sensitive': _payloadFlagBool(p, 'caffeine_sensitive', 'caffeineSensitive'),
    'pregnant_or_nursing': _payloadFlagBool(p, 'pregnant_or_nursing', 'pregnantOrNursing'),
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

  /// Spec TRIP payload: legs come from the outbox payload snapshot when
  /// present (fix I7 — the legs of the mutation's own revision), else
  /// from the legs table (legacy rows).
  Future<Map<String, dynamic>> _tripPayload(String tripId, Map<String, dynamic> p) async {
    final snapshotLegs = _specLegsFromSnapshot(p);
    final legs = snapshotLegs ?? [for (final leg in await _legsForTrip(tripId)) _specLeg(leg)];
    return <String, dynamic>{
      'title': _payloadString(p, 'title', 'title'),
      'status': _payloadString(p, 'status', 'status'),
      'home_iana_tz': _payloadString(p, 'home_iana_tz', 'homeIanaTz'),
      'profile_id': _payloadString(p, 'profile_id', 'profileId'),
      'created_at_utc_ms': _payloadInt(p, 'created_at_utc_ms', 'createdAtUtcMs'),
      'updated_at_utc_ms': _payloadInt(p, 'updated_at_utc_ms', 'updatedAtUtcMs'),
      'deleted_at_utc_ms': _payloadInt(p, 'deleted_at_utc_ms', 'deletedAtUtcMs'),
      'legs': legs,
    };
  }

  List<Map<String, dynamic>>? _specLegsFromSnapshot(Map<String, dynamic> p) {
    final rawLegs = p['legs'];
    if (rawLegs is! List<dynamic> || rawLegs.isEmpty) {
      return null;
    }
    final legs = <Map<String, dynamic>>[];
    for (final raw in rawLegs) {
      final leg = _mapValue(raw);
      if (leg == null) {
        return null;
      }
      legs.add(_specLegFromMap(leg));
    }
    return legs;
  }

  Map<String, dynamic> _specLegFromMap(Map<String, dynamic> leg) => <String, dynamic>{
    'id': _payloadString(leg, 'id', 'id'),
    'leg_order': _payloadInt(leg, 'leg_order', 'legOrder'),
    'origin_iata': _payloadString(leg, 'origin_iata', 'originIata'),
    'dest_iata': _payloadString(leg, 'dest_iata', 'destIata'),
    'carrier_iata': _payloadString(leg, 'carrier_iata', 'carrierIata'),
    'flight_number': _payloadString(leg, 'flight_number', 'flightNumber'),
    'dep_local_wall': _payloadString(leg, 'dep_local_wall', 'depLocalWall'),
    'arr_local_wall': _payloadString(leg, 'arr_local_wall', 'arrLocalWall'),
    'dep_utc_ms': _payloadInt(leg, 'dep_utc_ms', 'depUtcMs'),
    'arr_utc_ms': _payloadInt(leg, 'arr_utc_ms', 'arrUtcMs'),
    'dep_tz_offset_min': _payloadInt(leg, 'dep_tz_offset_min', 'depTzOffsetMin'),
    'arr_tz_offset_min': _payloadInt(leg, 'arr_tz_offset_min', 'arrTzOffsetMin'),
    'tzdata_version': _payloadString(leg, 'tzdata_version', 'tzdataVersion'),
    'status': _payloadString(leg, 'status', 'status'),
  };

  Map<String, dynamic> _specLeg(FlightLeg leg) => _specLegFromMap(leg.toJson());

  Future<({int applied, int skipped, int deferred, int errors})> _applyServerChangesList(
    List<dynamic> changes, {
    Set<String> excludeKeys = const {},
  }) async {
    var applied = 0;
    var skipped = 0;
    var deferred = 0;
    var errors = 0;
    for (final raw in changes) {
      final change = _mapValue(raw);
      if (change == null) {
        skipped++;
        continue;
      }
      final key = '${_stringValue(change['entity_type'])}:${_stringValue(change['entity_id'])}';
      if (excludeKeys.contains(key)) {
        continue;
      }
      switch (await _applyServerChange(change)) {
        case _ApplyOutcome.applied:
          applied++;
        case _ApplyOutcome.skipped:
          skipped++;
        case _ApplyOutcome.deferred:
          deferred++;
        case _ApplyOutcome.error:
          errors++;
      }
    }
    return (applied: applied, skipped: skipped, deferred: deferred, errors: errors);
  }

  Future<_ApplyOutcome> _applyServerChange(Map<String, dynamic> change) async {
    final entityType = _stringValue(change['entity_type']);
    final entityId = _stringValue(change['entity_id']);
    if (entityType == null || entityId == null) {
      return _ApplyOutcome.skipped;
    }
    // Pending local edits win this round (fix I6): never overwrite an
    // entity whose mutation has not been pushed yet.
    if (await _hasPendingOutbox(entityType, entityId)) {
      return _ApplyOutcome.deferred;
    }
    final payload = _mapValue(change['payload']) ?? const <String, dynamic>{};
    final revision = _intValue(change['revision']) ?? _intValue(payload['revision']);
    if (_stringValue(change['operation']) == 'DELETE') {
      return await _applyDelete(entityType, entityId, revision, payload);
    }
    return await _applyChange(entityType, entityId, payload, revision: revision);
  }

  /// DELETE tombstones (fix I6): TRIP soft-deletes locally at the change
  /// revision; PROFILE DELETE is a documented no-op — the local singleton
  /// profile behind onboarding/offline use is never deleted remotely;
  /// other entity types have no delete semantics.
  Future<_ApplyOutcome> _applyDelete(
    String entityType,
    String entityId,
    int? revision,
    Map<String, dynamic> payload,
  ) async {
    if (entityType != 'TRIP') {
      return _ApplyOutcome.skipped;
    }
    final existing = await _tripById(entityId);
    if (existing == null || (revision != null && revision <= existing.revision)) {
      return _ApplyOutcome.skipped;
    }
    final now = _nowUtcMs();
    await (db.update(db.trips)..where((row) => row.id.equals(entityId))).write(
      TripsCompanion(
        revision: Value(revision ?? existing.revision + 1),
        updatedAtUtcMs: Value(now),
        deletedAtUtcMs: Value(_payloadInt(payload, 'deleted_at_utc_ms', 'deletedAtUtcMs') ?? now),
      ),
    );
    return _ApplyOutcome.applied;
  }

  Future<bool> _hasPendingOutbox(String entityType, String entityId) async {
    final row =
        await (db.select(db.syncOutbox)
              ..where((row) => row.entityType.equals(entityType) & row.entityId.equals(entityId))
              ..limit(1))
            .getSingleOrNull();
    return row != null;
  }

  /// PROFILE apply (direct write — repositories would echo an outbox row
  /// for a pulled change). [force] bypasses the revision guard (conflict
  /// resolution); otherwise a strictly newer revision is required. The
  /// resulting `(sleepStartMin, sleepEndMin)` pair must satisfy the shared
  /// 4-12 h window validation (design §5.1/§9.3); an invalid incoming
  /// window returns false without writing, so pull counts it as skipped and
  /// a forced LWW conflict leaves the valid local fields in place.
  ///
  /// Singleton adoption (C1): the local profile is a singleton, so when
  /// the server change names a foreign id (`entityId` / payload `id`)
  /// but a local profile already exists, the change is applied ONTO the
  /// local row — its id is retained, fields + revision update in place,
  /// and no second row is ever inserted. The revision guard compares
  /// against the LOCAL row's revision. Only with no local profile at
  /// all does the server id become the (first) local row's id.
  Future<bool> _applyProfileChange(
    String entityId,
    int? revision,
    Map<String, dynamic> payload, {
    bool force = false,
  }) async {
    final existing = await _profileById(entityId) ?? await _singleProfile();
    final adoptedId = existing?.id ?? entityId;
    final effectiveRevision = revision ?? existing?.revision;
    if (!force && (effectiveRevision == null || effectiveRevision <= (existing?.revision ?? 0))) {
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
    if (!isValidSleepWindow(sleepStart, sleepEnd)) {
      return false;
    }
    if (ageYears == null || sex == null) {
      return false;
    }
    final companion = UserProfilesCompanion.insert(
      id: adoptedId,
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
      workSleepStartMin: Value(
        _payloadInt(payload, 'work_sleep_start_min', 'workSleepStartMin') ??
            existing?.workSleepStartMin,
      ),
      workSleepEndMin: Value(
        _payloadInt(payload, 'work_sleep_end_min', 'workSleepEndMin') ?? existing?.workSleepEndMin,
      ),
      freeSleepStartMin: Value(
        _payloadInt(payload, 'free_sleep_start_min', 'freeSleepStartMin') ??
            existing?.freeSleepStartMin,
      ),
      freeSleepEndMin: Value(
        _payloadInt(payload, 'free_sleep_end_min', 'freeSleepEndMin') ?? existing?.freeSleepEndMin,
      ),
      meqScore: Value(_payloadInt(payload, 'meq_score', 'meqScore') ?? existing?.meqScore),
      bodyWeightKg: Value(
        ((payload['body_weight_kg'] ?? payload['bodyWeightKg']) as num?)?.toDouble() ??
            existing?.bodyWeightKg ??
            70,
      ),
      habitualCaffeineMg: Value(
        ((payload['habitual_caffeine_mg'] ?? payload['habitualCaffeineMg']) as num?)?.toDouble() ??
            existing?.habitualCaffeineMg ??
            0,
      ),
      bipolarHistory: Value(
        _payloadFlag(payload, 'bipolar_history', 'bipolarHistory') ?? existing?.bipolarHistory ?? 0,
      ),
      retinalDisease: Value(
        _payloadFlag(payload, 'retinal_disease', 'retinalDisease') ?? existing?.retinalDisease ?? 0,
      ),
      photosensitizingMeds: Value(
        _payloadFlag(payload, 'photosensitizing_meds', 'photosensitizingMeds') ??
            existing?.photosensitizingMeds ??
            0,
      ),
      melatoninContraindicationsJson: Value(
        _payloadString(
              payload,
              'melatonin_contraindications_json',
              'melatoninContraindicationsJson',
            ) ??
            existing?.melatoninContraindicationsJson ??
            '[]',
      ),
      lightPerception: Value(
        _payloadFlag(payload, 'light_perception', 'lightPerception') ??
            existing?.lightPerception ??
            1,
      ),
      caffeineSensitive: Value(
        _payloadFlag(payload, 'caffeine_sensitive', 'caffeineSensitive') ??
            existing?.caffeineSensitive ??
            0,
      ),
      pregnantOrNursing: Value(
        _payloadFlag(payload, 'pregnant_or_nursing', 'pregnantOrNursing') ??
            existing?.pregnantOrNursing ??
            0,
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
      revision: Value(effectiveRevision ?? 0),
      updatedAtUtcMs: _payloadInt(payload, 'updated_at_utc_ms', 'updatedAtUtcMs') ?? _nowUtcMs(),
    );
    if (existing == null) {
      await db.into(db.userProfiles).insert(companion);
    } else {
      await (db.update(db.userProfiles)..where((row) => row.id.equals(adoptedId))).write(companion);
    }
    return true;
  }

  /// TRIP apply (direct write). Legs are prepared (and, for spec-shaped
  /// walls-only legs, RESOLVED) before any row is written; a resolution
  /// failure returns [_ApplyOutcome.error] with nothing stamped (fix I5).
  Future<_ApplyOutcome> _applyTripChange(
    String entityId,
    int? revision,
    Map<String, dynamic> payload, {
    bool force = false,
  }) async {
    final existing = await _tripById(entityId);
    final effectiveRevision = revision ?? existing?.revision;
    if (!force && (effectiveRevision == null || effectiveRevision <= (existing?.revision ?? 0))) {
      return _ApplyOutcome.skipped;
    }
    final title = _payloadString(payload, 'title', 'title') ?? existing?.title;
    final status = _payloadString(payload, 'status', 'status') ?? existing?.status;
    final homeIanaTz =
        _payloadString(payload, 'home_iana_tz', 'homeIanaTz') ?? existing?.homeIanaTz;
    final profileId = _payloadString(payload, 'profile_id', 'profileId') ?? existing?.profileId;
    if (title == null || status == null || homeIanaTz == null || profileId == null) {
      return _ApplyOutcome.skipped;
    }
    final now = _nowUtcMs();
    final preparedLegs = await _prepareServerLegs(payload, entityId, now);
    if (preparedLegs.failed) {
      return _ApplyOutcome.error;
    }
    final updatedAt = _payloadInt(payload, 'updated_at_utc_ms', 'updatedAtUtcMs') ?? now;
    final deletedAt = _payloadInt(payload, 'deleted_at_utc_ms', 'deletedAtUtcMs');
    final createdAt = _payloadInt(payload, 'created_at_utc_ms', 'createdAtUtcMs') ?? now;
    final writeRevision = effectiveRevision ?? 0;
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
              revision: Value(writeRevision),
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
          revision: Value(writeRevision),
          updatedAtUtcMs: Value(updatedAt),
          deletedAtUtcMs: Value(deletedAt),
        ),
      );
    }
    final companions = preparedLegs.companions;
    if (companions != null) {
      await (db.delete(db.flightLegs)..where((row) => row.tripId.equals(entityId))).go();
      for (final companion in companions) {
        await db.into(db.flightLegs).insert(companion);
      }
    }
    return _ApplyOutcome.applied;
  }

  /// Prepares replacement leg companions from a server payload, or flags
  /// failure. No `legs` key → companions null (leave local legs alone).
  Future<({List<FlightLegsCompanion>? companions, bool failed})> _prepareServerLegs(
    Map<String, dynamic> payload,
    String tripId,
    int now,
  ) async {
    final rawLegs = payload['legs'];
    if (rawLegs is! List<dynamic>) {
      return (companions: null, failed: false);
    }
    final companions = <FlightLegsCompanion>[];
    for (var i = 0; i < rawLegs.length; i++) {
      final companion = await _serverLegCompanion(_mapValue(rawLegs[i]), i, now, tripId);
      if (companion == null) {
        return (companions: null, failed: true);
      }
      companions.add(companion);
    }
    return (companions: companions, failed: false);
  }

  /// One server leg → companion. Dual-store legs (UTC fields present) are
  /// used verbatim; spec-shaped walls-only legs resolve via Task 6
  /// `resolveWall` against the airport DB timezone (fix I5). Null when
  /// unresolvable (unknown airport, DST gap/ambiguity, missing fields).
  Future<FlightLegsCompanion?> _serverLegCompanion(
    Map<String, dynamic>? leg,
    int index,
    int now,
    String tripId,
  ) async {
    if (leg == null) {
      return null;
    }
    final origin = _payloadString(leg, 'origin_iata', 'originIata');
    final dest = _payloadString(leg, 'dest_iata', 'destIata');
    final depWall = _payloadString(leg, 'dep_local_wall', 'depLocalWall');
    final arrWall = _payloadString(leg, 'arr_local_wall', 'arrLocalWall');
    if (origin == null || dest == null || depWall == null || arrWall == null) {
      return null;
    }
    final depUtc = _payloadInt(leg, 'dep_utc_ms', 'depUtcMs');
    final arrUtc = _payloadInt(leg, 'arr_utc_ms', 'arrUtcMs');
    final depOffset = _payloadInt(leg, 'dep_tz_offset_min', 'depTzOffsetMin');
    final arrOffset = _payloadInt(leg, 'arr_tz_offset_min', 'arrTzOffsetMin');
    if (depUtc != null && arrUtc != null && depOffset != null && arrOffset != null) {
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
    return await _resolvedServerLeg(leg, index, now, tripId, origin, dest, depWall, arrWall);
  }

  Future<FlightLegsCompanion?> _resolvedServerLeg(
    Map<String, dynamic> leg,
    int index,
    int now,
    String tripId,
    String origin,
    String dest,
    String depWall,
    String arrWall,
  ) async {
    final airports = airportRepository;
    if (airports == null) {
      return null;
    }
    final originAirport = await airports.byIata(origin);
    final destAirport = await airports.byIata(dest);
    if (originAirport == null || destAirport == null) {
      return null;
    }
    final dep = resolveWall(ianaTz: originAirport.ianaTimezone, wallIso: depWall);
    final arr = resolveWall(ianaTz: destAirport.ianaTimezone, wallIso: arrWall);
    if (dep is! Resolved || arr is! Resolved) {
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
      depUtcMs: dep.utcMs,
      arrUtcMs: arr.utcMs,
      depTzOffsetMin: dep.offsetMin,
      arrTzOffsetMin: arr.offsetMin,
      tzdataVersion: dep.tzdataVersion,
      status: Value(_payloadString(leg, 'status', 'status') ?? 'SCHEDULED'),
      updatedAtUtcMs: _payloadInt(leg, 'updated_at_utc_ms', 'updatedAtUtcMs') ?? now,
    );
  }

  /// ADHERENCE apply (fix C2): set the server `adherence_status` (and
  /// logged-ms when carried) on the block named by the payload's
  /// `block_id` (Task 7 payloads carry it), falling back to [entityId].
  Future<bool> _applyAdherenceChange(String entityId, Map<String, dynamic> payload) async {
    final blockId = _payloadString(payload, 'block_id', 'blockId') ?? entityId;
    final status = _payloadString(payload, 'adherence_status', 'adherenceStatus');
    if (status == null) {
      return false;
    }
    final loggedMs = _payloadInt(payload, 'adherence_logged_ms', 'adherenceLoggedMs');
    final updated = await (db.update(db.actionBlocks)..where((row) => row.id.equals(blockId)))
        .write(
          ActionBlocksCompanion(
            adherenceStatus: Value(status),
            adherenceLoggedMs: loggedMs == null ? const Value.absent() : Value(loggedMs),
          ),
        );
    return updated > 0;
  }

  /// SURVEY apply (fix C2): upsert the survey row's fields by id
  /// (server-wins for LWW conflict resolution; pending guard applies on
  /// the pull path).
  Future<bool> _applySurveyChange(String entityId, Map<String, dynamic> payload) async {
    final existing = await (db.select(
      db.postTripSurveys,
    )..where((row) => row.id.equals(entityId))).getSingleOrNull();
    final planId = _payloadString(payload, 'plan_id', 'planId') ?? existing?.planId;
    final severity =
        _payloadInt(payload, 'jet_lag_severity', 'jetLagSeverity') ?? existing?.jetLagSeverity;
    final adherencePct =
        _payloadInt(payload, 'self_adherence_pct', 'selfAdherencePct') ??
        existing?.selfAdherencePct;
    final usedMelatonin =
        _payloadFlag(payload, 'used_melatonin', 'usedMelatonin') ?? existing?.usedMelatonin;
    if (planId == null || severity == null || adherencePct == null || usedMelatonin == null) {
      return false;
    }
    if (severity < 1 || severity > 5 || adherencePct < 0 || adherencePct > 100) {
      return false;
    }
    final hasNotes = payload.containsKey('notes');
    final companion = PostTripSurveysCompanion.insert(
      id: entityId,
      planId: planId,
      jetLagSeverity: severity,
      selfAdherencePct: adherencePct,
      usedMelatonin: usedMelatonin,
      notes: Value(hasNotes ? _payloadString(payload, 'notes', 'notes') : existing?.notes),
      submittedAtUtcMs:
          _payloadInt(payload, 'submitted_at_utc_ms', 'submittedAtUtcMs') ??
          existing?.submittedAtUtcMs ??
          _nowUtcMs(),
    );
    if (existing == null) {
      await db.into(db.postTripSurveys).insert(companion);
    } else {
      await (db.update(
        db.postTripSurveys,
      )..where((row) => row.id.equals(entityId))).write(companion);
    }
    return true;
  }

  Future<UserProfile?> _profileById(String id) {
    return (db.select(db.userProfiles)..where((row) => row.id.equals(id))).getSingleOrNull();
  }

  /// The local singleton profile row regardless of id (`limit(1)` so a
  /// database somehow holding two rows adopts the first instead of
  /// throwing — the same adoption the profile repository applies).
  Future<UserProfile?> _singleProfile() {
    return (db.select(db.userProfiles)..limit(1)).getSingleOrNull();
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

enum _ResultOutcome { applied, lwwConflict, tripConflict, failed }

enum _ApplyOutcome { applied, skipped, deferred, error }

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
