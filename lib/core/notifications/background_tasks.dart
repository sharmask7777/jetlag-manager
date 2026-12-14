import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:jetlag_manager/core/notifications/notification_gateway.dart';
import 'package:jetlag_manager/core/notifications/rolling_scheduler.dart';
import 'package:jetlag_manager/data/db/airport_database.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/db/platform_db_key_provider.dart';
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
    ({AppDatabase appDb, AirportDatabase airportDb, File userDbFile})? databases;
    try {
      // Key probe BEFORE opening anything writable (C1): on a real device
      // build the db_key channel is registered on this background engine by
      // jetlag_platform_plugin, so a null key (MissingPluginException) means
      // the plugin is absent here — opening the DB would create a PLAINTEXT
      // file beside the encrypted one. Refuse and report failure instead;
      // the next 12 h pass (or a foreground reconcile) converges.
      final key = await const PlatformDbKeyProvider().databaseKey();
      if (key == null) {
        return false;
      }
      final directory = await getApplicationDocumentsDirectory();
      databases = await openDatabases(directory: directory, bundle: rootBundle);
      return await runRollingTopUp(
        db: databases.appDb,
        planRepository: PlanRepository(databases.appDb),
        gateway: PluginNotificationGateway(),
      );
    } on Object {
      // Any failure (key channel error, DB open, reconcile) surfaces as a
      // failed task; WorkManager/BGTaskScheduler retry/next period applies.
      return false;
    } finally {
      await databases?.appDb.close();
      await databases?.airportDb.close();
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
