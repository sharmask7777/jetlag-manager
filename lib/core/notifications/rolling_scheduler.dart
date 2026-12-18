import 'dart:async';

import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:jetlag_manager/core/clinical_guard.dart';
import 'package:jetlag_manager/core/notifications/notification_gateway.dart';
import 'package:jetlag_manager/core/notifications/notification_tap_router.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/plan_repository.dart';
import 'package:jetlag_manager/data/repositories/repository_support.dart';

/// Active notification slots the rolling scheduler maintains (NFR-04):
/// iOS silently keeps only the 64 most recently scheduled local
/// notifications, so the app never queues more than 55 real alerts plus
/// 1 sentinel.
///
/// Slot accounting (spec §5.4.1): every candidate notification — START
/// transitions and 15-minute PRE_ALERTs alike — competes for the same 55
/// slots, earliest trigger first. When a 56th candidate exists, slot 56 is
/// a sentinel at `candidate[55].trigger - 30 min` telling the user to open
/// the app to load the next batch (reconcile also runs on resume, plan
/// edits and a 12 h workmanager top-up, so the sentinel is a backstop).
const int maxRollingSlots = 55;

/// Body of the single rolling-scheduler sentinel notification.
const String sentinelBody = 'Open app to load your next jet lag alerts';

/// Sentinel title.
const String sentinelTitle = 'Jet lag alerts';

const int _preAlertLeadMs = 15 * Duration.millisecondsPerMinute;
const int _sentinelLeadMs = 30 * Duration.millisecondsPerMinute;

/// Block types whose start transition raises a notification (FR-17 plus
/// NAP, which carries a followable instruction of its own). NEUTRAL and
/// CAFFEINE_OK are deliberately silent.
const _notifiedTypes = <String>{
  'SEEK_LIGHT',
  'AVOID_LIGHT',
  'SLEEP',
  'NAP',
  'MELATONIN',
  'CAFFEINE_CUTOFF',
  'PEAK_FATIGUE',
};

/// Block types that additionally get a 15-minute PRE_ALERT.
const _preAlertTypes = <String>{'AVOID_LIGHT', 'SLEEP'};

/// Outcome of one [RollingScheduler.reconcileQueue] pass.
final class ReconcileResult {
  const new({
    required this.pendingCount,
    required this.scheduledCount,
    required this.canceledCount,
    required this.rescheduledCount,
    required this.sentinelScheduled,
    required this.exactAlarmsDenied,
  });

  /// OS-pending rows after the pass (always ≤ 56, NFR-04).
  final int pendingCount;

  /// Newly scheduled notifications in this pass.
  final int scheduledCount;

  /// Superseded pending rows retired in this pass (canceled, plus rows
  /// whose trigger time had already passed and were marked FIRED, plus
  /// OS-side orphans with no ledger row that were canceled).
  final int canceledCount;

  /// Matched rows re-scheduled in place (same `os_notif_id`) because the
  /// OS entry was missing or the exact/inexact mode flipped.
  final int rescheduledCount;

  /// Whether the sentinel is part of the pending set.
  final bool sentinelScheduled;

  /// True when Android exact-alarm permission is denied and alerts were
  /// scheduled inexactly (UI banner state, spec §5.4.2).
  final bool exactAlarmsDenied;

  @override
  String toString() =>
      'ReconcileResult(pending: $pendingCount, scheduled: $scheduledCount, '
      'canceled: $canceledCount, rescheduled: $rescheduledCount, '
      'sentinel: $sentinelScheduled, exactAlarmsDenied: $exactAlarmsDenied)';
}

/// Desired notification candidate before slot allocation.
typedef _Candidate = ({
  String planId,
  String blockId,
  String actionType,
  String kind,
  int triggerUtcMs,
  bool lightRestricted,
});

/// Identity of a pending row: (plan, block, kind, trigger) — exactness is
/// deliberately NOT part of the ledger identity (see match policy above).
typedef _Key = ({String planId, String? blockId, String kind, int triggerUtcMs});

/// Desired pending row (a candidate that won a slot, or the sentinel).
typedef _Desired = ({
  String planId,
  String? blockId,
  String kind,
  int triggerUtcMs,
  String title,
  String body,
});

