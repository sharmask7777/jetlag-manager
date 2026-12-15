import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/app.dart';
import 'package:jetlag_manager/core/notifications/notification_gateway.dart';
import 'package:jetlag_manager/core/notifications/rolling_scheduler.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/core/router.dart';
import 'package:jetlag_manager/core/time/clock_skew_guard.dart';
import 'package:jetlag_manager/core/time/clock_skew_service.dart';
import 'package:jetlag_manager/data/db/app_database.dart' hide ClockAnchor;
import 'package:jetlag_manager/data/repositories/plan_repository.dart';
import 'package:jetlag_manager/data/repositories/profile_repository.dart';
import 'package:jetlag_manager/data/repositories/trip_repository.dart';
import 'package:jetlag_manager/features/timeline/clock_skew_banner.dart';
import 'package:material_ui/material_ui.dart';

Finder byId(String id) =>
    find.byWidgetPredicate((widget) => widget is Semantics && widget.properties.identifier == id);

final class _FakeMonotonicClockSource implements MonotonicClockSource {
  MonotonicReading reading = const MonotonicReading(uptimeMs: 3600000, bootSessionId: 'boot-A');

  @override
  Future<MonotonicReading> readMonotonic() async => reading;
}

final class _FakeGateway implements NotificationGateway {
  Object? scheduleError;
  bool canExact = true;
  int scheduledCount = 0;
  int canExactCalls = 0;

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> canScheduleExactNotifications() async {
    canExactCalls++;
    return canExact;
  }

  @override
  Future<void> zonedSchedule({
    required int id,
    required String title,
    required String body,
    required int triggerUtcMs,
    required bool exact,
    String? payload,
  }) async {
    final error = scheduleError;
    if (error != null) {
      // The fake rethrows whatever the test configured, like the real plugin.
      // ignore: only_throw_errors
      throw error;
    }
    scheduledCount++;
  }

  @override
  Future<void> cancel(int id) async {}

  @override
  Future<List<({int id, String? payload})>> pendingNotificationRequests() async => const [];

  @override
  Future<void> requestNotificationsPermission() async {}

  @override
  Future<NotificationPermissionStatus> notificationPermissionStatus() async =>
      NotificationPermissionStatus.authorized;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const anchor = ClockAnchor(lastTrustedUtcMs: 1000, monotonicUptimeMs: 2000, bootSessionId: 'b');

