import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/core/notifications/background_tasks.dart';
import 'package:jetlag_manager/core/notifications/notification_gateway.dart';
import 'package:jetlag_manager/core/notifications/notification_tap_router.dart';
import 'package:jetlag_manager/core/notifications/rolling_scheduler.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/plan_repository.dart';
import 'package:jetlag_manager/data/repositories/profile_repository.dart';
import 'package:jetlag_manager/data/repositories/trip_repository.dart';

final class FakeNotificationGateway implements NotificationGateway {
  bool canExact = true;
  bool initialized = false;
  bool permissionRequested = false;

  /// When set, `zonedSchedule` blocks until the test completes it (mutex test).
  Completer<void>? scheduleGate;
  final Completer<void> _enteredSchedule = Completer<void>();
  Future<void> get enteredSchedule => _enteredSchedule.future;

  /// The fake OS pending store: `cancel` removes, `pendingNotificationRequests`
  /// reports it — exactly like the real plugin's OS-side state.
  final scheduled =
      <({int id, String title, String body, int triggerUtcMs, bool exact, String? payload})>[];
  final canceled = <int>[];

  /// Simulates an OS-side loss (entry dropped without our knowledge).
  void dropOsEntry(int id) => scheduled.removeWhere((entry) => entry.id == id);

  /// Simulates a stale OS entry the ledger knows nothing about.
  void injectOsEntry(int id) => scheduled.add((
    id: id,
    title: 'orphan',
    body: '',
    triggerUtcMs: 0,
    exact: true,
    payload: null,
  ));

  @override
  Future<void> initialize() async => initialized = true;

  @override
  Future<bool> canScheduleExactNotifications() async => canExact;

  @override
  Future<void> zonedSchedule({
    required int id,
    required String title,
    required String body,
    required int triggerUtcMs,
    required bool exact,
    String? payload,
  }) async {
    if (!_enteredSchedule.isCompleted) {
      _enteredSchedule.complete();
    }
    final gate = scheduleGate;
    if (gate != null) {
      await gate.future;
    }
    scheduled.add((
      id: id,
      title: title,
      body: body,
      triggerUtcMs: triggerUtcMs,
      exact: exact,
      payload: payload,
    ));
  }

  @override
  Future<void> cancel(int id) async {
    canceled.add(id);
    scheduled.removeWhere((entry) => entry.id == id);
  }

  @override
  Future<List<({int id, String? payload})>> pendingNotificationRequests() async {
    return [for (final entry in scheduled) (id: entry.id, payload: entry.payload)];
  }

  @override
  Future<void> requestNotificationsPermission() async => permissionRequested = true;

  @override
  Future<NotificationPermissionStatus> notificationPermissionStatus() async =>
      NotificationPermissionStatus.authorized;
}

final class _ThrowingGateway implements NotificationGateway {
  @override
  Future<void> initialize() async => throw StateError('plugin unavailable');

  @override
  Future<bool> canScheduleExactNotifications() async => throw StateError('plugin unavailable');

  @override
  Future<void> zonedSchedule({
    required int id,
    required String title,
    required String body,
    required int triggerUtcMs,
    required bool exact,
    String? payload,
  }) async => throw StateError('plugin unavailable');

  @override
  Future<void> cancel(int id) async => throw StateError('plugin unavailable');

  @override
  Future<List<({int id, String? payload})>> pendingNotificationRequests() async =>
      throw StateError('plugin unavailable');

  @override
  Future<void> requestNotificationsPermission() async => throw StateError('plugin unavailable');

  @override
  Future<NotificationPermissionStatus> notificationPermissionStatus() async =>
      throw StateError('plugin unavailable');
}

const int _hourMs = Duration.millisecondsPerHour;
const int _minuteMs = Duration.millisecondsPerMinute;