/// Rolling notification scheduler (FR-17 / NFR-04, spec §5.4.1).
///
/// [reconcileQueue] recomputes the desired pending set from the current
/// plans' future blocks, diffs it against the `scheduled_notifications`
/// ledger AND the OS pending set (`pendingNotificationRequests()`),
/// cancels superseded OS notifications (plan regeneration retires the
/// previous plan's pending ids), schedules new ones, and persists every
/// transition. Matched pending rows keep their `os_notif_id` across
/// passes (stable allocation; new ids continue past the ledger maximum),
/// so an unchanged plan reconciles as a no-op.
///
/// Convergence policy (ledger ↔ OS): the ledger is the source of truth.
/// OS entries with no PENDING ledger row are canceled as orphans; PENDING
/// ledger rows missing OS-side (or scheduled under the other exactness
/// mode) are re-scheduled in place under their existing id. Exactness is
/// part of a row's match identity: the ledger has no exactness column, so
/// the mode each id was last scheduled under is tracked in-memory
/// ([_exactByNotifId]) — after a cold start the first pass re-schedules
/// matched rows once to establish the truth.
///
/// Concurrency: passes are serialized inside the scheduler. Overlapping
/// callers coalesce onto ONE follow-up pass (no parallel passes computing
/// the same next id, PK collisions, or orphaned OS notifications).
///
/// Failure posture: gateway errors propagate to the caller. The OS calls
/// cannot join the DB write transaction, so a mid-pass plugin failure may
/// leave the ledger one pass behind the OS — the next reconcile (resume,
/// plan edit, 12 h top-up) converges it via the OS diff above. Call sites
/// that must not fail the user action (plan generation, app resume) catch
/// and defer to that next pass.
final class RollingScheduler {
  new({
    required this.db,
    required this.planRepository,
    required this.gateway,
    NowUtcMsProvider? nowUtcMs,
  }) : _nowUtcMs = nowUtcMs ?? systemNowUtcMs;

  final AppDatabase db;
  final PlanRepository planRepository;
  final NotificationGateway gateway;
  final NowUtcMsProvider _nowUtcMs;

  bool _exactAlarmsDenied = false;

  /// Whether the last reconcile fell back to inexact Android alarms
  /// (spec §5.4.2 banner flag). False on iOS and before the first pass.
  bool get exactAlarmsDenied => _exactAlarmsDenied;

  /// Serialization state: the currently running pass and the single
  /// coalesced follow-up pass queued behind it (see class docs).
  Future<ReconcileResult>? _inFlight;
  Completer<ReconcileResult>? _followUp;

  /// Exactness each os_notif_id was last scheduled under in this process
  /// (the ledger has no exactness column). Absent ⇒ unknown ⇒ the next
  /// pass re-schedules the matched row to establish the truth.
  final Map<int, bool> _exactByNotifId = {};

  /// Title/body fingerprint each os_notif_id was last scheduled with in this
  /// process. Absent ⇒ unknown ⇒ next pass re-schedules to establish truth.
  final Map<int, String> _copyByNotifId = {};

  /// Reconciles the OS pending set with the current plans' future blocks.
  ///
  /// Triggers (spec §5.4.1): plan generation completion (PlanController
  /// hook), timeline load, app-resume lifecycle, and the 12 h workmanager
  /// top-up (`background_tasks.dart`).
  ///
  /// Safe to call concurrently: overlapping calls never run passes in
  /// parallel — callers during a running pass coalesce onto one follow-up
  /// pass and all receive that follow-up's result.
  Future<ReconcileResult> reconcileQueue() {
    final running = _inFlight;
    final queued = _followUp;
    if (queued != null) {
      // A follow-up is already queued (running or between passes): every
      // overlapping caller coalesces onto it.
      return queued.future;
    }
    if (running != null) {
      final completer = Completer<ReconcileResult>();
      _followUp = completer;
      unawaited(
        running.then(
          (_) => _runFollowUp(completer),
          onError: (Object _, StackTrace _) => _runFollowUp(completer),
        ),
      );
      return completer.future;
    }
    return _runPass();
  }

  Future<void> _runFollowUp(Completer<ReconcileResult> completer) async {
    try {
      completer.complete(await _runPass());
    } on Object catch (error, stackTrace) {
      completer.completeError(error, stackTrace);
    } finally {
      if (identical(_followUp, completer)) {
        _followUp = null;
      }
    }
  }

  Future<ReconcileResult> _runPass() async {
    final pass = _reconcileOnce();
    _inFlight = pass;
    try {
      return await pass;
    } finally {
      if (identical(_inFlight, pass)) {
        _inFlight = null;
      }
    }
  }

