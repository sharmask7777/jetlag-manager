import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jetlag_manager/core/notifications/notification_gateway.dart';
import 'package:jetlag_manager/core/notifications/notification_tap_router.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/core/router.dart';
import 'package:material_ui/material_ui.dart';

/// Application root: Material 3 theme (blue seed, as in the Task 1 shell)
/// over the go_router configuration from `core/router.dart`. Database and
/// repository providers are supplied by `main()` bootstrap (or overridden
/// in tests) via the `ProviderScope` there.
///
/// App-resume reconcile (Task 12, spec §5.4.1): every return to the
/// foreground re-checks notification permission (the denied banner must
/// clear once the user grants it in system settings, design §2) and
/// re-runs the rolling notification scheduler so fired slots are topped
/// up and the exact-alarm banner flag stays current. Failures are
/// swallowed — resume must never crash the UI; the 12 h workmanager
/// top-up and the next resume converge the queue.
///
/// Notification tap deep-linking (design §2): `initState` installs the
/// tap handler into the shared registry the plugin callback forwards
/// through (the plugin was already initialized in `main` before `runApp`,
/// and its callback reaches this handler via the registry regardless of
/// gateway instance) and checks the cold-start launch payload once,
/// post-frame, when the router is mounted and providers are ready.
/// Taps resolve plan/block → trip via the repositories and `go` to the
/// plan route; the dispatcher suppresses duplicate delivery.
class JetlagManagerApp extends ConsumerStatefulWidget {
  const new({super.key});

  static const _seedColor = Color(0xFF1565C0);

  @override
  ConsumerState<JetlagManagerApp> createState() => _JetlagManagerAppState();
}

class _JetlagManagerAppState extends ConsumerState<JetlagManagerApp> with WidgetsBindingObserver {
  /// Dispatcher + registry handler installed by this widget instance
  /// (created in [initState], where Riverpod `ref` reads are safe).
  late final NotificationTapDispatcher _tapDispatcher;
  late final NotificationTapHandler _tapHandler;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tapDispatcher = NotificationTapDispatcher(
      resolveRoute: (payload) =>
          NotificationTapRouter.resolveWithRepository(payload, ref.read(planRepositoryProvider)),
      onRoute: (route) => ref.read(routerProvider).go(route),
    );
    _tapHandler = (payload) => unawaited(_tapDispatcher.handlePayload(payload));
    notificationTapHandlerRegistry.handler = _tapHandler;
    // Cold start: after the first frame (router mounted, DB providers
    // ready), route a launch-by-tap payload exactly once.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_routeLaunchNotification());
    });
  }

  @override
  void dispose() {
    notificationTapHandlerRegistry.clearHandler(_tapHandler);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Routes the notification that cold-started the app, when any.
  /// Best-effort: no plugin gateway (tests/desktop) or a failed lookup
  /// must never break startup.
  Future<void> _routeLaunchNotification() async {
    try {
      final gateway = ref.read(notificationGatewayProvider);
      if (gateway is NotificationLaunchPayloadGateway) {
        // Explicit cast: `is` cannot promote across the unrelated
        // interface-class gateway type.
        final payload = await (gateway as NotificationLaunchPayloadGateway)
            .getNotificationAppLaunchPayload();
        await _tapDispatcher.handleLaunchPayload(payload);
      }
    } on Object {
      // Startup continues on the initial route; a foreground tap or the
      // next reconcile still converges notification state.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_reconcileOnResume());
    }
  }

  Future<void> _reconcileOnResume() async {
    // NFR-05 recheck BEFORE reconciling (fix round 1, I7): the cached
    // clockGuardProvider verdict is from process start / first read. A
    // mid-flight wall-clock change must surface the banner now, and the
    // reconcile below must run against fresh readings. Invalidation makes
    // the next watch (timeline banner) recompute against current values.
    ref.invalidate(clockGuardProvider);
    // Best-effort outbox sync on resume (Task 13 fix I4): the trigger
    // swallows typed-unavailable (offline-normal) itself.
    unawaited(ref.read(syncTriggerProvider)());
    try {
      // Permission re-check BEFORE reconciling (design §2): a grant made
      // in system settings while backgrounded clears the denied banner
      // now, and the reconcile below schedules against granted alerts.
      await ref.read(notificationPermissionServiceProvider).refreshStatus();
      // Trusted semantics: reconcile still schedules against the plan's UTC
      // trigger instants (correct even under a skewed wall clock); only the
      // future/past classification uses `now`. The banner warns the user;
      // scheduling is deliberately not blocked on a tampered verdict.
      final result = await ref.read(rollingSchedulerProvider).reconcileQueue();
      ref.read(exactAlarmDeniedProvider.notifier).state = result.exactAlarmsDenied;
    } on Object {
      // Best-effort top-up: a failed resume reconcile retries on the next
      // resume / workmanager pass; it must never break foregrounding.
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Jetlag Manager',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: JetlagManagerApp._seedColor),
        useMaterial3: true,
      ),
      routerConfig: ref.watch(routerProvider),
    );
  }
}
