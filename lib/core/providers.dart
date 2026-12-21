import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jetlag_manager/core/notifications/notification_gateway.dart';
import 'package:jetlag_manager/core/notifications/notification_permission_service.dart';
import 'package:jetlag_manager/core/notifications/rolling_scheduler.dart';
import 'package:jetlag_manager/core/plan_controller.dart';
import 'package:jetlag_manager/core/time/clock_skew_guard.dart';
import 'package:jetlag_manager/core/time/clock_skew_service.dart';
import 'package:jetlag_manager/data/db/airport_database.dart';
// The drift row class for `clock_anchors` shares the name ClockAnchor with
// the Task 6 guard value type; this file only needs the database type.
import 'package:jetlag_manager/data/db/app_database.dart' hide ClockAnchor;
import 'package:jetlag_manager/data/repositories/airport_repository.dart';
import 'package:jetlag_manager/data/repositories/clock_anchor_repository.dart';
import 'package:jetlag_manager/data/repositories/plan_repository.dart';
import 'package:jetlag_manager/data/repositories/profile_repository.dart';
import 'package:jetlag_manager/data/repositories/repository_support.dart';
import 'package:jetlag_manager/data/repositories/survey_repository.dart';
import 'package:jetlag_manager/data/repositories/trip_repository.dart';
import 'package:jetlag_manager/data/sync/api_client.dart';
import 'package:jetlag_manager/data/sync/flight_lookup_service.dart';
import 'package:jetlag_manager/data/sync/reference_manifest_service.dart';
import 'package:jetlag_manager/data/sync/sync_service.dart';
import 'package:jetlag_manager/features/timeline/display_tz_store.dart';
import 'package:jetlag_manager/features/trip_builder/ticket_ocr_service.dart';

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
///
/// On successful generation the rolling notification queue is reconciled
/// (FR-17) and the exact-alarm + notification-permission banner flags
/// refreshed; reconcile failures are swallowed by [PlanController] (the
/// plan is already persisted, and resume/12 h top-ups converge the queue).
final planControllerProvider = Provider<PlanController>(
  (ref) => PlanController(
    tripRepository: ref.watch(tripRepositoryProvider),
    profileRepository: ref.watch(profileRepositoryProvider),
    planRepository: ref.watch(planRepositoryProvider),
    airportRepository: ref.watch(airportRepositoryProvider),
    nowUtcMs: ref.watch(nowUtcMsProvider),
    onPlanGenerated: () async {
      final result = await ref.read(rollingSchedulerProvider).reconcileQueue();
      ref.read(exactAlarmDeniedProvider.notifier).state = result.exactAlarmsDenied;
      // Post-generation permission refresh (design §2): the explainer ran
      // before solving, so this picks up its final status for the banner.
      // Status-only — never re-asks (disruption replans included).
      await ref.read(notificationPermissionServiceProvider).refreshStatus();
      // Best-effort sync after generation (Task 13 fix I4): the trigger
      // never throws (typed unavailable is offline-normal).
      await ref.read(syncTriggerProvider)();
    },
  ),
);

/// Airport lookups over the bundled reference DB. Wired to
/// [airportDatabaseProvider].
final airportRepositoryProvider = Provider<AirportRepository>(
  (ref) => AirportRepository(ref.watch(airportDatabaseProvider)),
);

/// Post-trip survey persistence (FR-18). Wired to [appDatabaseProvider]
/// and the injectable clock, matching the other repositories.
final surveyRepositoryProvider = Provider<SurveyRepository>(
  (ref) => SurveyRepository(ref.watch(appDatabaseProvider), nowUtcMs: ref.watch(nowUtcMsProvider)),
);

/// Bearer-token source for the optional online services (spec §4). No
/// auth backend is wired yet — the default returns null (no user signed
/// in), which makes sync typed-unavailable rather than unauthenticated.
/// A production token store (secure storage) replaces this provider;
/// there are deliberately no hardcoded secrets.
final authTokenProvider = Provider<AuthTokenProvider>(
  (ref) =>
      () => null,
);

/// Sync cursor store (in-memory; see [InMemorySyncCursorStore] docs for
/// the restart/replay limitation and the persistence follow-up).
final syncCursorStoreProvider = Provider<InMemorySyncCursorStore>(
  (ref) => InMemorySyncCursorStore(),
);

