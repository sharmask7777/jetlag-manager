import 'dart:convert';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/app.dart';
import 'package:jetlag_manager/core/notifications/notification_gateway.dart';
import 'package:jetlag_manager/core/notifications/notification_tap_router.dart';
import 'package:jetlag_manager/core/notifications/rolling_scheduler.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/core/router.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/plan_repository.dart';
import 'package:jetlag_manager/data/repositories/profile_repository.dart';
import 'package:jetlag_manager/data/repositories/trip_repository.dart';
import 'package:jetlag_manager/features/timeline/block_detail_sheet.dart';
import 'package:material_ui/material_ui.dart';

Finder byId(String id) =>
    find.byWidgetPredicate((widget) => widget is Semantics && widget.properties.identifier == id);

Future<void> settle(WidgetTester tester) {
  return tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 30),
  );
}

/// Pumps until [finder] matches (bounded): DB/guidance loads run over real
/// async IO, which fake-time settling alone may not flush.
Future<void> pumpUntilFound(WidgetTester tester, Finder finder) async {
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 400));
  });
  for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await settle(tester);
}

/// Fake OS gateway: captures scheduled payloads; the launch-payload seam
/// returns [launchPayload] and counts calls (cold-start-once proof).
final class _FakeGateway implements NotificationGateway, NotificationLaunchPayloadGateway {
  String? launchPayload;
  int launchCalls = 0;
  final scheduled =
      <({int id, String title, String body, int triggerUtcMs, bool exact, String? payload})>[];

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> canScheduleExactNotifications() async => true;

