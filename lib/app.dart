import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jetlag_manager/core/router.dart';
import 'package:material_ui/material_ui.dart';

/// Application root: Material 3 theme (blue seed, as in the Task 1 shell)
/// over the go_router configuration from `core/router.dart`. Database and
/// repository providers are supplied by `main()` bootstrap (or overridden
/// in tests) via the `ProviderScope` there.
class JetlagManagerApp extends ConsumerWidget {
  const new({super.key});

  static const _seedColor = Color(0xFF1565C0);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp.router(
      title: 'Jetlag Manager',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: _seedColor),
        useMaterial3: true,
      ),
      routerConfig: ref.watch(routerProvider),
    );
  }
}
