import 'package:material_ui/material_ui.dart';

/// Placeholder screens for routes whose real implementations land in later
/// tasks (Task 13 survey).
///
/// These are deliberately inert stubs: they render no fake functionality and
/// say which task owns the real screen, so a green build never implies a
/// feature exists. The trips list and trip builder moved to
/// `features/trip_builder/` in Task 9 (the `trips_create` identifier now
/// wires to the real create flow there), and the plan screen moved to
/// `features/timeline/` in Task 10.

/// Stub for `/survey/:planId`; the post-trip survey screen is Task 13.
class SurveyScreen extends StatelessWidget {
  const new({required this.planId, super.key});

  final String planId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Survey')),
      body: Center(child: Text('Survey for plan $planId coming in Task 13')),
    );
  }
}