/// Offline-first delta sync (§4.2). When no backend base URL is
/// configured (`JETLAG_API_BASE_URL` unset) this is the typed-offline
/// [OfflineSyncService]; otherwise the Dio client sends against
/// [appDatabaseProvider] with [authTokenProvider] credentials.
final syncServiceProvider = Provider<SyncService>((ref) {
  if (configuredApiBaseUrl.isEmpty) {
    return const OfflineSyncService();
  }
  return DioSyncService(
    baseUrl: configuredApiBaseUrl,
    db: ref.watch(appDatabaseProvider),
    airportRepository: ref.watch(airportRepositoryProvider),
    authTokenProvider: ref.watch(authTokenProvider),
    cursorStore: ref.watch(syncCursorStoreProvider),
  );
});

/// Trip ids whose last sync push conflicted (Task 13 fix I4): set by
/// [syncTriggerProvider] from `SyncPushResult.conflictedTripIds` and
/// surfaced by the timeline's `sync_conflict_banner`.
final syncConflictedTripIdsProvider = StateProvider<List<String>>((ref) => const []);

/// Best-effort sync trigger (Task 13 fix I4): pushes the outbox via
/// [syncServiceProvider], records conflicted trips, and swallows every
/// failure — typed unavailable is the offline-normal case, and the next
/// resume/generation trigger retries. Wired at app resume (`app.dart`)
/// and after plan generation ([planControllerProvider]).
typedef SyncTrigger = Future<void> Function();

final syncTriggerProvider = Provider<SyncTrigger>(
  (ref) => () async {
    try {
      final result = await ref.read(syncServiceProvider).pushOutbox();
      if (result.conflictedTripIds.isNotEmpty) {
        ref.read(syncConflictedTripIdsProvider.notifier).state = result.conflictedTripIds;
      }
    } on Object {
      // Best-effort by design: sync retries on the next trigger.
    }
  },
);

/// Reference-data delta check (§4.3). Typed-offline when unconfigured;
/// the bundled reference DB is always usable meanwhile.
final referenceManifestServiceProvider = Provider<ReferenceManifestService>((ref) {
  if (configuredApiBaseUrl.isEmpty) {
    return const OfflineReferenceManifestService();
  }
  return DioReferenceManifestService(
    baseUrl: configuredApiBaseUrl,
    authTokenProvider: ref.watch(authTokenProvider),
  );
});

/// Online flight lookup (FR-06). Without a configured backend base URL
/// this stays the offline [FakeFlightLookupService] (throws
/// [FlightLookupUnavailable] — never a fabricated schedule; tests/dev
/// only). Configuring `--dart-define JETLAG_API_BASE_URL=...` switches
/// to [DioFlightLookupService]; tests override this provider directly.
final flightLookupServiceProvider = Provider<FlightLookupService>((ref) {
  if (configuredApiBaseUrl.isEmpty) {
    return const FakeFlightLookupService();
  }
  return DioFlightLookupService(
    baseUrl: configuredApiBaseUrl,
    authTokenProvider: ref.watch(authTokenProvider),
  );
});

/// FR-06 lookup budget (default 4 s), injectable so widget tests can
/// exercise the timeout path without waiting real seconds.
final flightLookupTimeoutProvider = Provider<Duration>((ref) => defaultFlightLookupTimeout);

/// On-device flight-ticket OCR capture seam (Apple Vision / ML Kit).
/// Defaults to the native method channel; widget tests override with fakes.
final ticketOcrServiceProvider = Provider<TicketOcrService>(
  (ref) => const MethodChannelTicketOcrService(),
);

/// Injectable UTC clock (epoch ms). Production reads the wall clock; consent
/// timestamps and other UI stamps go through this so tests can pin time.
final nowUtcMsProvider = Provider<NowUtcMsProvider>((ref) => systemNowUtcMs);

/// Native monotonic clock source (`jetlag_manager/clock` channel:
/// `SystemClock.elapsedRealtime` on Android, `ProcessInfo.systemUptime`
/// on iOS). Tests fake it.
final monotonicClockSourceProvider = Provider<MonotonicClockSource>(
  (ref) => const MethodChannelMonotonicClockSource(),
);

