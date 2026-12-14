import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:jetlag_manager/core/notifications/notification_gateway.dart';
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
};

/// Block types that additionally get a 15-minute PRE_ALERT.
const _preAlertTypes = <String>{'AVOID_LIGHT', 'SLEEP'};

/// Outcome of one [RollingScheduler.reconcileQueue] pass.
final class ReconcileResult {
  const new({
    required this.pendingCount,
    required this.scheduledCount,
    required this.canceledCount,
    required this.sentinelScheduled,
    required this.exactAlarmsDenied,
  });

  /// OS-pending rows after the pass (always ≤ 56, NFR-04).
  final int pendingCount;

  /// Newly scheduled notifications in this pass.
  final int scheduledCount;

  /// Superseded pending rows retired in this pass (canceled, plus rows
  /// whose trigger time had already passed and were marked FIRED).
  final int canceledCount;

  /// Whether the sentinel is part of the pending set.
  final bool sentinelScheduled;

  /// True when Android exact-alarm permission is denied and alerts were
  /// scheduled inexactly (UI banner state, spec §5.4.2).
  final bool exactAlarmsDenied;

  @override
  String toString() =>
      'ReconcileResult(pending: $pendingCount, scheduled: $scheduledCount, '
      'canceled: $canceledCount, sentinel: $sentinelScheduled, '
      'exactAlarmsDenied: $exactAlarmsDenied)';
}

/// Desired notification candidate before slot allocation.
typedef _Candidate = ({
  String planId,
  String blockId,
  String actionType,
  String kind,
  int triggerUtcMs,
});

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
/// ledger, cancels superseded OS notifications (plan regeneration retires
/// the previous plan's pending ids), schedules new ones, and persists
/// every transition. Matched pending rows keep their `os_notif_id` across
/// passes (stable allocation; new ids continue past the ledger maximum),
/// so an unchanged plan reconciles as a no-op.
///
/// Failure posture: gateway errors propagate to the caller. The OS calls
/// cannot join the DB write transaction, so a mid-pass plugin failure may
/// leave the ledger one pass behind the OS — the next reconcile (resume,
/// plan edit, 12 h top-up) converges it. Call sites that must not fail the
/// user action (plan generation, app resume) catch and defer to that next
/// pass.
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

  /// Reconciles the OS pending set with the current plans' future blocks.
  ///
  /// Triggers (spec §5.4.1): plan generation completion (PlanController
  /// hook), timeline load, app-resume lifecycle, and the 12 h workmanager
  /// top-up (`background_tasks.dart`).
  Future<ReconcileResult> reconcileQueue() async {
    final now = _nowUtcMs();
    final exact = await gateway.canScheduleExactNotifications();
    _exactAlarmsDenied = !exact;

    final desired = await _desiredEntries(now);
    final existing = await _pendingRows();
    final desiredKeys = {
      for (final entry in desired)
        _keyOf(entry.planId, entry.blockId, entry.kind, entry.triggerUtcMs),
    };
    final existingKeys = {
      for (final row in existing) _keyOf(row.planId, row.blockId, row.notifKind, row.triggerUtcMs),
    };

    var retired = 0;
    for (final row in existing) {
      if (desiredKeys.contains(_keyOf(row.planId, row.blockId, row.notifKind, row.triggerUtcMs))) {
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
      retired++;
    }

    var nextId = await _nextOsNotifId();
    var scheduled = 0;
    for (final entry in desired) {
      if (existingKeys.contains(
        _keyOf(entry.planId, entry.blockId, entry.kind, entry.triggerUtcMs),
      )) {
        continue;
      }
      final id = nextId++;
      await gateway.zonedSchedule(
        id: id,
        title: entry.title,
        body: entry.body,
        triggerUtcMs: entry.triggerUtcMs,
        exact: exact,
        payload: entry.blockId ?? 'sentinel',
      );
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
      sentinelScheduled: desired.any((entry) => entry.kind == 'SENTINEL'),
      exactAlarmsDenied: _exactAlarmsDenied,
    );
  }

  ({String planId, String? blockId, String kind, int triggerUtcMs}) _keyOf(
    String planId,
    String? blockId,
    String kind,
    int triggerUtcMs,
  ) => (planId: planId, blockId: blockId, kind: kind, triggerUtcMs: triggerUtcMs);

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

  /// All future START (and due PRE_ALERT) candidates from current plans,
  /// sorted by trigger, PRE_ALERT before START at equal instants, then by
  /// block id for determinism.
  Future<List<_Candidate>> _candidates(int now) async {
    final withBlocks = await planRepository.getAllCurrentPlansWithBlocks();
    final candidates = <_Candidate>[];
    for (final entry in withBlocks) {
      for (final block in entry.blocks) {
        if (!_notifiedTypes.contains(block.actionType)) {
          continue;
        }
        if (block.startUtcMs > now) {
          candidates.add((
            planId: entry.plan.id,
            blockId: block.id,
            actionType: block.actionType,
            kind: 'START',
            triggerUtcMs: block.startUtcMs,
          ));
        }
        final preAlertTrigger = block.startUtcMs - _preAlertLeadMs;
        if (_preAlertTypes.contains(block.actionType) && preAlertTrigger > now) {
          candidates.add((
            planId: entry.plan.id,
            blockId: block.id,
            actionType: block.actionType,
            kind: 'PRE_ALERT',
            triggerUtcMs: preAlertTrigger,
          ));
        }
      }
    }
    candidates.sort(_compareCandidates);
    return candidates;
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

  static int _kindRank(String kind) => kind == 'PRE_ALERT' ? 0 : 1;

  ({String title, String body}) _copyFor(String actionType, String kind) {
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
      'SEEK_LIGHT' => (title: 'Seek light', body: 'Bright light now helps shift your body clock.'),
      'AVOID_LIGHT' => (
        title: 'Avoid bright light',
        body: 'Dim the lights or wear sunglasses now.',
      ),
      'SLEEP' => (
        title: 'Sleep time',
        body: 'Darkness now. If unable to sleep, remain in darkness with eye mask on.',
      ),
      'NAP' => (title: 'Nap window', body: 'A short nap is scheduled now.'),
      'MELATONIN' => (title: 'Melatonin', body: 'Take your scheduled melatonin dose now.'),
      'CAFFEINE_CUTOFF' => (
        title: 'Caffeine cutoff',
        body: 'No more caffeine from now until after sleep.',
      ),
      _ => (title: 'Jet lag alert', body: 'Your plan has a transition now.'),
    };
  }

  _Desired _entryFor(_Candidate candidate) {
    final copy = _copyFor(candidate.actionType, candidate.kind);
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