  Future<void> pumpBanner(WidgetTester tester, Widget banner) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: Column(children: [banner])),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('tampered guard result shows the clock_skew_banner', (tester) async {
    await pumpBanner(
      tester,
      const ClockSkewBanner(result: ClockTampered(anchor: anchor, skewMs: 360000)),
    );
    expect(byId('clock_skew_banner'), findsOneWidget);
    expect(find.textContaining('Automatic date'), findsOneWidget);
  });

  testWidgets('trusted/reset/unavailable results render no banner', (tester) async {
    for (final result in <ClockGuardResult>[
      const ClockTrusted(anchor: anchor),
      const ClockAnchorReset(anchor: anchor),
      const ClockGuardUnavailable(),
    ]) {
      await pumpBanner(tester, ClockSkewBanner(result: result));
      expect(byId('clock_skew_banner'), findsNothing);
    }
  });

  testWidgets('exact alarm banner reflects the denied flag', (tester) async {
    await pumpBanner(tester, const ExactAlarmBanner(denied: true));
    expect(byId('exact_alarm_banner'), findsOneWidget);

    await pumpBanner(tester, const ExactAlarmBanner(denied: false));
    expect(byId('exact_alarm_banner'), findsNothing);
  });

  testWidgets('app resume reconciles notifications and records exact denial', (tester) async {
    final db = AppDatabase.memory();
    final nowMs = DateTime.utc(2026, 12).millisecondsSinceEpoch;
    final profile = await ProfileRepository(db).upsert(
      const ProfileUpsert(
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: 'INTERMEDIATE',
        ageYears: 30,
        sex: 'FEMALE',
      ),
    );
    final trip = await TripRepository(db).createTrip(
      TripUpsert(
        profileId: profile.id,
        title: 'BLR to SFO',
        status: 'UPCOMING',
        homeIanaTz: 'Asia/Kolkata',
      ),
    );
    final start = nowMs + const Duration(hours: 1).inMilliseconds;
    await PlanRepository(db).savePlan(
      PlanUpsert(
        tripId: trip.id,
        segmentType: 'OUTBOUND',
        strategy: 'SHIFT_ADVANCE',
        engineVersion: 'test-engine',
        profileSnapshotJson: '{}',
        horizonStartUtcMs: start,
        horizonEndUtcMs: start + const Duration(hours: 1).inMilliseconds,
      ),
      blocks: [
        BlockUpsert(
          id: 'resume-block',
          startUtcMs: start,
          endUtcMs: start + const Duration(minutes: 30).inMilliseconds,
          actionType: 'SEEK_LIGHT',
          contextEnv: 'GROUND_DAY',
          guidanceCode: 'seek_light',
        ),
      ],
    );
    final gateway = _FakeGateway()..canExact = false;
    final scheduler = RollingScheduler(
      db: db,
      planRepository: PlanRepository(db),
      gateway: gateway,
      nowUtcMs: () => nowMs,
    );
    // Real-async drain helper: router redirect + drift queries complete on
    // the real event loop, which fake-time pumpAndSettle alone starves
    // (loading spinner would animate forever). Same pattern as the
    // timeline tests' pumpUntilFound.
    Future<void> drainRealAsync() async {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          rollingSchedulerProvider.overrideWithValue(scheduler),
        ],
        child: const JetlagManagerApp(),
      ),
    );
    await drainRealAsync();

    await tester.runAsync(() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await Future<void>.delayed(const Duration(milliseconds: 400));
    });
    await tester.pump();

    expect(gateway.scheduledCount, 1);
    expect(scheduler.exactAlarmsDenied, isTrue);

    // A failing gateway on the next resume is swallowed, not a crash.
    gateway.scheduleError = StateError('plugin gone');
    await tester.runAsync(() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await Future<void>.delayed(const Duration(milliseconds: 400));
    });
    await tester.pump();
    expect(tester.takeException(), isNull);
    // Close on the real event loop: drift's executor shutdown does not
    // complete inside the fake-async zone (teardown would hang).
    await tester.runAsync(db.close);
  });

  testWidgets('resume rechecks the clock guard before reconciling (I7)', (tester) async {
    final db = AppDatabase.memory();
    var nowMs = DateTime.utc(2026, 12).millisecondsSinceEpoch;
    final profile = await ProfileRepository(db).upsert(
      const ProfileUpsert(
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: 'INTERMEDIATE',
        ageYears: 30,
        sex: 'FEMALE',
      ),
    );
    final trip = await TripRepository(db).createTrip(
      TripUpsert(
        profileId: profile.id,
        title: 'BLR to SFO',
        status: 'UPCOMING',
        homeIanaTz: 'Asia/Kolkata',
      ),
    );
    final start = nowMs + const Duration(hours: 2).inMilliseconds;
    await PlanRepository(db).savePlan(
      PlanUpsert(
        tripId: trip.id,
        segmentType: 'OUTBOUND',
        strategy: 'SHIFT_ADVANCE',
        engineVersion: 'test-engine',
        profileSnapshotJson: '{}',
        horizonStartUtcMs: start,
        horizonEndUtcMs: start + const Duration(hours: 1).inMilliseconds,
      ),
      blocks: [
        BlockUpsert(
          id: 'guard-block',
          startUtcMs: start,
          endUtcMs: start + const Duration(minutes: 30).inMilliseconds,
          actionType: 'SEEK_LIGHT',
          contextEnv: 'GROUND_DAY',
          guidanceCode: 'seek_light',
        ),
      ],
    );
    final gateway = _FakeGateway();
    final scheduler = RollingScheduler(
      db: db,
      planRepository: PlanRepository(db),
      gateway: gateway,
      nowUtcMs: () => nowMs,
    );
    final monotonic = _FakeMonotonicClockSource();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          rollingSchedulerProvider.overrideWithValue(scheduler),
          monotonicClockSourceProvider.overrideWithValue(monotonic),
          nowUtcMsProvider.overrideWithValue(() => nowMs),
          routerProvider.overrideWithValue(
            createAppRouter(
              hasProfile: () async => await ProfileRepository(db).getSingle() != null,
              initialLocation: '/trips/${trip.id}/plan',
            ),
          ),
        ],
        child: const JetlagManagerApp(),
      ),
    );
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // First guard check anchored the clock: trusted, no banner.
    expect(byId('clock_skew_banner'), findsNothing);
    final reconcileCallsBefore = gateway.canExactCalls;
    expect(reconcileCallsBefore, greaterThan(0)); // timeline-load reconcile ran.

    // Mid-flight manual clock change: wall +66 min, monotonic only +60 min.
    const minuteMs = Duration.millisecondsPerMinute;
    nowMs += 66 * minuteMs;
    monotonic.reading = const MonotonicReading(
      uptimeMs: 3600000 + 60 * minuteMs,
      bootSessionId: 'boot-A',
    );
    await tester.runAsync(() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Resume invalidated the cached verdict: tamper re-evaluated → banner,
    // and the reconcile ran again against the fresh readings.
    expect(byId('clock_skew_banner'), findsOneWidget);
    expect(gateway.canExactCalls, greaterThan(reconcileCallsBefore));
    expect(tester.takeException(), isNull);
    await tester.runAsync(db.close);
  });
}