  @override
  Future<void> zonedSchedule({
    required int id,
    required String title,
    required String body,
    required int triggerUtcMs,
    required bool exact,
    String? payload,
  }) async {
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
  Future<void> cancel(int id) async => scheduled.removeWhere((entry) => entry.id == id);

  @override
  Future<List<({int id, String? payload})>> pendingNotificationRequests() async {
    return [for (final entry in scheduled) (id: entry.id, payload: entry.payload)];
  }

  @override
  Future<void> requestNotificationsPermission() async {}

  @override
  Future<NotificationPermissionStatus> notificationPermissionStatus() async =>
      NotificationPermissionStatus.authorized;

  @override
  Future<String?> getNotificationAppLaunchPayload() async {
    launchCalls++;
    return launchPayload;
  }
}

const int _hourMs = Duration.millisecondsPerHour;
final int _t0 = DateTime.utc(2026, 12).millisecondsSinceEpoch;
final int _depMs = DateTime.utc(2026, 12, 20, 16, 45).millisecondsSinceEpoch;

BlockUpsert blk(String id, int startMs, int endMs, String type) {
  return BlockUpsert(
    id: id,
    startUtcMs: startMs,
    endUtcMs: endMs,
    actionType: type,
    contextEnv: 'GROUND_DAY',
    guidanceCode: 'seek_light',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late PlanRepository plans;

  setUp(() async {
    notificationTapHandlerRegistry.handler = null;
    db = AppDatabase.memory();
    addTearDown(db.close);
    plans = PlanRepository(db);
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

  tearDown(() => notificationTapHandlerRegistry.handler = null);

  Future<CircadianPlan> seedPlan(String planId, List<BlockUpsert> blocks) {
    final end = blocks.map((b) => b.endUtcMs).reduce((a, b) => a > b ? a : b);
    return plans.savePlan(
      PlanUpsert(
        id: planId,
        tripId: 'trip-1',
        segmentType: 'OUTBOUND',
        strategy: 'SHIFT_ADVANCE',
        engineVersion: 'test-engine',
        profileSnapshotJson: '{}',
        horizonStartUtcMs: blocks.first.startUtcMs,
        horizonEndUtcMs: end,
      ),
      blocks: blocks,
    );
  }

  group('payload encode/decode', () {
    test('round-trip: planId + blockId', () {
      const payload = NotificationPayload(planId: 'plan-1', blockId: 'block-1');
      final encoded = payload.encode();

      expect(jsonDecode(encoded), {'planId': 'plan-1', 'blockId': 'block-1'});
      final decoded = NotificationPayload.decode(encoded);
      expect(decoded.planId, 'plan-1');
      expect(decoded.blockId, 'block-1');
    });

    test('round-trip: sentinel migrates to JSON with blockId null', () {
      const payload = NotificationPayload(planId: 'plan-1');
      final encoded = payload.encode();

      expect(jsonDecode(encoded), {'planId': 'plan-1', 'blockId': null});
      final decoded = NotificationPayload.decode(encoded);
      expect(decoded.planId, 'plan-1');
      expect(decoded.blockId, isNull);
    });

    test('legacy payloads decode without throwing', () {
      // Plain v1.0.0 sentinel.
      expect(NotificationPayload.decode('sentinel').planId, isNull);
      expect(NotificationPayload.decode('sentinel').blockId, isNull);
      // Bare v1.0.0 blockId payload.
      expect(NotificationPayload.decode('block-9').blockId, 'block-9');
      expect(NotificationPayload.decode('block-9').planId, isNull);
      // Null / empty / garbage.
      expect(NotificationPayload.decode(null).blockId, isNull);
      expect(NotificationPayload.decode('').blockId, isNull);
      expect(NotificationPayload.decode('{not json').planId, isNull);
      expect(NotificationPayload.decode('{not json').blockId, isNull);
      expect(NotificationPayload.decode('{"planId":42,"blockId":true}').planId, isNull);
      expect(NotificationPayload.decode('{"planId":42,"blockId":true}').blockId, isNull);
      expect(NotificationPayload.decode('  block-9  ').blockId, 'block-9');
    });

    test('decode tolerates snake_case keys and a blockId of sentinel', () {
      final snake = NotificationPayload.decode('{"plan_id":"p1","block_id":"b1"}');
      expect(snake.planId, 'p1');
      expect(snake.blockId, 'b1');
      final sentinelBlock = NotificationPayload.decode('{"planId":"p1","blockId":"sentinel"}');
      expect(sentinelBlock.planId, 'p1');
      expect(sentinelBlock.blockId, isNull);
    });
  });

  group('NotificationTapRouter.routeForPayload (sync pure)', () {
    String? tripForPlan(String planId) => {'plan-1': 'trip-1'}[planId];
    String? tripForBlock(String blockId) => {'block-1': 'trip-1', 'legacy-1': 'trip-9'}[blockId];
    String? route(String? payload) => NotificationTapRouter.routeForPayload(
      payload,
      tripIdForBlock: tripForBlock,
      tripIdForPlan: tripForPlan,
    );

    test('JSON plan+block deep-links to the block', () {
      expect(
        route(const NotificationPayload(planId: 'plan-1', blockId: 'block-1').encode()),
        '/trips/trip-1/plan?block=block-1',
      );
    });

    test('sentinel JSON (block null) links to plan without block param', () {
      expect(route(const NotificationPayload(planId: 'plan-1').encode()), '/trips/trip-1/plan');
    });

    test('legacy bare blockId still deep-links when resolvable', () {
      expect(route('legacy-1'), '/trips/trip-9/plan?block=legacy-1');
    });

    test('legacy sentinel, garbage, malformed JSON and null fall back to /trips', () {
      expect(route('sentinel'), '/trips');
      expect(route('garbage!!'), '/trips');
      expect(route('{not json'), '/trips');
      expect(route(null), '/trips');
      expect(route(''), '/trips');
    });

    test('deleted plan falls through to block lookup; deleted both -> /trips', () {
      expect(
        route(const NotificationPayload(planId: 'gone', blockId: 'block-1').encode()),
        '/trips/trip-1/plan?block=block-1',
      );
      expect(
        route(const NotificationPayload(planId: 'gone', blockId: 'gone-block').encode()),
        '/trips',
      );
    });
  });

  group('async resolver + PlanRepository lookups', () {
    test('routeForPayloadAsync resolves plan, block and deleted ids', () async {
      Future<String?> byPlan(String id) async => {'plan-1': 'trip-1'}[id];
      Future<String?> byBlock(String id) async => {'block-1': 'trip-1'}[id];
      String? syncRoute(String? p) => null;
      expect(
        await NotificationTapRouter.routeForPayloadAsync(
          const NotificationPayload(planId: 'plan-1', blockId: 'block-1').encode(),
          tripIdForBlock: byBlock,
          tripIdForPlan: byPlan,
        ),
        '/trips/trip-1/plan?block=block-1',
      );
      expect(
        await NotificationTapRouter.routeForPayloadAsync(
          'block-1',
          tripIdForBlock: byBlock,
          tripIdForPlan: byPlan,
        ),
        '/trips/trip-1/plan?block=block-1',
      );
      expect(syncRoute('x'), isNull);
      expect(
        await NotificationTapRouter.routeForPayloadAsync(
          'gone',
          tripIdForBlock: byBlock,
          tripIdForPlan: byPlan,
        ),
        '/trips',
      );
    });

    test('resolveWithRepository: plan/block/sentinel/legacy/deleted', () async {
      await seedPlan('plan-1', [blk('b1', _depMs, _depMs + _hourMs, 'SEEK_LIGHT')]);

      expect(await plans.getTripIdForPlan('plan-1'), 'trip-1');
      expect(await plans.getTripIdForPlan('missing'), isNull);
      expect(await plans.getTripIdForBlock('b1'), 'trip-1');
      expect(await plans.getTripIdForBlock('missing'), isNull);

      expect(
        await NotificationTapRouter.resolveWithRepository(
          const NotificationPayload(planId: 'plan-1', blockId: 'b1').encode(),
          plans,
        ),
        '/trips/trip-1/plan?block=b1',
      );
      // Legacy v1.0.0 bare-blockId payload for a still-live block.
      expect(
        await NotificationTapRouter.resolveWithRepository('b1', plans),
        '/trips/trip-1/plan?block=b1',
      );
      // Migrated sentinel: plan route, no block param.
      expect(
        await NotificationTapRouter.resolveWithRepository(
          const NotificationPayload(planId: 'plan-1').encode(),
          plans,
        ),
        '/trips/trip-1/plan',
      );
      expect(await NotificationTapRouter.resolveWithRepository('sentinel', plans), '/trips');
      expect(await NotificationTapRouter.resolveWithRepository(null, plans), '/trips');
      expect(
        await NotificationTapRouter.resolveWithRepository(
          const NotificationPayload(planId: 'gone', blockId: 'gone').encode(),
          plans,
        ),
        '/trips',
      );

      // Soft-deleted trip: both lookups resolve to nothing -> /trips.
      await TripRepository(db).softDelete('trip-1');
      expect(await plans.getTripIdForPlan('plan-1'), isNull);
      expect(await plans.getTripIdForBlock('b1'), isNull);
      expect(
        await NotificationTapRouter.resolveWithRepository(
          const NotificationPayload(planId: 'plan-1', blockId: 'b1').encode(),
          plans,
        ),
        '/trips',
      );
    });
  });

  group('scheduler payloads', () {
    test('START carries JSON {planId, blockId}; sentinel carries {planId, null}', () async {
      final gateway = _FakeGateway();
      final scheduler = RollingScheduler(
        db: db,
        planRepository: plans,
        gateway: gateway,
        nowUtcMs: () => _t0,
      );
      final blocks = [
        for (var i = 0; i < 80; i++)
          blk('b$i', _t0 + (i + 1) * _hourMs, _t0 + (i + 1) * _hourMs + 30 * 60000, 'SEEK_LIGHT'),
      ];
      await seedPlan('plan-1', blocks);

      final result = await scheduler.reconcileQueue();

      // Slot accounting unchanged: 55 candidates + sentinel.
      expect(result.pendingCount, 56);
      expect(gateway.scheduled, hasLength(56));
      final starts = gateway.scheduled.where((e) => e.payload != null).toList();
      expect(starts, hasLength(56));
      final first = NotificationPayload.decode(starts.first.payload);
      expect(first.planId, 'plan-1');
      expect(first.blockId, 'b0');
      final sentinelCall = gateway.scheduled.singleWhere((entry) => entry.body == sentinelBody);
      final sentinel = NotificationPayload.decode(sentinelCall.payload);
      expect(sentinel.planId, 'plan-1');
      expect(sentinel.blockId, isNull);
      expect(sentinelCall.payload, isNot('sentinel'));
    });

    test('WAKE carries JSON {planId, first blockId} and deep-links to the run', () async {
      final gateway = _FakeGateway();
      final scheduler = RollingScheduler(
        db: db,
        planRepository: plans,
        gateway: gateway,
        nowUtcMs: () => _t0,
      );
      await seedPlan('plan-1', [
        blk('sleep-a', _t0 + _hourMs, _t0 + 2 * _hourMs, 'SLEEP'),
        blk('sleep-b', _t0 + 2 * _hourMs, _t0 + 3 * _hourMs, 'SLEEP'),
      ]);

      await scheduler.reconcileQueue();

      final wakeCall = gateway.scheduled.singleWhere((entry) => entry.title == 'Time to wake');
      expect(
        wakeCall.body,
        'Your planned sleep block has ended. Get up and start the next block of your plan.',
      );
      expect(wakeCall.triggerUtcMs, _t0 + 3 * _hourMs);
      final payload = NotificationPayload.decode(wakeCall.payload);
      expect(payload.planId, 'plan-1');
      expect(payload.blockId, 'sleep-a');
      expect(
        await NotificationTapRouter.resolveWithRepository(wakeCall.payload, plans),
        '/trips/trip-1/plan?block=sleep-a',
      );
    });
  });

  group('gateway callback wiring (fake plugin capture)', () {
    test('registry dispatches to handler; no handler is a no-op', () {
      expect(notificationTapHandlerRegistry.handler, isNull);
      notificationTapHandlerRegistry.dispatch('x'); // No throw, no handler.

      final seen = <String?>[];
      void handler(String? payload) => seen.add(payload);
      notificationTapHandlerRegistry.handler = handler;
      expect(notificationTapHandlerRegistry.handler, handler);
      notificationTapHandlerRegistry.dispatch('pay-1');
      expect(seen, ['pay-1']);

      // Clearing a different handler leaves the current one in place.
      notificationTapHandlerRegistry.clearHandler((_) {});
      notificationTapHandlerRegistry.dispatch('pay-2');
      expect(seen, ['pay-1', 'pay-2']);

      notificationTapHandlerRegistry.clearHandler(handler);
      expect(notificationTapHandlerRegistry.handler, isNull);
      notificationTapHandlerRegistry.dispatch('pay-3');
      expect(seen, ['pay-1', 'pay-2']);
    });

    test('PluginNotificationGateway forwards responses and installs handler', () {
      final seen = <String?>[];
      PluginNotificationGateway()
        ..tapHandler = seen.add
        ..handleNotificationResponse(
          const NotificationResponse(
            notificationResponseType: NotificationResponseType.selectedNotification,
            payload: '{"planId":"plan-1","blockId":"b1"}',
          ),
        );

      expect(seen, ['{"planId":"plan-1","blockId":"b1"}']);
    });
  });

  group('NotificationTapDispatcher (foreground + cold start)', () {
    test(
      'foreground tap routes live; immediate duplicate suppressed, later re-tap routes',
      () async {
        var nowMs = 1000000;
        final routes = <String>[];
        final dispatcher = NotificationTapDispatcher(
          resolveRoute: (payload) => NotificationTapRouter.routeForPayloadAsync(
            payload,
            tripIdForBlock: (_) async => 'trip-1',
            tripIdForPlan: (_) async => 'trip-1',
          ),
          onRoute: routes.add,
          nowUtcMs: () => nowMs,
        );
        const payload = NotificationPayload(planId: 'plan-1', blockId: 'b1');

        await dispatcher.handlePayload(payload.encode());
        expect(routes, ['/trips/trip-1/plan?block=b1']);

        // Same payload re-delivered immediately (plugin double-fire): once.
        await dispatcher.handlePayload(payload.encode());
        expect(routes, hasLength(1));

        // Null/empty payloads never route.
        await dispatcher.handlePayload(null);
        await dispatcher.handlePayload('');
        expect(routes, hasLength(1));

        // A later genuine re-tap of the same notification routes again.
        nowMs += const Duration(seconds: 3).inMilliseconds;
        await dispatcher.handlePayload(payload.encode());
        expect(routes, ['/trips/trip-1/plan?block=b1', '/trips/trip-1/plan?block=b1']);
      },
    );

    test(
      'cold start: launch payload routes once; second launch call and callback dup suppressed',
      () async {
        final routes = <String>[];
        final dispatcher = NotificationTapDispatcher(
          resolveRoute: (payload) async => payload == null ? '/trips' : '/trips/trip-1/plan',
          onRoute: routes.add,
          nowUtcMs: () => 5000,
        );
        const payload = NotificationPayload(planId: 'plan-1');

        await dispatcher.handleLaunchPayload(payload.encode());
        expect(routes, ['/trips/trip-1/plan']);
        expect(dispatcher.launchConsumed, isTrue);

        await dispatcher.handleLaunchPayload(payload.encode());
        await dispatcher.handlePayload(payload.encode());
        expect(routes, hasLength(1));
      },
    );

    test('cold start with no launch payload consumes the launch check silently', () async {
      final routes = <String>[];
      final dispatcher = NotificationTapDispatcher(
        resolveRoute: (_) async => '/trips',
        onRoute: routes.add,
        nowUtcMs: () => 5000,
      );

      await dispatcher.handleLaunchPayload(null);
      expect(routes, isEmpty);
      expect(dispatcher.launchConsumed, isTrue);
      // A second check never routes, even with a payload.
      await dispatcher.handleLaunchPayload('x');
      expect(routes, isEmpty);
    });

    test('garbage payload resolves to the safe /trips fallback', () async {
      await seedPlan('plan-1', [blk('b1', _depMs, _depMs + _hourMs, 'SEEK_LIGHT')]);
      final routes = <String>[];
      final dispatcher = NotificationTapDispatcher(
        resolveRoute: (payload) => NotificationTapRouter.resolveWithRepository(payload, plans),
        onRoute: routes.add,
      );

      await dispatcher.handlePayload('{not json');
      expect(routes, ['/trips']);
    });
  });

  group('timeline deep-link widget', () {
    Future<void> pumpApp(
      WidgetTester tester, {
      required String initialLocation,
      _FakeGateway? gateway,
    }) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            nowUtcMsProvider.overrideWithValue(() => _t0),
            if (gateway != null) notificationGatewayProvider.overrideWithValue(gateway),
            routerProvider.overrideWithValue(
              createAppRouter(
                hasProfile: () async => await ProfileRepository(db).getSingle() != null,
                initialLocation: initialLocation,
              ),
            ),
          ],
          child: const JetlagManagerApp(),
        ),
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
      });
    }

    Future<void> seedTwoBlocks() {
      return seedPlan('plan-1', [
        blk('b1', _depMs, _depMs + _hourMs, 'SEEK_LIGHT'),
        blk('b2', _depMs + _hourMs, _depMs + 2 * _hourMs, 'SLEEP'),
      ]);
    }

    testWidgets('route ?block=<existing> opens its detail sheet on arrival', (tester) async {
      await seedTwoBlocks();
      await pumpApp(tester, initialLocation: '/trips/trip-1/plan?block=b2');

      await pumpUntilFound(tester, byId('block_detail_sheet'));

      expect(byId('plan_visual_grid'), findsOneWidget);
      expect(byId('block_detail_sheet'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('route ?block=<missing/deleted> opens plan only, no sheet, no crash', (
      tester,
    ) async {
      await seedTwoBlocks();
      await pumpApp(tester, initialLocation: '/trips/trip-1/plan?block=gone-block');

      await pumpUntilFound(tester, byId('plan_visual_grid'));
      await settle(tester);

      expect(byId('block_detail_sheet'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('foreground tap while running routes live and opens the block sheet', (
      tester,
    ) async {
      await seedTwoBlocks();
      final gateway = _FakeGateway();
      await pumpApp(tester, initialLocation: '/trips', gateway: gateway);
      await pumpUntilFound(tester, find.text('BLR to SFO'));

      // Simulate the plugin callback delivering a tap payload.
      notificationTapHandlerRegistry.dispatch(
        const NotificationPayload(planId: 'plan-1', blockId: 'b1').encode(),
      );
      await pumpUntilFound(tester, byId('block_detail_sheet'));
      expect(byId('block_detail_sheet'), findsOneWidget);

      // Dismiss, then tap the other block's notification: routes live again.
      Navigator.of(tester.element(find.byType(BlockDetailSheet))).pop();
      await settle(tester);
      expect(byId('block_detail_sheet'), findsNothing);

      notificationTapHandlerRegistry.dispatch(
        const NotificationPayload(planId: 'plan-1', blockId: 'b2').encode(),
      );
      await pumpUntilFound(tester, byId('block_detail_sheet'));
      expect(byId('block_detail_sheet'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('cold start: launch-details payload routes once to the block sheet', (
      tester,
    ) async {
      await seedTwoBlocks();
      final gateway = _FakeGateway()
        ..launchPayload = const NotificationPayload(planId: 'plan-1', blockId: 'b1').encode();
      await pumpApp(tester, initialLocation: '/trips', gateway: gateway);

      await pumpUntilFound(tester, byId('block_detail_sheet'));

      expect(gateway.launchCalls, 1);
      expect(byId('block_detail_sheet'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
