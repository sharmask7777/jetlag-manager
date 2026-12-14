import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/app.dart';
import 'package:jetlag_manager/core/notifications/notification_gateway.dart';
import 'package:jetlag_manager/core/notifications/rolling_scheduler.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/core/time/clock_skew_guard.dart';
import 'package:jetlag_manager/data/db/app_database.dart' hide ClockAnchor;
import 'package:jetlag_manager/data/repositories/plan_repository.dart';
import 'package:jetlag_manager/data/repositories/profile_repository.dart';
import 'package:jetlag_manager/data/repositories/trip_repository.dart';
import 'package:jetlag_manager/features/timeline/clock_skew_banner.dart';
import 'package:material_ui/material_ui.dart';

Finder byId(String id) =>
    find.byWidgetPredicate((widget) => widget is Semantics && widget.properties.identifier == id);

final class _FakeGateway implements NotificationGateway {
  Object? scheduleError;
  bool canExact = true;
  int scheduledCount = 0;

  @override
  Future<void> initialize() async {}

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
  Future<void> requestNotificationsPermission() async {}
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
}