  Future<ReconcileResult> _reconcileOnce() async {
    final now = _nowUtcMs();
    final exact = await gateway.canScheduleExactNotifications();
    _exactAlarmsDenied = !exact;

    final desired = await _desiredEntries(now);
    final existing = await _pendingRows();
    final osPendingIds = {
      for (final entry in await gateway.pendingNotificationRequests()) entry.id,
    };
    final desiredByKey = {
      for (final entry in desired)
        _keyOf(entry.planId, entry.blockId, entry.kind, entry.triggerUtcMs): entry,
    };
    final existingKeys = {
      for (final row in existing) _keyOf(row.planId, row.blockId, row.notifKind, row.triggerUtcMs),
    };

    final retired = await _retireSuperseded(
      existing: existing,
      desiredByKey: desiredByKey,
      osPendingIds: osPendingIds,
      now: now,
    );
    final rescheduled = await _rescheduleMatched(
      existing: existing,
      desiredByKey: desiredByKey,
      osPendingIds: osPendingIds,
      exact: exact,
    );

    var nextId = await _nextOsNotifId();
    var scheduled = 0;
    for (final entry in desired) {
      if (existingKeys.contains(
        _keyOf(entry.planId, entry.blockId, entry.kind, entry.triggerUtcMs),
      )) {
        continue;
      }
      final id = nextId++;
      await _schedule(id, entry, exact);
      await db
          .into(db.scheduledNotifications)
          .insert(
            ScheduledNotificationsCompanion(
              osNotifId: Value(id),
              planId: Value(entry.planId),
              blockId: Value(entry.blockId),
              notifKind: Value(entry.kind),
              triggerUtcMs: Value(entry.triggerUtcMs),
              status: const Value('PENDING'),
            ),
          );
      scheduled++;
    }

    final pendingCount = (await _pendingRows()).length;
    assert(
      pendingCount <= maxRollingSlots + 1,
      'rolling scheduler exceeded the NFR-04 cap: $pendingCount pending',
    );
    if (pendingCount > maxRollingSlots + 1) {
      throw StateError('rolling scheduler exceeded the NFR-04 cap: $pendingCount pending');
    }
    return ReconcileResult(
      pendingCount: pendingCount,
      scheduledCount: scheduled,
      canceledCount: retired,
      rescheduledCount: rescheduled,
      sentinelScheduled: desired.any((entry) => entry.kind == 'SENTINEL'),
      exactAlarmsDenied: _exactAlarmsDenied,
    );
  }

  /// Retires ledger rows no longer desired (cancel, or FIRED when their
  /// trigger already passed) and cancels OS-side orphans with no PENDING
  /// ledger row. Returns the total retired count.
  Future<int> _retireSuperseded({
    required List<ScheduledNotification> existing,
    required Map<_Key, _Desired> desiredByKey,
    required Set<int> osPendingIds,
    required int now,
  }) async {
    var retired = 0;
    for (final row in existing) {
      if (desiredByKey.containsKey(
        _keyOf(row.planId, row.blockId, row.notifKind, row.triggerUtcMs),
      )) {
        continue;
      }
      if (row.triggerUtcMs <= now) {
        // Trigger time passed while pending: the OS already fired (or
        // dropped) it — record FIRED instead of canceling a ghost.
        await _setStatus(row.osNotifId, 'FIRED');
      } else {
        await gateway.cancel(row.osNotifId);
        await _setStatus(row.osNotifId, 'CANCELED');
      }
      _exactByNotifId.remove(row.osNotifId);
      _copyByNotifId.remove(row.osNotifId);
      retired++;
    }
    // Ledger↔OS convergence: OS entries with no PENDING ledger row are
    // orphans (stale schedules the ledger no longer tracks) — cancel them.
    final ledgerPendingIds = {for (final row in existing) row.osNotifId};
    for (final orphanId in osPendingIds.difference(ledgerPendingIds)) {
      await gateway.cancel(orphanId);
      _exactByNotifId.remove(orphanId);
      _copyByNotifId.remove(orphanId);
      retired++;
    }
    return retired;
  }

