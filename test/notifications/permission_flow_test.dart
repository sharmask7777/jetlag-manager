import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/app.dart';
import 'package:jetlag_manager/core/notifications/notification_gateway.dart';
import 'package:jetlag_manager/core/notifications/notification_permission_service.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/data/db/app_database.dart' hide ClockAnchor;
import 'package:jetlag_manager/data/repositories/profile_repository.dart';
import 'package:jetlag_manager/data/repositories/trip_repository.dart';
import 'package:jetlag_manager/features/timeline/generate_plan_sheet.dart';
import 'package:jetlag_manager/features/timeline/notification_permission_banner.dart';
import 'package:jetlag_manager/features/timeline/timeline_screen.dart';
import 'package:jetlag_platform_plugin/jetlag_platform_plugin.dart';
import 'package:material_ui/material_ui.dart';

Finder byId(String id) =>
    find.byWidgetPredicate((widget) => widget is Semantics && widget.properties.identifier == id);

Future<void> tapId(WidgetTester tester, String id) async {
  final finder = byId(id);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Hand-rolled OS-permission fake: [status] is what the platform query
/// returns until the OS request runs, after which [statusAfterRequest]
/// (when set) becomes the reported status, modelling grant/deny.
final class _FakeGateway implements NotificationGateway {
  new(this.status);

  NotificationPermissionStatus status;
  NotificationPermissionStatus? statusAfterRequest;
  bool throwOnStatus = false;
  bool throwOnRequest = false;
  bool throwOnStatusAfterRequest = false;
  int requestCount = 0;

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
  }) async {}

  @override
  Future<void> cancel(int id) async {}

  @override
  Future<List<({int id, String? payload})>> pendingNotificationRequests() async => const [];

  @override
  Future<void> requestNotificationsPermission() async {
    requestCount++;
    if (throwOnRequest) {
      throw StateError('plugin unavailable');
    }
    final after = statusAfterRequest;
    if (after != null) {
      status = after;
    }
    if (throwOnStatusAfterRequest) {
      throwOnStatus = true;
    }
  }

  @override
  Future<NotificationPermissionStatus> notificationPermissionStatus() async {
    if (throwOnStatus) {
      throw StateError('plugin unavailable');
    }
    return status;
  }
}

/// In-memory asked-flag store standing in for the shared_preferences store.
final class _FakeAskedStore implements NotificationPermissionAskedStore {
  bool value = false;
  int markCount = 0;

  @override
  Future<bool> asked() async => value;