void main() {
  late AppDatabase db;
  late FakeNotificationGateway gateway;
  late PlanRepository plans;
  late RollingScheduler scheduler;
  late int nowMs;
  final t0 = DateTime.utc(2026, 12).millisecondsSinceEpoch;

  setUp(() async {
    db = AppDatabase.memory();
    addTearDown(db.close);
    gateway = FakeNotificationGateway();
    plans = PlanRepository(db);
    nowMs = t0;
    scheduler = RollingScheduler(
      db: db,
      planRepository: plans,
      gateway: gateway,
      nowUtcMs: () => nowMs,
    );
    await ProfileRepository(db).upsert(
      const ProfileUpsert(
        id: 'profile-1',
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: 'INTERMEDIATE',
        ageYears: 30,
        sex: 'FEMALE',
      ),
    );
    await TripRepository(db).createTrip(
      const TripUpsert(
        id: 'trip-1',
        profileId: 'profile-1',
        title: 'BLR to SFO',
        status: 'UPCOMING',
        homeIanaTz: 'Asia/Kolkata',
      ),
    );
  });

  BlockUpsert blk(
    String id,
    int startMs,
    int endMs,
    String type, {
    String context = 'GROUND_DAY',
    int priority = 1,
  }) {
    return BlockUpsert(
      id: id,
      startUtcMs: startMs,
      endUtcMs: endMs,
      actionType: type,
      contextEnv: context,
      guidanceCode: 'test_guidance',
      priority: priority,
    );
  }

  Future<CircadianPlan> seedPlan(
    String planId,
    List<BlockUpsert> blocks, {
    String segmentType = 'OUTBOUND',
    String profileSnapshotJson = '{}',
  }) {
    final start = blocks.first.startUtcMs;
    final end = blocks.map((b) => b.endUtcMs).reduce((a, b) => a > b ? a : b);
    return plans.savePlan(
      PlanUpsert(
        id: planId,
        tripId: 'trip-1',
        segmentType: segmentType,
        strategy: 'SHIFT_ADVANCE',
        engineVersion: 'test-engine',
        profileSnapshotJson: profileSnapshotJson,
        horizonStartUtcMs: start,
        horizonEndUtcMs: end,
      ),
      blocks: blocks,
    );
  }

  Future<List<ScheduledNotification>> pendingRows() {
    return (db.select(db.scheduledNotifications)
          ..where((row) => row.status.equals('PENDING'))
          ..orderBy([(row) => OrderingTerm.asc(row.triggerUtcMs)]))
        .get();
  }

  test('80 future transitions schedule exactly 55 + sentinel (56 pending max)', () async {
    final blocks = [
      for (var i = 0; i < 80; i++)
        blk('b$i', t0 + (i + 1) * _hourMs, t0 + (i + 1) * _hourMs + 30 * _minuteMs, 'SEEK_LIGHT'),
    ];
    await seedPlan('plan-1', blocks);

    final result = await scheduler.reconcileQueue();

    expect(result.pendingCount, 56);
    expect(result.sentinelScheduled, isTrue);
    expect(result.exactAlarmsDenied, isFalse);
    expect(scheduler.exactAlarmsDenied, isFalse);
    expect(gateway.scheduled, hasLength(56));
    expect(gateway.scheduled.every((entry) => entry.exact), isTrue);

    final rows = await pendingRows();
    expect(rows, hasLength(56));
    expect(rows.where((row) => row.notifKind == 'START'), hasLength(55));
    final sentinel = rows.singleWhere((row) => row.notifKind == 'SENTINEL');
    // Sentinel fires 30 min before the first unscheduled transition (index 55).
    expect(sentinel.triggerUtcMs, blocks[55].startUtcMs - 30 * _minuteMs);
    expect(sentinel.blockId, isNull);
    final sentinelCall = gateway.scheduled.singleWhere((entry) => entry.id == sentinel.osNotifId);
    expect(sentinelCall.body, 'Open app to load your next jet lag alerts');
    expect(sentinelCall.triggerUtcMs, sentinel.triggerUtcMs);
    // Payloads are tap deep-link JSON (design §2): sentinel migrates from
    // the legacy plain 'sentinel' string to {planId, blockId: null}.
    final startCall = gateway.scheduled.singleWhere((entry) => entry.id == rows.first.osNotifId);
    expect(NotificationPayload.decode(startCall.payload).planId, 'plan-1');
    expect(NotificationPayload.decode(startCall.payload).blockId, rows.first.blockId);
    expect(sentinelCall.payload, isNot('sentinel'));
    expect(NotificationPayload.decode(sentinelCall.payload).planId, 'plan-1');
    expect(NotificationPayload.decode(sentinelCall.payload).blockId, isNull);
  });

  test('pre-alerts only for AVOID_LIGHT/SLEEP at start-15m; unnotified types skipped', () async {
    const types = [
      'SEEK_LIGHT',
      'AVOID_LIGHT',
      'SLEEP',
      'NAP',
      'MELATONIN',
      'CAFFEINE_CUTOFF',
      'CAFFEINE_OK',
      'NEUTRAL',
    ];
    final blocks = [
      for (var i = 0; i < types.length; i++)
        blk(
          'b$i',
          t0 + (i + 1) * _hourMs,
          types[i] == 'MELATONIN' || types[i] == 'CAFFEINE_CUTOFF'
              ? t0 + (i + 1) * _hourMs
              : t0 + (i + 1) * _hourMs + 30 * _minuteMs,
          types[i],
        ),
    ];
    await seedPlan('plan-1', blocks);

    final result = await scheduler.reconcileQueue();

    // 6 START + 2 PRE_ALERT + 1 WAKE (SLEEP), no sentinel.
    expect(result.pendingCount, 9);
    expect(result.sentinelScheduled, isFalse);
    final rows = await pendingRows();
    final startsByBlock = {
      for (final row in rows.where((row) => row.notifKind == 'START')) row.blockId!: row,
    };
    expect(startsByBlock.keys, containsAll(['b0', 'b1', 'b2', 'b3', 'b4', 'b5']));
    expect(startsByBlock.keys, isNot(contains('b6')));
    expect(startsByBlock.keys, isNot(contains('b7')));
    expect(startsByBlock['b1']!.triggerUtcMs, blocks[1].startUtcMs);
    // AVOID_LIGHT (b1) and SLEEP (b2) pre-alerts exactly 15 min early.
    final preAlerts = rows.where((row) => row.notifKind == 'PRE_ALERT').toList();
    expect(preAlerts.map((row) => row.blockId), containsAll(['b1', 'b2']));
    expect(preAlerts, hasLength(2));
    for (final row in preAlerts) {
      final block = blocks.singleWhere((b) => b.id == row.blockId);
      expect(row.triggerUtcMs, block.startUtcMs - 15 * _minuteMs);
    }
    final wake = rows.singleWhere((row) => row.notifKind == 'WAKE');
    expect(wake.blockId, 'b2');
    expect(wake.triggerUtcMs, blocks[2].endUtcMs);
  });

  test('heavy pre-alert load still caps at 56 pending (55 candidates + sentinel)', () async {
    final blocks = [
      for (var i = 0; i < 40; i++)
        blk('b$i', t0 + (i + 1) * _hourMs, t0 + (i + 1) * _hourMs + 30 * _minuteMs, 'SLEEP'),
    ];
    await seedPlan('plan-1', blocks);

    final result = await scheduler.reconcileQueue();

    expect(result.pendingCount, 56);
    expect(gateway.scheduled, hasLength(56));
    // Each separate SLEEP run emits a pre-alert, START and WAKE; the sentinel
    // sits 30 min before candidate index 55 and the 56th row is the sentinel.
    final candidates = <int>[
      for (final b in blocks) ...[b.startUtcMs - 15 * _minuteMs, b.startUtcMs, b.endUtcMs],
    ]..sort();
    final sentinel = gateway.scheduled.singleWhere(
      (entry) => entry.body == 'Open app to load your next jet lag alerts',
    );
    expect(sentinel.triggerUtcMs, candidates[55] - 30 * _minuteMs);
    final rows = await pendingRows();
    expect(rows, hasLength(56));
    expect(rows.where((row) => row.notifKind == 'SENTINEL'), hasLength(1));
    expect(rows.where((row) => row.notifKind == 'WAKE'), isNotEmpty);
  });

  test('regeneration cancels prior pending ids and allocates fresh stable ids', () async {
    await seedPlan('plan-1', [
      blk('a0', t0 + _hourMs, t0 + _hourMs + 30 * _minuteMs, 'SEEK_LIGHT'),
      blk('a1', t0 + 2 * _hourMs, t0 + 2 * _hourMs + 30 * _minuteMs, 'SLEEP'),
    ]);
    await scheduler.reconcileQueue();
    final oldIds = (await pendingRows()).map((row) => row.osNotifId).toSet();
    expect(oldIds, hasLength(4)); // 2 START + 1 PRE_ALERT + 1 WAKE.

    // Regenerate: savePlan demotes plan-1 and inserts entirely new blocks.
    await seedPlan('plan-2', [
      blk('c0', t0 + 5 * _hourMs, t0 + 5 * _hourMs + 30 * _minuteMs, 'SEEK_LIGHT'),
      blk('c1', t0 + 6 * _hourMs, t0 + 6 * _hourMs + 30 * _minuteMs, 'NAP'),
    ]);
    final result = await scheduler.reconcileQueue();

    expect(result.canceledCount, oldIds.length);
    expect(gateway.canceled, containsAll(oldIds));
    final oldRows = await db.select(db.scheduledNotifications).get();
    for (final row in oldRows.where((row) => oldIds.contains(row.osNotifId))) {
      expect(row.status, 'CANCELED');
    }
    final newRows = await pendingRows();
    expect(newRows, hasLength(2));
    // Fresh ids continue past the previous maximum (stable allocation).
    final newIds = newRows.map((row) => row.osNotifId).toSet();
    expect(newIds.intersection(oldIds), isEmpty);
    expect(newIds.every((id) => id > oldIds.reduce((a, b) => a > b ? a : b)), isTrue);
  });

  test('denied exact alarms fall back to inexact and raise the denied flag', () async {
    gateway.canExact = false;
    await seedPlan('plan-1', [
      blk('b0', t0 + _hourMs, t0 + _hourMs + 30 * _minuteMs, 'SEEK_LIGHT'),
    ]);

    final result = await scheduler.reconcileQueue();

    expect(result.exactAlarmsDenied, isTrue);
    expect(scheduler.exactAlarmsDenied, isTrue);
    expect(gateway.scheduled.single.exact, isFalse);
  });

  test('pregnancy profile suppresses melatonin notifications from an existing plan', () async {
    await seedPlan('plan-1', [
      blk('m', t0 + _hourMs, t0 + _hourMs, 'MELATONIN', priority: 2),
      blk('s', t0 + 2 * _hourMs, t0 + 2 * _hourMs + 30 * _minuteMs, 'SEEK_LIGHT'),
    ]);
    await ProfileRepository(db).upsert(
      const ProfileUpsert(
        id: 'profile-1',
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: 'INTERMEDIATE',
        ageYears: 30,
        sex: 'FEMALE',
        pregnantOrNursing: true,
      ),
    );
    await scheduler.reconcileQueue();
    expect(gateway.scheduled.any((entry) => entry.title == 'Melatonin'), isFalse);
    expect(gateway.scheduled, isNotEmpty);
  });

  test('caregiver warning for retinal/photosensitive profile rewrites seek-light copy', () async {
    await seedPlan('plan-1', [blk('s', t0 + _hourMs, t0 + _hourMs + 30 * _minuteMs, 'SEEK_LIGHT')]);
    await ProfileRepository(db).upsert(
      const ProfileUpsert(
        id: 'profile-1',
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: 'INTERMEDIATE',
        ageYears: 30,
        sex: 'FEMALE',
        retinalDisease: true,
      ),
    );
    await scheduler.reconcileQueue();
    final notification = gateway.scheduled.single;
    expect(notification.title, 'Capped light only');
    expect(notification.body, contains('avoid direct outdoor sun'));
  });

  test(
    'profile safety edit after scheduling rewrites seek-light copy and cancels melatonin',
    () async {
      await seedPlan('plan-1', [
        blk('s', t0 + _hourMs, t0 + _hourMs + 30 * _minuteMs, 'SEEK_LIGHT'),
        blk('m', t0 + 2 * _hourMs, t0 + 2 * _hourMs, 'MELATONIN', priority: 2),
      ]);
      await scheduler.reconcileQueue();
      expect(gateway.scheduled.map((entry) => entry.title), contains('Seek light'));
      expect(gateway.scheduled.map((entry) => entry.title), contains('Melatonin'));
      final ids = {for (final entry in gateway.scheduled) entry.title: entry.id};

      // Same scheduler instance: safety copy change must reschedule in place;
      // contraindicated melatonin must be canceled.
      await ProfileRepository(db).upsert(
        const ProfileUpsert(
          id: 'profile-1',
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: 'INTERMEDIATE',
          ageYears: 30,
          sex: 'FEMALE',
          retinalDisease: true,
          pregnantOrNursing: true,
        ),
      );
      await scheduler.reconcileQueue();
      expect(gateway.scheduled.map((entry) => entry.title), isNot(contains('Seek light')));
      expect(gateway.scheduled.map((entry) => entry.title), contains('Capped light only'));
      expect(gateway.scheduled.map((entry) => entry.title), isNot(contains('Melatonin')));
      expect(gateway.canceled, contains(ids['Seek light']));
      expect(gateway.canceled, contains(ids['Melatonin']));
    },
  );

  test('bipolar profile suppresses seek-light notifications from an existing plan', () async {
    await seedPlan('plan-1', [blk('s', t0 + _hourMs, t0 + _hourMs + 30 * _minuteMs, 'SEEK_LIGHT')]);
    await scheduler.reconcileQueue();
    expect(gateway.scheduled, hasLength(1));
    await ProfileRepository(db).upsert(
      const ProfileUpsert(
        id: 'profile-1',
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: 'INTERMEDIATE',
        ageYears: 30,
        sex: 'FEMALE',
        bipolarHistory: true,
      ),
    );
    await scheduler.reconcileQueue();
    expect(gateway.scheduled, isEmpty);
  });

  test('fresh bipolar plan keeps allowed phase-delay seek-light notifications', () async {
    await seedPlan(
      'plan-1',
      [blk('s', t0 + _hourMs, t0 + _hourMs + 30 * _minuteMs, 'SEEK_LIGHT')],
      profileSnapshotJson: jsonEncode({
        'profile': {
          'clinical_screen': {'bipolar_history': true, 'light_perception': true},
        },
      }),
    );
    await ProfileRepository(db).upsert(
      const ProfileUpsert(
        id: 'profile-1',
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: 'INTERMEDIATE',
        ageYears: 30,
        sex: 'FEMALE',
        bipolarHistory: true,
      ),
    );
    await scheduler.reconcileQueue();
    expect(gateway.scheduled, hasLength(1));
    expect(gateway.scheduled.single.title, 'Seek light');
  });

  test('reconcile is idempotent: identical desired set cancels/schedules nothing', () async {
    await seedPlan('plan-1', [
      blk('b0', t0 + _hourMs, t0 + _hourMs + 30 * _minuteMs, 'SLEEP'),
      blk('b1', t0 + 2 * _hourMs, t0 + 2 * _hourMs + 30 * _minuteMs, 'SEEK_LIGHT'),
    ]);
    await scheduler.reconcileQueue();
    final idsAfterFirst = (await pendingRows()).map((row) => row.osNotifId).toSet();
    final scheduledAfterFirst = gateway.scheduled.length;

    final second = await scheduler.reconcileQueue();

    expect(second.scheduledCount, 0);
    expect(second.canceledCount, 0);
    expect(gateway.scheduled, hasLength(scheduledAfterFirst));
    expect((await pendingRows()).map((row) => row.osNotifId).toSet(), idsAfterFirst);
    expect((await pendingRows()).where((row) => row.notifKind == 'WAKE'), hasLength(1));
  });

  test('split core SLEEP run emits one START/pre-alert and one WAKE at run end', () async {
    await seedPlan('plan-1', [
      blk('sleep-a', t0 + _hourMs, t0 + 2 * _hourMs, 'SLEEP', context: 'GROUND_NIGHT'),
      blk('sleep-b', t0 + 2 * _hourMs, t0 + 3 * _hourMs, 'SLEEP', context: 'IN_FLIGHT'),
      blk('after', t0 + 3 * _hourMs, t0 + 4 * _hourMs, 'NEUTRAL'),
    ]);

    final result = await scheduler.reconcileQueue();

    expect(result.pendingCount, 3);
    final rows = await pendingRows();
    expect(rows.map((row) => row.notifKind), ['PRE_ALERT', 'START', 'WAKE']);
    expect(rows.every((row) => row.blockId == 'sleep-a'), isTrue);
    expect(rows[0].triggerUtcMs, t0 + _hourMs - 15 * _minuteMs);
    expect(rows[1].triggerUtcMs, t0 + _hourMs);
    expect(rows[2].triggerUtcMs, t0 + 3 * _hourMs);
    expect(rows.where((row) => row.blockId == 'sleep-b'), isEmpty);
    final wake = gateway.scheduled.singleWhere((entry) => entry.id == rows[2].osNotifId);
    expect(wake.title, 'Time to wake');
    expect(
      wake.body,
      'Your planned sleep block has ended. Get up and start the next block of your plan.',
    );
    final payload = NotificationPayload.decode(wake.payload);
    expect(payload.planId, 'plan-1');
    expect(payload.blockId, 'sleep-a');
  });

  test('core SLEEP run coalesces across contiguous segment plan rows', () async {
    await seedPlan('plan-out', [blk('sleep-a', t0 + _hourMs, t0 + 2 * _hourMs, 'SLEEP')]);
    await seedPlan('plan-home', [
      blk('sleep-b', t0 + 2 * _hourMs, t0 + 3 * _hourMs, 'SLEEP', context: 'IN_FLIGHT'),
      blk('after', t0 + 3 * _hourMs, t0 + 4 * _hourMs, 'NEUTRAL'),
    ], segmentType: 'HOMEBOUND');

    final result = await scheduler.reconcileQueue();

    expect(result.pendingCount, 3);
    final rows = await pendingRows();
    expect(rows.map((row) => row.notifKind), ['PRE_ALERT', 'START', 'WAKE']);
    expect(rows.every((row) => row.blockId == 'sleep-a'), isTrue);
    expect(rows.every((row) => row.planId == 'plan-out'), isTrue);
    expect(rows[0].triggerUtcMs, t0 + _hourMs - 15 * _minuteMs);
    expect(rows[1].triggerUtcMs, t0 + _hourMs);
    expect(rows[2].triggerUtcMs, t0 + 3 * _hourMs);
    expect(rows.where((row) => row.planId == 'plan-home'), isEmpty);
  });

  test('SLEEP followed by NEUTRAL yields WAKE at sleep end', () async {
    await seedPlan('plan-1', [
      blk('sleep', t0 + _hourMs, t0 + 2 * _hourMs, 'SLEEP'),
      blk('neutral', t0 + 2 * _hourMs, t0 + 3 * _hourMs, 'NEUTRAL'),
    ]);

    await scheduler.reconcileQueue();

    final rows = await pendingRows();
    expect(rows.map((row) => row.notifKind), ['PRE_ALERT', 'START', 'WAKE']);
    final wake = rows.singleWhere((row) => row.notifKind == 'WAKE');
    expect(wake.blockId, 'sleep');
    expect(wake.triggerUtcMs, t0 + 2 * _hourMs);
  });

  test('NAP never emits WAKE', () async {
    await seedPlan('plan-1', [blk('nap', t0 + _hourMs, t0 + 2 * _hourMs, 'NAP')]);

    final result = await scheduler.reconcileQueue();

    expect(result.pendingCount, 1);
    final rows = await pendingRows();
    expect(rows.single.notifKind, 'START');
    expect(rows.single.blockId, 'nap');
  });

  test('WAKE ignores overlay markers and breaks on a gap between SLEEP blocks', () async {
    await seedPlan('plan-1', [
      blk('s1', t0 + _hourMs, t0 + 2 * _hourMs, 'SLEEP'),
      blk('marker', t0 + 2 * _hourMs, t0 + 2 * _hourMs, 'MELATONIN', priority: 2),
      blk('s2', t0 + 2 * _hourMs, t0 + 3 * _hourMs, 'SLEEP'),
      blk('gap', t0 + 3 * _hourMs, t0 + 3 * _hourMs + 30 * _minuteMs, 'NEUTRAL'),
      blk('s3', t0 + 4 * _hourMs, t0 + 5 * _hourMs, 'SLEEP'),
    ]);

    await scheduler.reconcileQueue();

    final rows = await pendingRows();
    final wakes = rows.where((row) => row.notifKind == 'WAKE').toList();
    expect(wakes.map((row) => row.blockId), ['s1', 's3']);
    expect(wakes.map((row) => row.triggerUtcMs), [t0 + 3 * _hourMs, t0 + 5 * _hourMs]);
    final starts = rows.where((row) => row.notifKind == 'START').toList();
    expect(starts.map((row) => row.blockId), containsAll(['s1', 'marker', 's3']));
    expect(starts.where((row) => row.blockId == 's2'), isEmpty);
  });

  test('regeneration cancels old WAKE and schedules a new WAKE at new sleep end', () async {
    await seedPlan('plan-1', [blk('old-sleep', t0 + _hourMs, t0 + 2 * _hourMs, 'SLEEP')]);
    await scheduler.reconcileQueue();
    final oldWake = (await pendingRows()).singleWhere((row) => row.notifKind == 'WAKE');

    await seedPlan('plan-2', [blk('new-sleep', t0 + 4 * _hourMs, t0 + 5 * _hourMs, 'SLEEP')]);
    final result = await scheduler.reconcileQueue();

    expect(result.canceledCount, 3);
    final oldWakeRow = await (db.select(
      db.scheduledNotifications,
    )..where((row) => row.osNotifId.equals(oldWake.osNotifId))).getSingle();
    expect(oldWakeRow.status, 'CANCELED');
    expect(gateway.canceled, contains(oldWake.osNotifId));
    final newWake = (await pendingRows()).singleWhere((row) => row.notifKind == 'WAKE');
    expect(newWake.blockId, 'new-sleep');
    expect(newWake.triggerUtcMs, t0 + 5 * _hourMs);
    expect(newWake.osNotifId, isNot(oldWake.osNotifId));
  });

  test('past blocks ignored; pre-alert dropped when its trigger already passed', () async {
    await seedPlan('plan-1', [
      blk('past', t0 - _hourMs, t0 - 30 * _minuteMs, 'SEEK_LIGHT'),
      blk('soon', t0 + 10 * _minuteMs, t0 + 40 * _minuteMs, 'SLEEP'),
    ]);

    final result = await scheduler.reconcileQueue();

    // The imminent SLEEP START (pre-alert would be t0-5m, in the past) and
    // its WAKE at the block end.
    expect(result.pendingCount, 2);
    final rows = await pendingRows();
    expect(rows.map((row) => row.notifKind), ['START', 'WAKE']);
    expect(rows.every((row) => row.blockId == 'soon'), isTrue);
  });

  test('pending rows past their trigger are marked FIRED, not re-canceled', () async {
    await seedPlan('plan-1', [
      blk('b0', t0 + _hourMs, t0 + _hourMs + 30 * _minuteMs, 'SEEK_LIGHT'),
      blk('b1', t0 + 3 * _hourMs, t0 + 3 * _hourMs + 30 * _minuteMs, 'SEEK_LIGHT'),
    ]);
    await scheduler.reconcileQueue();
    final firedId = (await pendingRows()).firstWhere((row) => row.blockId == 'b0').osNotifId;

    nowMs = t0 + 2 * _hourMs; // b0's trigger is now in the past.
    await scheduler.reconcileQueue();

    final fired = await (db.select(
      db.scheduledNotifications,
    )..where((row) => row.osNotifId.equals(firedId))).getSingle();
    expect(fired.status, 'FIRED');
    expect(gateway.canceled, isNot(contains(firedId)));
    expect((await pendingRows()).map((row) => row.blockId), ['b1']);
  });

  test('sentinel skipped when its trigger would already be in the past', () async {
    // 56 SEEK starts 20 seconds apart: candidate 55 fires ~19 min from now,
    // so slot55-30m is past and no sentinel may be scheduled in the past.
    final blocks = [
      for (var i = 0; i < 56; i++)
        blk(
          'b$i',
          t0 + Duration(seconds: 60 + i * 20).inMilliseconds,
          t0 + Duration(seconds: 60 + i * 20).inMilliseconds + 10 * _minuteMs,
          'SEEK_LIGHT',
        ),
    ];
    await seedPlan('plan-1', blocks);

    final result = await scheduler.reconcileQueue();

    expect(result.pendingCount, 55);
    expect(result.sentinelScheduled, isFalse);
  });

  test('soft-deleted trip plans contribute no candidates', () async {
    await TripRepository(db).createTrip(
      const TripUpsert(
        id: 'trip-2',
        profileId: 'profile-1',
        title: 'Gone soon',
        status: 'UPCOMING',
        homeIanaTz: 'Asia/Kolkata',
      ),
    );
    await plans.savePlan(
      PlanUpsert(
        id: 'plan-gone',
        tripId: 'trip-2',
        segmentType: 'OUTBOUND',
        strategy: 'SHIFT_ADVANCE',
        engineVersion: 'test-engine',
        profileSnapshotJson: '{}',
        horizonStartUtcMs: t0 + _hourMs,
        horizonEndUtcMs: t0 + 2 * _hourMs,
      ),
      blocks: [blk('gone0', t0 + _hourMs, t0 + _hourMs + 30 * _minuteMs, 'SEEK_LIGHT')],
    );
    await TripRepository(db).softDelete('trip-2');

    final result = await scheduler.reconcileQueue();

    expect(result.pendingCount, 0);
  });

  test('runRollingTopUp returns true on success and false when the pass fails', () async {
    await seedPlan('plan-1', [
      blk('b0', t0 + _hourMs, t0 + _hourMs + 30 * _minuteMs, 'SEEK_LIGHT'),
    ]);
    expect(
      await runRollingTopUp(db: db, planRepository: plans, gateway: gateway, nowUtcMs: () => t0),
      isTrue,
    );
    expect(gateway.initialized, isTrue);
    expect(gateway.scheduled, hasLength(1));

    expect(
      await runRollingTopUp(
        db: db,
        planRepository: plans,
        gateway: _ThrowingGateway(),
        nowUtcMs: () => t0,
      ),
      isFalse,
    );
  });

  test('concurrent reconciles serialize and coalesce (no dup rows or orphans)', () async {
    await seedPlan('plan-1', [
      blk('b0', t0 + _hourMs, t0 + _hourMs + 30 * _minuteMs, 'SEEK_LIGHT'),
      blk('b1', t0 + 2 * _hourMs, t0 + 2 * _hourMs + 30 * _minuteMs, 'SEEK_LIGHT'),
      blk('b2', t0 + 3 * _hourMs, t0 + 3 * _hourMs + 30 * _minuteMs, 'SEEK_LIGHT'),
    ]);
    final gate = Completer<void>();
    gateway.scheduleGate = gate;

    final first = scheduler.reconcileQueue();
    await gateway.enteredSchedule; // first pass is inside zonedSchedule now.
    final second = scheduler.reconcileQueue();
    final third = scheduler.reconcileQueue();
    gate.complete();

    final results = await Future.wait([first, second, third]);
    expect(results[0].scheduledCount, 3);
    // Overlapping callers coalesced onto the single follow-up pass, which
    // found everything already scheduled.
    expect(results[1].scheduledCount, 0);
    expect(results[2].scheduledCount, 0);

    final rows = await pendingRows();
    expect(rows, hasLength(3));
    expect(rows.map((row) => row.osNotifId).toSet(), hasLength(3));
    expect(gateway.scheduled.map((entry) => entry.id).toSet(), hasLength(3));
    expect(gateway.canceled, isEmpty);
  });

  test('exact/inexact flips reschedule matched rows in both directions', () async {
    await seedPlan('plan-1', [
      blk('b0', t0 + _hourMs, t0 + _hourMs + 30 * _minuteMs, 'SEEK_LIGHT'),
      blk('b1', t0 + 2 * _hourMs, t0 + 2 * _hourMs + 30 * _minuteMs, 'SEEK_LIGHT'),
    ]);
    await scheduler.reconcileQueue();
    final ids = (await pendingRows()).map((row) => row.osNotifId).toSet();
    expect(gateway.scheduled.every((entry) => entry.exact), isTrue);

    gateway.canExact = false;
    final flippedDown = await scheduler.reconcileQueue();
    expect(flippedDown.scheduledCount, 0);
    expect(flippedDown.rescheduledCount, 2);
    expect(gateway.canceled, containsAll(ids));
    expect(gateway.scheduled.map((entry) => entry.id).toSet(), ids);
    expect(gateway.scheduled.every((entry) => !entry.exact), isTrue);
    expect((await pendingRows()).map((row) => row.osNotifId).toSet(), ids);

    gateway.canExact = true;
    final flippedUp = await scheduler.reconcileQueue();
    expect(flippedUp.rescheduledCount, 2);
    expect(gateway.scheduled.every((entry) => entry.exact), isTrue);
    expect((await pendingRows()).map((row) => row.osNotifId).toSet(), ids);
  });

  test('cold-start scheduler re-establishes exactness truth for matched rows', () async {
    await seedPlan('plan-1', [
      blk('b0', t0 + _hourMs, t0 + _hourMs + 30 * _minuteMs, 'SEEK_LIGHT'),
    ]);
    await scheduler.reconcileQueue();

    final restarted = RollingScheduler(
      db: db,
      planRepository: plans,
      gateway: gateway,
      nowUtcMs: () => nowMs,
    );
    final result = await restarted.reconcileQueue();

    expect(result.scheduledCount, 0);
    expect(result.rescheduledCount, 1);
    expect((await pendingRows()).single.blockId, 'b0');
  });

  test('OS diff: missing OS entries rescheduled, orphan OS entries canceled', () async {
    await seedPlan('plan-1', [
      blk('b0', t0 + _hourMs, t0 + _hourMs + 30 * _minuteMs, 'SEEK_LIGHT'),
      blk('b1', t0 + 2 * _hourMs, t0 + 2 * _hourMs + 30 * _minuteMs, 'SEEK_LIGHT'),
    ]);
    await scheduler.reconcileQueue();
    final rows = await pendingRows();
    final lostId = rows.first.osNotifId;

    gateway.dropOsEntry(lostId); // OS lost one entry the ledger still tracks.
    final cancelsBefore = gateway.canceled.length;
    final rescheduled = await scheduler.reconcileQueue();
    expect(rescheduled.rescheduledCount, 1);
    // Reschedule without cancel (there was nothing OS-side to cancel).
    expect(gateway.canceled, hasLength(cancelsBefore));
    expect(
      gateway.scheduled.map((entry) => entry.id).toSet(),
      rows.map((r) => r.osNotifId).toSet(),
    );

    gateway.injectOsEntry(999); // Stale OS entry with no ledger row.
    final cleaned = await scheduler.reconcileQueue();
    expect(cleaned.canceledCount, 1);
    expect(gateway.canceled, contains(999));
    expect(gateway.scheduled.map((entry) => entry.id), isNot(contains(999)));
    expect(await pendingRows(), hasLength(2));
  });
}