/// `clock_anchors` persistence (NFR-05). Wired to [appDatabaseProvider].
final clockAnchorRepositoryProvider = Provider<ClockAnchorRepository>(
  (ref) => ClockAnchorRepository(ref.watch(appDatabaseProvider)),
);

/// Clock-skew service (NFR-05): one `checkNow()` compares the native
/// monotonic reading with the persisted anchor and advances trust per the
/// guard contract.
final clockSkewServiceProvider = Provider<ClockSkewService>(
  (ref) => ClockSkewService(
    anchors: ref.watch(clockAnchorRepositoryProvider),
    monotonic: ref.watch(monotonicClockSourceProvider),
    nowUtcMs: ref.watch(nowUtcMsProvider),
  ),
);

/// Clock-skew guard state (NFR-05): runs [ClockSkewService.checkNow] and
/// exposes the verdict to the timeline banner. Where the native channel is
/// absent (desktop/tests) the verdict is [ClockGuardUnavailable] — no
/// banner, no persisted anchor. The app root invalidates this on every
/// resume (before reconciling notifications) so a mid-flight clock change
/// re-evaluates instead of trusting the process-lifetime cached verdict.
final clockGuardProvider = FutureProvider<ClockGuardResult>(
  (ref) => ref.watch(clockSkewServiceProvider).checkNow(),
);

/// OS notification adapter behind the rolling scheduler (FR-17). Tests
/// override with a fake gateway.
final notificationGatewayProvider = Provider<NotificationGateway>(
  (ref) => PluginNotificationGateway(),
);

/// Rolling notification scheduler (FR-17/NFR-04). Reconcile triggers:
/// plan-generation completion (see [planControllerProvider]), timeline
/// load, app resume (`app.dart`), and the 12 h workmanager top-up
/// (`background_tasks.dart`).
final rollingSchedulerProvider = Provider<RollingScheduler>(
  (ref) => RollingScheduler(
    db: ref.watch(appDatabaseProvider),
    planRepository: ref.watch(planRepositoryProvider),
    gateway: ref.watch(notificationGatewayProvider),
    nowUtcMs: ref.watch(nowUtcMsProvider),
  ),
);

/// Whether Android exact alarms are currently denied (last reconcile
/// fell back to inexact scheduling); drives the timeline
/// `exact_alarm_banner` (spec §5.4.2).
final exactAlarmDeniedProvider = StateProvider<bool>((ref) => false);

/// Asked-flag persistence for the notification-permission explainer
/// (shared_preferences key `notif_permission_asked_v1`). Tests override
/// with an in-memory store.
final notificationPermissionAskedStoreProvider = Provider<NotificationPermissionAskedStore>(
  (ref) => const SharedPreferencesNotificationPermissionAskedStore(),
);

/// Display-tz shared_preferences mirror (key `display_tz_mode_v1`):
/// carries the timeline tz toggle across a lagged profile-row write.
/// Tests override with a fake store (incl. delayed reads/writes).
final displayTzModeStoreProvider = Provider<DisplayTzModeStore>(
  (ref) => const SharedPreferencesDisplayTzModeStore(),
);

/// Whether notification permission is currently denied (resolved via the
/// asked-flag); drives the timeline `notification_permission_banner`.
/// Refreshed on resume, after generation, and on timeline load via
/// [NotificationPermissionService.refreshStatus].
final notificationPermissionDeniedProvider = StateProvider<bool>((ref) => false);

/// Notification-permission flow (design §2/§5a.1): explainer at
/// generate-confirm + OS prompt on Allow, status refreshes on
/// resume/generation. Wired to [notificationGatewayProvider] and the
/// asked-flag store; reports denied state into
/// [notificationPermissionDeniedProvider].
final notificationPermissionServiceProvider = Provider<NotificationPermissionService>(
  (ref) => NotificationPermissionService(
    gateway: ref.watch(notificationGatewayProvider),
    askedStore: ref.watch(notificationPermissionAskedStoreProvider),
    onDeniedChanged: (denied) =>
        ref.read(notificationPermissionDeniedProvider.notifier).state = denied,
  ),
);
