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
/// foreground re-runs the rolling notification scheduler so fired slots
/// are topped up and the exact-alarm banner flag stays current. Failures
/// are swallowed — resume must never crash the UI; the 12 h workmanager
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
    try {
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
