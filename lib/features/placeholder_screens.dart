import 'package:material_ui/material_ui.dart';

/// Placeholder screens for routes whose real implementations land in later
/// tasks (Task 9 trip builder, Task 10 timeline/plans, Task 13 survey).
///
/// These are deliberately inert stubs: they render no fake functionality and
/// say which task owns the real screen, so a green build never implies a
/// feature exists. Task 14 Maestro flows must not target anything here
/// except the documented `trips_create` identifier, which Task 9 wires up.
class TripsListScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Trips')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Trip builder coming soon — Task 9'),
            const SizedBox(height: 16),
            Semantics(
              identifier: 'trips_create',
              child: const FilledButton(
                // Disabled on purpose: the trip builder is Task 9. Enabling
                // this before then would fake functionality that is absent.
                onPressed: null,
                child: Text('Create trip'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Stub for `/trips/:id`; the real trip detail/builder UI is Task 9.
class TripDetailScreen extends StatelessWidget {
  const new({required this.tripId, super.key});

  final String tripId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Trip')),
      body: Center(child: Text('Trip $tripId details coming in Task 9')),
    );
  }
}

/// Stub for `/trips/:id/plan`; plan generation + timeline is Task 10.
class TripPlanScreen extends StatelessWidget {
  const new({required this.tripId, super.key});

  final String tripId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Plan')),
      body: Center(child: Text('Plan for trip $tripId coming in Task 10')),
    );
  }
}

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