  /// Re-schedules matched rows in place when the OS entry is missing or
  /// the exactness mode flipped since this id was last scheduled.
  /// Returns the re-scheduled count.
  Future<int> _rescheduleMatched({
    required List<ScheduledNotification> existing,
    required Map<_Key, _Desired> desiredByKey,
    required Set<int> osPendingIds,
    required bool exact,
  }) async {
    var rescheduled = 0;
    for (final row in existing) {
      final entry = desiredByKey[_keyOf(row.planId, row.blockId, row.notifKind, row.triggerUtcMs)];
      if (entry == null) {
        continue;
      }
      final missingOs = !osPendingIds.contains(row.osNotifId);
      final flipped = _exactByNotifId[row.osNotifId] != exact;
      final copyChanged = _copyByNotifId[row.osNotifId] != _copyFingerprint(entry);
      if (missingOs || flipped || copyChanged) {
        if ((flipped || copyChanged) && !missingOs) {
          await gateway.cancel(row.osNotifId);
        }
        await _schedule(row.osNotifId, entry, exact);
        rescheduled++;
      }
    }
    return rescheduled;
  }

  /// Schedules [entry] under [id] and records the exactness it was
  /// scheduled with (the match identity for future mode-flip detection).
  Future<void> _schedule(int id, _Desired entry, bool exact) async {
    await gateway.zonedSchedule(
      id: id,
      title: entry.title,
      body: entry.body,
      triggerUtcMs: entry.triggerUtcMs,
      exact: exact,
      // Tap deep-link payload (design §2): JSON {planId, blockId}; the
      // sentinel migrates from the legacy plain 'sentinel' string to
      // blockId null while keeping its owning planId (see
      // NotificationPayload tolerance table for v1.0.0 payloads).
      payload: NotificationPayload(planId: entry.planId, blockId: entry.blockId).encode(),
    );
    _exactByNotifId[id] = exact;
    _copyByNotifId[id] = _copyFingerprint(entry);
  }

  static String _copyFingerprint(_Desired entry) => '${entry.title}\u0000${entry.body}';

  _Key _keyOf(String planId, String? blockId, String kind, int triggerUtcMs) =>
      (planId: planId, blockId: blockId, kind: kind, triggerUtcMs: triggerUtcMs);

  /// Earliest 55 candidates plus the sentinel when a 56th candidate exists
  /// and its sentinel trigger is still in the future.
  Future<List<_Desired>> _desiredEntries(int now) async {
    final candidates = await _candidates(now);
    final desired = <_Desired>[
      for (final candidate in candidates.take(maxRollingSlots)) _entryFor(candidate),
    ];
    if (candidates.length > maxRollingSlots) {
      final firstUnscheduled = candidates[maxRollingSlots];
      final sentinelTrigger = firstUnscheduled.triggerUtcMs - _sentinelLeadMs;
      if (sentinelTrigger > now) {
        desired.add((
          planId: firstUnscheduled.planId,
          blockId: null,
          kind: 'SENTINEL',
          triggerUtcMs: sentinelTrigger,
          title: sentinelTitle,
          body: sentinelBody,
        ));
      }
    }
    return desired;
  }

  /// All future START, due PRE_ALERT and core-run WAKE candidates from
  /// current plans, sorted by trigger, PRE_ALERT before START before WAKE at
  /// equal instants, then by block id for determinism.
  ///
  /// Adjacent stored primary SLEEP blocks with no gap belong to one core
  /// SLEEP run (they can be split by a context change or frozen boundary):
  /// they produce one START/PRE_ALERT at the run start and one WAKE at the
  /// run end, all keyed by the run's first block id.
  Future<List<_Candidate>> _candidates(int now) async {
    final withBlocks = await planRepository.getAllCurrentPlansWithBlocks();
    final snapshotByPlanId = {
      for (final entry in withBlocks) entry.plan.id: entry.plan.profileSnapshotJson,
    };
    final byTrip = <String, List<({String planId, ActionBlock block})>>{};
    for (final entry in withBlocks) {
      final records = byTrip.putIfAbsent(entry.plan.tripId, () => []);
      for (final block in entry.blocks) {
        records.add((planId: entry.plan.id, block: block));
      }
    }
    final trips = await db.select(db.trips).get();
    final profiles = await db.select(db.userProfiles).get();
    final tripById = {for (final trip in trips) trip.id: trip};
    final profileById = {for (final profile in profiles) profile.id: profile};
    final candidates = <_Candidate>[];
    for (final entry in byTrip.entries) {
      final trip = tripById[entry.key];
      final profile = trip == null ? null : profileById[trip.profileId];
      final melatoninBlocked = profile != null && isMelatoninContraindicatedProfile(profile);
      final lightRestricted = isLightRestrictedProfile(profile);
      final records = entry.value..sort(_comparePlanRecords);
      final suppressSeekLightByPlan = <String, bool>{
        for (final record in records)
          record.planId:
              profile != null &&
              isLightSeekingSuppressedProfile(profile) &&
              isStaleLightSafetySnapshot(profile, snapshotByPlanId[record.planId] ?? '{}'),
      };
      _collectTripCandidates(
        records,
        now,
        candidates,
        melatoninBlocked: melatoninBlocked,
        lightRestricted: lightRestricted,
        suppressSeekLightByPlan: suppressSeekLightByPlan,
      );
    }
    candidates.sort(_compareCandidates);
    return candidates;
  }

