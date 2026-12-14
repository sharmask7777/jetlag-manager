import 'package:material_ui/material_ui.dart';

void main() {
  runApp(const JetlagManagerApp());
}

/// Application root. Router, providers and platform services are wired in later tasks.
class JetlagManagerApp extends StatelessWidget {
  const new({super.key});

  static const _seedColor = Color(0xFF1565C0);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Jetlag Manager',
      theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: _seedColor)),
      home: const Scaffold(body: Center(child: Text('Jetlag Manager'))),
    );
  }
}
