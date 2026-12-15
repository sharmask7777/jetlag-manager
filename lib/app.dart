import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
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
class JetlagManagerApp extends ConsumerStatefulWidget {
  const new({super.key});

  static const _seedColor = Color(0xFF1565C0);

  @override
  ConsumerState<JetlagManagerApp> createState() => _JetlagManagerAppState();
}

class _JetlagManagerAppState extends ConsumerState<JetlagManagerApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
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
