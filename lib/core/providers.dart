import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jetlag_manager/core/plan_controller.dart';
import 'package:jetlag_manager/core/time/clock_skew_guard.dart';
import 'package:jetlag_manager/data/db/airport_database.dart';
// The drift row class for `clock_anchors` shares the name ClockAnchor with
// the Task 6 guard value type; this file only needs the database type.
import 'package:jetlag_manager/data/db/app_database.dart' hide ClockAnchor;
import 'package:jetlag_manager/data/repositories/airport_repository.dart';
import 'package:jetlag_manager/data/repositories/plan_repository.dart';
import 'package:jetlag_manager/data/repositories/profile_repository.dart';
import 'package:jetlag_manager/data/repositories/repository_support.dart';
import 'package:jetlag_manager/data/repositories/trip_repository.dart';
import 'package:jetlag_manager/data/sync/flight_lookup_service.dart';

/// Writable user database. Overridden in `main()` bootstrap with the on-disk
/// database and in tests with `AppDatabase.memory()`. Reading it without an
/// override fails loudly instead of silently falling back to a throwaway DB.
final appDatabaseProvider = Provider<AppDatabase>(
  (ref) => throw StateError(
    'appDatabaseProvider must be overridden in ProviderScope (see main bootstrap)',
  ),
);

/// Read-only airport reference database. Same override contract as
/// [appDatabaseProvider].
final airportDatabaseProvider = Provider<AirportDatabase>(
  (ref) => throw StateError(
    'airportDatabaseProvider must be overridden in ProviderScope (see main bootstrap)',
  ),
);

/// Local profile persistence (FR-01). Wired to [appDatabaseProvider].
final profileRepositoryProvider = Provider<ProfileRepository>(
  (ref) => ProfileRepository(ref.watch(appDatabaseProvider)),
);

/// Trip + flight-leg persistence (FR-03). Wired to [appDatabaseProvider].
final tripRepositoryProvider = Provider<TripRepository>(
  (ref) => TripRepository(ref.watch(appDatabaseProvider)),
);

/// Generated-plan persistence (FR-02 snapshots). Wired to
/// [appDatabaseProvider] and the injectable clock, so adherence stamps and
/// the future-block adherence guard share the app clock seam.
final planRepositoryProvider = Provider<PlanRepository>(
  (ref) => PlanRepository(ref.watch(appDatabaseProvider), nowUtcMs: ref.watch(nowUtcMsProvider)),
);

/// Plan generation (FR-02): loads trip/profile/legs, solves via the engine
/// isolate facade and persists per-segment current plans. Wired to the
/// repositories above and the injectable [nowUtcMsProvider] clock.
final planControllerProvider = Provider<PlanController>(
  (ref) => PlanController(
    tripRepository: ref.watch(tripRepositoryProvider),
    profileRepository: ref.watch(profileRepositoryProvider),
    planRepository: ref.watch(planRepositoryProvider),
    airportRepository: ref.watch(airportRepositoryProvider),
    nowUtcMs: ref.watch(nowUtcMsProvider),
  ),
);

/// Airport lookups over the bundled reference DB. Wired to
/// [airportDatabaseProvider].
final airportRepositoryProvider = Provider<AirportRepository>(
  (ref) => AirportRepository(ref.watch(airportDatabaseProvider)),
);

/// Online flight lookup (FR-06). Defaults to the offline
/// [FakeFlightLookupService] (throws [FlightLookupUnavailable]) until the
/// Task 13 Dio implementation is wired in `main()`; tests override it.
final flightLookupServiceProvider = Provider<FlightLookupService>(
  (ref) => const FakeFlightLookupService(),
);

/// FR-06 lookup budget (default 4 s), injectable so widget tests can
/// exercise the timeout path without waiting real seconds.
final flightLookupTimeoutProvider = Provider<Duration>((ref) => defaultFlightLookupTimeout);

/// Injectable UTC clock (epoch ms). Production reads the wall clock; consent
/// timestamps and other UI stamps go through this so tests can pin time.
final nowUtcMsProvider = Provider<NowUtcMsProvider>((ref) => systemNowUtcMs);

/// Clock-skew guard state (NFR-05).
///
/// Task 12 gap (loud): the native monotonic source (`SystemClock.elapsedRealtime`
/// on Android, `ProcessInfo.systemUptime` on iOS) is not wired yet, so this
/// provider is stubbed to a [ClockTrusted] result with a placeholder anchor.
/// The pure evaluation logic already lives in
/// `evaluateClockAnchor` (Task 6); Task 12 replaces this stub with the real
/// channel-backed check and must not let the app claim tamper detection
/// before then.
final clockGuardProvider = Provider<ClockGuardResult>(
  (ref) => const ClockTrusted(
    anchor: ClockAnchor(
      lastTrustedUtcMs: 0,
      monotonicUptimeMs: 0,
      bootSessionId: 'unregistered-task-12',
    ),
  ),
);