  static int _comparePlanRecords(
    ({String planId, ActionBlock block}) a,
    ({String planId, ActionBlock block}) b,
  ) {
    final byStart = a.block.startUtcMs.compareTo(b.block.startUtcMs);
    if (byStart != 0) {
      return byStart;
    }
    final byPriority = a.block.priority.compareTo(b.block.priority);
    return byPriority != 0 ? byPriority : a.block.id.compareTo(b.block.id);
  }

  void _collectTripCandidates(
    List<({String planId, ActionBlock block})> records,
    int now,
    List<_Candidate> out, {
    required bool melatoninBlocked,
    required bool lightRestricted,
    required Map<String, bool> suppressSeekLightByPlan,
  }) {
    String? runPlanId;
    ActionBlock? runFirst;
    var runEnd = 0;
    for (final record in records) {
      final block = record.block;
      if (_isCoreSleep(block)) {
        if (runFirst != null && block.startUtcMs == runEnd) {
          runEnd = block.endUtcMs;
          continue;
        }
        if (runFirst != null) {
          _addSleepRunCandidates(runPlanId!, runFirst, runEnd, now, out, lightRestricted);
        }
        runPlanId = record.planId;
        runFirst = block;
        runEnd = block.endUtcMs;
        continue;
      }
      if (block.priority == 1 && runFirst != null) {
        _addSleepRunCandidates(runPlanId!, runFirst, runEnd, now, out, lightRestricted);
        runFirst = null;
      }
      final suppressSeekLight = suppressSeekLightByPlan[record.planId] ?? false;
      if (_shouldSkipCandidateBlock(block, melatoninBlocked, suppressSeekLight)) {
        continue;
      }
      _addBlockCandidates(record.planId, block, now, out, lightRestricted);
    }
    if (runFirst != null) {
      _addSleepRunCandidates(runPlanId!, runFirst, runEnd, now, out, lightRestricted);
    }
  }

  static bool _isCoreSleep(ActionBlock block) => block.actionType == 'SLEEP' && block.priority == 1;

  static bool _shouldSkipCandidateBlock(
    ActionBlock block,
    bool melatoninBlocked,
    bool suppressSeekLight,
  ) {
    if (melatoninBlocked && block.actionType == 'MELATONIN') return true;
    return suppressSeekLight && block.actionType == 'SEEK_LIGHT';
  }

  void _addSleepRunCandidates(
    String planId,
    ActionBlock firstBlock,
    int runEndUtcMs,
    int now,
    List<_Candidate> out,
    bool lightRestricted,
  ) {
    if (firstBlock.startUtcMs > now) {
      out.add((
        planId: planId,
        blockId: firstBlock.id,
        actionType: 'SLEEP',
        kind: 'START',
        triggerUtcMs: firstBlock.startUtcMs,
        lightRestricted: lightRestricted,
      ));
    }
    final preAlertTrigger = firstBlock.startUtcMs - _preAlertLeadMs;
    if (preAlertTrigger > now) {
      out.add((
        planId: planId,
        blockId: firstBlock.id,
        actionType: 'SLEEP',
        kind: 'PRE_ALERT',
        triggerUtcMs: preAlertTrigger,
        lightRestricted: lightRestricted,
      ));
    }
    if (runEndUtcMs > now) {
      out.add((
        planId: planId,
        blockId: firstBlock.id,
        actionType: 'SLEEP',
        kind: 'WAKE',
        triggerUtcMs: runEndUtcMs,
        lightRestricted: lightRestricted,
      ));
    }
  }

  void _addBlockCandidates(
    String planId,
    ActionBlock block,
    int now,
    List<_Candidate> out,
    bool lightRestricted,
  ) {
    if (!_notifiedTypes.contains(block.actionType)) {
      return;
    }
    if (block.startUtcMs > now) {
      out.add((
        planId: planId,
        blockId: block.id,
        actionType: block.actionType,
        kind: 'START',
        triggerUtcMs: block.startUtcMs,
        lightRestricted: lightRestricted,
      ));
    }
    final preAlertTrigger = block.startUtcMs - _preAlertLeadMs;
    if (_preAlertTypes.contains(block.actionType) && preAlertTrigger > now) {
      out.add((
        planId: planId,
        blockId: block.id,
        actionType: block.actionType,
        kind: 'PRE_ALERT',
        triggerUtcMs: preAlertTrigger,
        lightRestricted: lightRestricted,
      ));
    }
  }

