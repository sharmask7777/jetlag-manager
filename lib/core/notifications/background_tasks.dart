import 'dart:async';

import 'package:flutter/services.dart';
import 'package:jetlag_manager/core/notifications/notification_gateway.dart';
import 'package:jetlag_manager/core/notifications/rolling_scheduler.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/plan_repository.dart';
import 'package:jetlag_manager/data/repositories/repository_support.dart';
import 'package:jetlag_manager/main.dart';
import 'package:path_provider/path_provider.dart';
import 'package:workmanager/workmanager.dart';

/// Unique name (and task name) of the 12 h periodic rolling top-up
/// (spec §5.4.1). On iOS this string is also the BGTaskScheduler
/// identifier, so it must match `BGTaskSchedulerPermittedIdentifiers` in
/// Info.plist verbatim.
const String rollingTopUpTask = 'jetlag.rolling_top_up';

/// Runs one rolling-scheduler top-up against already-open stores: the
/// testable core of the workmanager callback. Returns false (instead of
/// throwing) when the pass fails so the platform worker can report a
/// retryable failure; the next scheduled top-up converges the queue.
Future<bool> runRollingTopUp({
  required AppDatabase db,
  required PlanRepository planRepository,
  required NotificationGateway gateway,
  NowUtcMsProvider? nowUtcMs,
}) async {
  try {
    await gateway.initialize();
    await RollingScheduler(
      db: db,
      planRepository: planRepository,
      gateway: gateway,
      nowUtcMs: nowUtcMs,
    ).reconcileQueue();
    return true;
  } on Object {
    return false;
  }
}

// coverage:ignore-start
// Platform glue only: the workmanager entry point runs in a background
// isolate the test VM cannot spawn, and registration talks to the native
// WorkManager/BGTaskScheduler. The work itself (runRollingTopUp above) is
// covered with fakes; this glue is exercised on device (Task 14).
/// Top-level workmanager entry point (0.10.x API: a `@pragma('vm:entry-point')`
/// top-level function handed to `Workmanager().executeTask(...)`), kept
/// alive by the pragma from tree-shaking in release builds.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    if (taskName != rollingTopUpTask) {
      // Unknown/foreign task: succeed as a no-op rather than retry-looping.
      return true;
    }
    final directory = await getApplicationDocumentsDirectory();
    final databases = await openDatabases(directory: directory, bundle: rootBundle);
    try {
      return await runRollingTopUp(
        db: databases.appDb,
        planRepository: PlanRepository(databases.appDb),
        gateway: PluginNotificationGateway(),
      );
    } finally {
      await databases.appDb.close();
      await databases.airportDb.close();
    }
  });
}

/// Initializes workmanager and registers the 12 h periodic top-up.
/// Android honors the frequency; iOS ignores frequency and uses the
/// initial delay as the BGAppRefreshTask earliest-begin hint.
Future<void> initializeRollingTopUps() async {
  final workmanager = Workmanager();
  await workmanager.initialize(callbackDispatcher);
  await workmanager.registerPeriodicTask(
    rollingTopUpTask,
    rollingTopUpTask,
    frequency: const Duration(hours: 12),
    initialDelay: const Duration(hours: 12),
  );
}

// coverage:ignore-end
