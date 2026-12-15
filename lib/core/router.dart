import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/features/onboarding/onboarding_screen.dart';
import 'package:jetlag_manager/features/survey/survey_screen.dart';
import 'package:jetlag_manager/features/timeline/timeline_screen.dart';
import 'package:jetlag_manager/features/trip_builder/trip_builder_screen.dart';
import 'package:material_ui/material_ui.dart';

/// Whether any user profile exists yet. Checked on every navigation so the
/// root redirect and the trips guard always reflect the persisted profile
/// (onboarding writes it, then navigates to `/trips`).
typedef HasProfile = Future<bool> Function();

/// Builds the app router (Task 8 routes):
///
/// - `/` redirects to `/onboarding` when no profile exists, else `/trips`;
/// - `/onboarding` is always reachable (creating or editing the profile);
/// - every other route requires a profile and redirects to `/onboarding`
///   until one is saved, because trips/plans/surveys hang off the profile;
/// - `/trips` is the Task 9 trips list; `/trips/new` creates and
///   `/trips/:id` edits a trip (Task 9 trip builder);
/// - `/trips/:id/plan` is the Task 10 plan screen (Now view + full timeline
///   + generation sheet);
/// - `/survey/:planId` is the Task 13 post-trip survey (FR-18), reachable
///   from the timeline once 48 h past final arrival (or manually for a
///   COMPLETED trip).
GoRouter createAppRouter({required HasProfile hasProfile, String initialLocation = '/'}) {
  return GoRouter(
    initialLocation: initialLocation,
    redirect: (context, state) async {
      if (state.matchedLocation == '/') {
        return await hasProfile() ? '/trips' : '/onboarding';
      }
      if (state.matchedLocation != '/onboarding' && !await hasProfile()) {
        return '/onboarding';
      }
      return null;
    },
    errorBuilder: (context, state) => const Scaffold(body: Center(child: Text('Page not found'))),
    routes: [
      GoRoute(path: '/onboarding', builder: (context, state) => const OnboardingScreen()),
      GoRoute(path: '/trips', builder: (context, state) => const TripsListScreen()),
      GoRoute(path: '/trips/new', builder: (context, state) => const TripBuilderScreen()),
      GoRoute(
        path: '/trips/:id',
        builder: (context, state) => TripBuilderScreen(tripId: state.pathParameters['id']),
      ),
      GoRoute(
        path: '/trips/:id/plan',
        builder: (context, state) => TimelineScreen(
          tripId: state.pathParameters['id']!,
          // Notification tap deep-link (design §2): ?block=<blockId>
          // opens that block's detail sheet on arrival when present.
          deepLinkBlockId: state.uri.queryParameters['block'],
        ),
      ),
      GoRoute(
        path: '/survey/:planId',
        builder: (context, state) => SurveyScreen(planId: state.pathParameters['planId']!),
      ),
    ],
  );
}

/// App-wide router. The redirect consults [profileRepositoryProvider] on
/// each navigation, so saving a profile in onboarding immediately unlocks
/// `/trips` without restarting the app.
final routerProvider = Provider<GoRouter>((ref) {
  final router = createAppRouter(
    hasProfile: () async => await ref.read(profileRepositoryProvider).getSingle() != null,
  );
  ref.onDispose(router.dispose);
  return router;
});