  @override
  Future<void> markAsked() async {
    markCount++;
    value = true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<BuildContext> pumpContext(WidgetTester tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) {
            context = ctx;
            return const Scaffold(body: Text('home'));
          },
        ),
      ),
    );
    return context;
  }

  NotificationPermissionService makeService(
    _FakeGateway gateway,
    _FakeAskedStore store,
    List<bool> deniedValues,
  ) {
    return NotificationPermissionService(
      gateway: gateway,
      askedStore: store,
      onDeniedChanged: deniedValues.add,
    );
  }

  test('effectiveStatus resolves the Android ambiguity via the asked flag', () {
    NotificationPermissionStatus resolve(NotificationPermissionStatus raw, bool asked) =>
        NotificationPermissionService.effectiveStatus(raw: raw, asked: asked);

    expect(
      resolve(NotificationPermissionStatus.authorized, false),
      NotificationPermissionStatus.authorized,
    );
    expect(
      resolve(NotificationPermissionStatus.authorized, true),
      NotificationPermissionStatus.authorized,
    );
    expect(
      resolve(NotificationPermissionStatus.denied, false),
      NotificationPermissionStatus.denied,
    );
    expect(resolve(NotificationPermissionStatus.denied, true), NotificationPermissionStatus.denied);
    // Not authorized + asked => denied; not authorized + not asked => notDetermined.
    expect(
      resolve(NotificationPermissionStatus.notDetermined, true),
      NotificationPermissionStatus.denied,
    );
    expect(
      resolve(NotificationPermissionStatus.notDetermined, false),
      NotificationPermissionStatus.notDetermined,
    );
  });

  test('real SharedPreferences asked-store fails safe without a plugin', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final store = container.read(notificationPermissionAskedStoreProvider);

    expect(await store.asked(), isFalse);
    // Must not throw where the plugin has no test-VM implementation.
    await store.markAsked();
  });

  testWidgets('(a) notDetermined + not asked: explainer, Allow requests OS permission', (
    tester,
  ) async {
    final gateway = _FakeGateway(NotificationPermissionStatus.notDetermined)
      ..statusAfterRequest = NotificationPermissionStatus.authorized;
    final store = _FakeAskedStore();
    final deniedValues = <bool>[];
    final service = makeService(gateway, store, deniedValues);
    final context = await pumpContext(tester);

    final future = service.ensurePermissionForGeneration(context);
    await tester.pumpAndSettle();

    expect(byId('notification_explainer'), findsOneWidget);
    expect(find.textContaining('reminders fire at each'), findsOneWidget);

    await tapId(tester, 'notification_explainer_allow');
    expect(await future, isTrue);
    expect(gateway.requestCount, 1);
    expect(store.value, isTrue);
    expect(store.markCount, 1);
    expect(deniedValues.last, isFalse);
  });

  testWidgets('(b) Not now: no OS request, flag persisted, returns false', (tester) async {
    final gateway = _FakeGateway(NotificationPermissionStatus.notDetermined);
    final store = _FakeAskedStore();
    final deniedValues = <bool>[];
    final service = makeService(gateway, store, deniedValues);
    final context = await pumpContext(tester);

    final future = service.ensurePermissionForGeneration(context);
    await tester.pumpAndSettle();
    expect(byId('notification_explainer'), findsOneWidget);

    await tapId(tester, 'notification_explainer_not_now');
    expect(await future, isFalse);
    expect(gateway.requestCount, 0);
    expect(store.value, isTrue);
    expect(deniedValues.last, isTrue);
  });

  testWidgets('(c) denied + asked: no explainer, denied reported', (tester) async {
    final gateway = _FakeGateway(NotificationPermissionStatus.denied);
    final store = _FakeAskedStore()..value = true;
    final deniedValues = <bool>[];
    final service = makeService(gateway, store, deniedValues);
    final context = await pumpContext(tester);

    final future = service.ensurePermissionForGeneration(context);
    await tester.pumpAndSettle();

    expect(byId('notification_explainer'), findsNothing);
    expect(await future, isFalse);
    expect(gateway.requestCount, 0);
    expect(store.markCount, 0);
    expect(deniedValues, [isTrue]);
  });

  testWidgets('(d) authorized: no explainer, no request, returns true', (tester) async {
    final gateway = _FakeGateway(NotificationPermissionStatus.authorized);
    final store = _FakeAskedStore();
    final deniedValues = <bool>[];
    final service = makeService(gateway, store, deniedValues);
    final context = await pumpContext(tester);

    final future = service.ensurePermissionForGeneration(context);
    await tester.pumpAndSettle();

    expect(byId('notification_explainer'), findsNothing);
    expect(await future, isTrue);
    expect(gateway.requestCount, 0);
    expect(store.markCount, 0);
    expect(deniedValues, [isFalse]);
  });

  testWidgets(
    '(e) raw denied + no flag (service-isolation fake): banner state, explainer once, flag set',
    (tester) async {
      // SERVICE-ISOLATION fake, NOT the production mapping: production
      // gateways never return raw denied (Android/iOS collapse denied and
      // never-asked into notDetermined — see (e2)/(e3) below for the
      // production-faithful upgrader scenario). This case pins the
      // service's raw-denied arm alone: banner-denied immediately (§5a.1
      // for a platform that can report denied), explainer still shown
      // exactly once at the next generation, flag persisted on decision.
      final gateway = _FakeGateway(NotificationPermissionStatus.denied);
      final store = _FakeAskedStore();
      final deniedValues = <bool>[];
      final service = makeService(gateway, store, deniedValues);
      final context = await pumpContext(tester);

      expect(await service.refreshStatus(), NotificationPermissionStatus.denied);
      expect(deniedValues.last, isTrue);

      final future = service.ensurePermissionForGeneration(context);
      await tester.pumpAndSettle();
      expect(byId('notification_explainer'), findsOneWidget);

      await tapId(tester, 'notification_explainer_not_now');
      expect(await future, isFalse);
      expect(store.value, isTrue);
      expect(deniedValues.last, isTrue);

      // Second generation: flag is set, so no explainer ever again.
      final second = service.ensurePermissionForGeneration(context);
      await tester.pumpAndSettle();
      expect(byId('notification_explainer'), findsNothing);
      expect(await second, isFalse);
    },
  );

  testWidgets(
    '(e2) v1 upgrader (production-collapsed status): no banner until generate, banner after decline',
    (tester) async {
      // Production fidelity: PluginNotificationGateway maps a denied v1
      // upgrader to raw notDetermined (areNotificationsEnabled=false on
      // Android; checkPermissions all-false on iOS) — never raw denied.
      // With no asked-flag yet they are indistinguishable from a fresh
      // install: refresh reports notDetermined with NO banner; the banner
      // appears only after the next generation's explainer decision
      // persists the asked-flag (§5a.1 "banner at next generate").
      final gateway = _FakeGateway(NotificationPermissionStatus.notDetermined);
      final store = _FakeAskedStore();
      final deniedValues = <bool>[];
      final service = makeService(gateway, store, deniedValues);
      final context = await pumpContext(tester);

      expect(await service.refreshStatus(), NotificationPermissionStatus.notDetermined);
      expect(deniedValues, [isFalse]);

      final future = service.ensurePermissionForGeneration(context);
      await tester.pumpAndSettle();
      expect(byId('notification_explainer'), findsOneWidget);

      await tapId(tester, 'notification_explainer_not_now');
      expect(await future, isFalse);
      expect(gateway.requestCount, 0);
      expect(store.value, isTrue);
      expect(deniedValues.last, isTrue);

      // Second generation: flag set => no explainer, still banner-denied.
      final second = service.ensurePermissionForGeneration(context);
      await tester.pumpAndSettle();
      expect(byId('notification_explainer'), findsNothing);
      expect(await second, isFalse);
    },
  );

  testWidgets('(e3) v1 upgrader (production-collapsed status): banner after Allow then OS denial', (
    tester,
  ) async {
    // Same collapsed production mapping as (e2): the OS prompt is
    // denied, so the platform still reports not-authorized (raw
    // notDetermined) after the request — the persisted asked-flag is
    // what resolves the post-request re-query to denied/banner.
    final gateway = _FakeGateway(NotificationPermissionStatus.notDetermined)
      ..statusAfterRequest = NotificationPermissionStatus.notDetermined;
    final store = _FakeAskedStore();
    final deniedValues = <bool>[];
    final service = makeService(gateway, store, deniedValues);
    final context = await pumpContext(tester);

    expect(await service.refreshStatus(), NotificationPermissionStatus.notDetermined);
    expect(deniedValues, [isFalse]);

    final future = service.ensurePermissionForGeneration(context);
    await tester.pumpAndSettle();
    expect(byId('notification_explainer'), findsOneWidget);

    await tapId(tester, 'notification_explainer_allow');
    expect(await future, isFalse);
    expect(gateway.requestCount, 1);
    expect(store.value, isTrue);
    expect(deniedValues.last, isTrue);
  });

  testWidgets('(f) Android not-authorized + asked resolves to denied without explainer', (
    tester,
  ) async {
    final gateway = _FakeGateway(NotificationPermissionStatus.notDetermined);
    final store = _FakeAskedStore()..value = true;
    final deniedValues = <bool>[];
    final service = makeService(gateway, store, deniedValues);
    final context = await pumpContext(tester);

    expect(await service.refreshStatus(), NotificationPermissionStatus.denied);
    expect(deniedValues, [isTrue]);

    final future = service.ensurePermissionForGeneration(context);
    await tester.pumpAndSettle();
    expect(byId('notification_explainer'), findsNothing);
    expect(await future, isFalse);
    expect(gateway.requestCount, 0);
  });

  testWidgets('(g) unavailable gateway: fail-open, no explainer, no flag, no denied flip', (
    tester,
  ) async {
    final gateway = _FakeGateway(NotificationPermissionStatus.notDetermined)..throwOnStatus = true;
    final store = _FakeAskedStore();
    final deniedValues = <bool>[];
    final service = makeService(gateway, store, deniedValues);
    final context = await pumpContext(tester);

    final future = service.ensurePermissionForGeneration(context);
    await tester.pumpAndSettle();

    expect(byId('notification_explainer'), findsNothing);
    expect(await future, isFalse);
    expect(store.markCount, 0);
    expect(deniedValues, isEmpty);
    expect(await service.refreshStatus(), isNull);
    expect(deniedValues, isEmpty);
  });

  testWidgets('(h) dismissing the explainer counts as Not now and persists the flag', (
    tester,
  ) async {
    final gateway = _FakeGateway(NotificationPermissionStatus.notDetermined);
    final store = _FakeAskedStore();
    final service = makeService(gateway, store, <bool>[]);
    final context = await pumpContext(tester);

    final future = service.ensurePermissionForGeneration(context);
    await tester.pumpAndSettle();
    expect(byId('notification_explainer'), findsOneWidget);

    // Barrier dismiss (null sheet result), driven via the root navigator.
    Navigator.of(context).pop();
    await tester.pumpAndSettle();

    expect(await future, isFalse);
    expect(gateway.requestCount, 0);
    expect(store.value, isTrue);
  });

  testWidgets('(i) Allow but the OS still denies: returns false, denied reported', (tester) async {
    final gateway = _FakeGateway(NotificationPermissionStatus.notDetermined)
      ..statusAfterRequest = NotificationPermissionStatus.denied;
    final store = _FakeAskedStore();
    final deniedValues = <bool>[];
    final service = makeService(gateway, store, deniedValues);
    final context = await pumpContext(tester);

    final future = service.ensurePermissionForGeneration(context);
    await tester.pumpAndSettle();
    await tapId(tester, 'notification_explainer_allow');

    expect(await future, isFalse);
    expect(gateway.requestCount, 1);
    expect(deniedValues.last, isTrue);
  });

  testWidgets('(j) Allow then status re-query fails: returns false, denied reported', (
    tester,
  ) async {
    final gateway = _FakeGateway(NotificationPermissionStatus.notDetermined)
      ..throwOnStatusAfterRequest = true;
    final store = _FakeAskedStore();
    final deniedValues = <bool>[];
    final service = makeService(gateway, store, deniedValues);
    final context = await pumpContext(tester);

    final future = service.ensurePermissionForGeneration(context);
    await tester.pumpAndSettle();
    await tapId(tester, 'notification_explainer_allow');

    expect(await future, isFalse);
    expect(gateway.requestCount, 1);
    expect(store.value, isTrue);
    expect(deniedValues.last, isTrue);
  });

  testWidgets('(k) Allow but the OS request itself throws: returns false, no crash', (
    tester,
  ) async {
    final gateway = _FakeGateway(NotificationPermissionStatus.notDetermined)..throwOnRequest = true;
    final store = _FakeAskedStore();
    final deniedValues = <bool>[];
    final service = makeService(gateway, store, deniedValues);
    final context = await pumpContext(tester);

    final future = service.ensurePermissionForGeneration(context);
    await tester.pumpAndSettle();
    await tapId(tester, 'notification_explainer_allow');

    expect(await future, isFalse);
    expect(tester.takeException(), isNull);
    expect(deniedValues.last, isTrue);
  });

  testWidgets('(l) defunct context: returns false without asking or crashing', (tester) async {
    final gateway = _FakeGateway(NotificationPermissionStatus.notDetermined);
    final store = _FakeAskedStore();
    final service = makeService(gateway, store, <bool>[]);
    final context = await pumpContext(tester);

    await tester.pumpWidget(const SizedBox.shrink());
    expect(await service.ensurePermissionForGeneration(context), isFalse);
    expect(store.markCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('declining at the generate sheet never blocks generation', (tester) async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    final profile = await ProfileRepository(db).upsert(
      const ProfileUpsert(
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: 'INTERMEDIATE',
        ageYears: 30,
        sex: 'FEMALE',
      ),
    );
    final gateway = _FakeGateway(NotificationPermissionStatus.notDetermined);
    final store = _FakeAskedStore();
    var generateCount = 0;
    final container = ProviderContainer(
      overrides: [
        notificationGatewayProvider.overrideWithValue(gateway),
        notificationPermissionAskedStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () {
                    unawaited(
                      showGeneratePlanSheet(
                        context,
                        profile: profile,
                        nowUtcMs: () => 0,
                        onConsentGranted: (_) async {},
                        onGenerate: (_) async {
                          generateCount++;
                          return null;
                        },
                      ),
                    );
                  },
                  child: const Text('Open generate sheet'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open generate sheet'));
    await tester.pumpAndSettle();
    expect(byId('generate_confirm'), findsOneWidget);

    await tapId(tester, 'generate_confirm');
    // Explainer is presented BEFORE generation is invoked.
    expect(byId('notification_explainer'), findsOneWidget);
    expect(generateCount, 0);

    await tapId(tester, 'notification_explainer_not_now');
    expect(generateCount, 1);
    expect(byId('generate_confirm'), findsNothing);
    expect(store.value, isTrue);
    expect(container.read(notificationPermissionDeniedProvider), isTrue);
  });

  testWidgets('banner reflects the denied flag and its settings button fires', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              NotificationPermissionBanner(denied: true, onOpenSettings: () => taps++),
              const NotificationPermissionBanner(denied: false),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(byId('notification_permission_banner'), findsOneWidget);
    await tapId(tester, 'notification_permission_open_settings');
    expect(taps, 1);
  });

  testWidgets('banner default action opens settings via the platform channel', (tester) async {
    const channel = MethodChannel(jetlagNotificationSettingsChannel);
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async {
        calls.add(call);
        return null;
      },
    );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: NotificationPermissionBanner(denied: true))),
    );
    await tester.pumpAndSettle();
    await tapId(tester, 'notification_permission_open_settings');

    expect(channel.name, 'jetlag_manager/notification_settings');
    expect(calls, hasLength(1));
    expect(calls.single.method, jetlagNotificationSettingsMethod);
    expect(calls.single.method, 'openNotificationSettings');
  });

  testWidgets('timeline shows the permission banner when the denied provider is true', (
    tester,
  ) async {
    final db = AppDatabase.memory();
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
    final container = ProviderContainer(overrides: [appDatabaseProvider.overrideWithValue(db)]);
    container.read(notificationPermissionDeniedProvider.notifier).state = true;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: TimelineScreen(tripId: trip.id)),
      ),
    );
    // Timeline load drains over the real event loop (drift queries).
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 400));
    });
    for (var i = 0; i < 30 && byId('notification_permission_banner').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();

    expect(byId('notification_permission_banner'), findsOneWidget);
    expect(container.read(notificationPermissionDeniedProvider), isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(db.close);
    container.dispose();
  });

  testWidgets('app resume re-checks permission and refreshes the denied provider', (tester) async {
    final db = AppDatabase.memory();
    final gateway = _FakeGateway(NotificationPermissionStatus.authorized);
    final store = _FakeAskedStore()..value = true;
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        notificationGatewayProvider.overrideWithValue(gateway),
        notificationPermissionAskedStoreProvider.overrideWithValue(store),
      ],
    );

    Future<void> drainRealAsync() async {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    Future<void> resume() async {
      await tester.runAsync(() async {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const JetlagManagerApp()),
    );
    await drainRealAsync();
    expect(container.read(notificationPermissionDeniedProvider), isFalse);

    gateway.status = NotificationPermissionStatus.denied;
    await resume();
    expect(container.read(notificationPermissionDeniedProvider), isTrue);

    gateway.status = NotificationPermissionStatus.authorized;
    await resume();
    expect(container.read(notificationPermissionDeniedProvider), isFalse);
    expect(tester.takeException(), isNull);

    await tester.runAsync(db.close);
    container.dispose();
  });
}