  static int _compareCandidates(_Candidate a, _Candidate b) {
    final byTrigger = a.triggerUtcMs.compareTo(b.triggerUtcMs);
    if (byTrigger != 0) {
      return byTrigger;
    }
    final byKind = _kindRank(a.kind).compareTo(_kindRank(b.kind));
    if (byKind != 0) {
      return byKind;
    }
    final byBlock = a.blockId.compareTo(b.blockId);
    return byBlock != 0 ? byBlock : a.planId.compareTo(b.planId);
  }

  static int _kindRank(String kind) => switch (kind) {
    'PRE_ALERT' => 0,
    'START' => 1,
    'WAKE' => 2,
    _ => 3,
  };

  ({String title, String body}) _copyFor(
    String actionType,
    String kind, {
    bool lightRestricted = false,
  }) {
    if (kind == 'WAKE') {
      return (
        title: 'Time to wake',
        body: 'Your planned sleep block has ended. Get up and start the next block of your plan.',
      );
    }
    if (kind == 'PRE_ALERT') {
      return switch (actionType) {
        'AVOID_LIGHT' => (
          title: 'Light avoidance soon',
          body: 'In 15 minutes: dim the lights or put on sunglasses.',
        ),
        _ => (title: 'Sleep soon', body: 'In 15 minutes: wind down for sleep in darkness.'),
      };
    }
    return switch (actionType) {
      'SEEK_LIGHT' =>
        lightRestricted
            ? (
                title: 'Capped light only',
                body:
                    'Follow your clinician-safe capped-light instructions; '
                    'avoid direct outdoor sun and bright light.',
              )
            : (title: 'Seek light', body: 'Bright light now helps shift your body clock.'),
      'AVOID_LIGHT' => (
        title: 'Avoid bright light',
        body: 'Dim the lights or wear sunglasses now.',
      ),
      'SLEEP' => (
        title: 'Sleep time',
        body: 'Darkness now. If unable to sleep, remain in darkness with eye mask on.',
      ),
      'NAP' => (title: 'Nap window', body: 'A short nap is scheduled now.'),
      'MELATONIN' => (
        title: 'Melatonin',
        body:
            'Take your scheduled immediate-release melatonin dose now. '
            'Do not drive or drink alcohol for 8 hours.',
      ),
      'CAFFEINE_CUTOFF' => (
        title: 'Caffeine cutoff',
        body:
            'No more caffeine from now until after sleep. '
            'If you are a heavy caffeine user, taper gradually.',
      ),
      'PEAK_FATIGUE' => (
        title: 'Peak fatigue window',
        body: 'Avoid driving or safety-critical tasks during this window.',
      ),
      _ => (title: 'Jet lag alert', body: 'Your plan has a transition now.'),
    };
  }

  _Desired _entryFor(_Candidate candidate) {
    final copy = _copyFor(
      candidate.actionType,
      candidate.kind,
      lightRestricted: candidate.lightRestricted,
    );
    return (
      planId: candidate.planId,
      blockId: candidate.blockId,
      kind: candidate.kind,
      triggerUtcMs: candidate.triggerUtcMs,
      title: copy.title,
      body: copy.body,
    );
  }

  Future<List<ScheduledNotification>> _pendingRows() {
    return (db.select(db.scheduledNotifications)
          ..where((row) => row.status.equals('PENDING'))
          ..orderBy([(row) => OrderingTerm.asc(row.triggerUtcMs)]))
        .get();
  }

  Future<void> _setStatus(int osNotifId, String status) async {
    await (db.update(db.scheduledNotifications)..where((row) => row.osNotifId.equals(osNotifId)))
        .write(ScheduledNotificationsCompanion(status: Value(status)));
  }

  /// Next free OS notification id: one past the ledger maximum (canceled
  /// and fired rows stay in the ledger, so ids are never reused).
  Future<int> _nextOsNotifId() async {
    final row = await db
        .customSelect('SELECT COALESCE(MAX(os_notif_id), 0) AS max_id FROM scheduled_notifications')
        .getSingle();
    return row.read<int>('max_id') + 1;
  }
}
