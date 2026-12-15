import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jetlag_manager/app.dart';
import 'package:jetlag_manager/core/notifications/background_tasks.dart';
import 'package:jetlag_manager/core/notifications/notification_gateway.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/core/time/tz_resolver.dart';
import 'package:jetlag_manager/data/db/airport_database.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/db/db_key_provider.dart';
import 'package:jetlag_manager/data/db/platform_db_key_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

/// Opens both databases under [directory]: the writable user DB and the
/// read-only airport reference DB copied from the bundled asset bytes.
///
/// Encryption (NFR-06, Task 12): the user DB opens through
/// [PlatformDbKeyProvider] with `sqlCipher: true` — Android unwraps the
/// per-install passphrase from the AndroidKeyStore, iOS reads it from the
/// Keychain, and both apply `PRAGMA key` (see `platform_db_key_provider.dart`
/// and the native channels). Where no native handler exists (desktop,
/// tests) the provider returns null and the DB opens plaintext through the
/// documented [NoDbKeyProvider] seam. Gap: installs created before this
/// wiring (dev builds only; the app has not shipped) hold a plaintext file
/// that a keyed open cannot read — there is deliberately no plaintext →
/// encrypted migration path yet.
Future<({AppDatabase appDb, AirportDatabase airportDb, File userDbFile})> openDatabases({
  required Directory directory,
  required AssetBundle bundle,
  DbKeyProvider? keyProvider,
  bool sqlCipher = true,
}) async {
  final userDbFile = File('${directory.path}/user_app.sqlite');
  final appDb = await AppDatabase.open(
    userDbFile,
    keyProvider: keyProvider ?? const PlatformDbKeyProvider(),
    sqlCipher: sqlCipher,
  );
  final seed = await bundle.load('assets/db/airports_ref_v1.sqlite');
  final airportDb = await AirportDatabase.openFromBytes(
    seed.buffer.asUint8List(seed.offsetInBytes, seed.lengthInBytes),
    File('${directory.path}/airports_ref.sqlite'),
  );
  return (appDb: appDb, airportDb: airportDb, userDbFile: userDbFile);
}

/// Builds the root [ProviderScope] with both databases opened under
/// [directory]. Split from [main] so the wiring is testable without the
/// platform plugins (`path_provider`) that only exist on device.
Future<ProviderScope> createAppScope({
  required Directory directory,
  required AssetBundle bundle,
}) async {
  final databases = await openDatabases(directory: directory, bundle: bundle);
  // coverage:ignore-start
  // iOS file protection (NFR-06): force the DB open (drift creates the file
  // and WAL sidecars on first query), then apply
  // NSFileProtectionCompleteUntilFirstUserAuthentication to the DB and its
  // -wal/-shm sidecars. The test host is never iOS, so this is device-only
  // (Task 14); failures are loud — an unprotected DB must not boot silently.
  if (Platform.isIOS) {
    await databases.appDb.select(databases.appDb.userProfiles).get();
    debugPrint('TRACE-BOOT file-protection');
    for (final suffix in const ['', '-wal', '-shm']) {
      final file = File('${databases.userDbFile.path}$suffix');
      if (file.existsSync()) {
        await applyIosFileProtection(file);
      }
    }
  }
  // coverage:ignore-end
  return ProviderScope(
    overrides: [
      appDatabaseProvider.overrideWithValue(databases.appDb),
      airportDatabaseProvider.overrideWithValue(databases.airportDb),
    ],
    child: const JetlagManagerApp(),
  );
}

// coverage:ignore-start
// Platform glue only: binding init, tzdata init, the path_provider lookup,
// notifications/workmanager bootstrap and runApp. None of these plugins
// have implementations in the test VM, so these lines are exercised on
// device (Task 14) instead; everything they wire together
// (openDatabases/createAppScope above) is tested.
Future<void> main() async {
  debugPrint('TRACE-BOOT main');
  WidgetsFlutterBinding.ensureInitialized();
  initializeTzResolver();
  // Rolling-notification plumbing (FR-17): initialize the notifications
  // plugin and ask for permission once at first launch (the onboarding
  // moment, spec §5.4.2), then arm the 12 h workmanager top-up. All
  // best-effort: a failed bootstrap degrades to resume/generation
  // reconciles instead of blocking app start.
  debugPrint('TRACE-BOOT tz');
  // Both bootstraps are best-effort (see the catch clauses) — and a HUNG
  // plugin future must degrade the same way instead of blocking runApp on a
  // blank surface forever (observed on a CI simulator where a platform
  // channel never replied). try/catch alone cannot catch a hang, hence the
  // explicit timeouts; TimeoutException lands in the same handlers.
  try {
    final gateway = PluginNotificationGateway();
    await gateway.initialize().timeout(const Duration(seconds: 10));
    await gateway.requestNotificationsPermission().timeout(const Duration(seconds: 10));
  } on Object {
    // No notifications plugin on this platform (desktop/tests), or it hung:
    // in-app flows still work; alerts simply never schedule.
  }
  try {
    await initializeRollingTopUps().timeout(const Duration(seconds: 10));
  } on Object {
    // No workmanager on this platform (or it hung): resume/generation
    // reconciles cover the rolling queue (with the sentinel as backstop).
  }
  debugPrint('TRACE-BOOT plugins-done');
  final directory = await getApplicationDocumentsDirectory();
  debugPrint('TRACE-BOOT docs-ok');
  debugPrint('TRACE-BOOT scope-start');
  final scope = await createAppScope(directory: directory, bundle: rootBundle);
  debugPrint('TRACE-BOOT scope-done runApp');
  runApp(scope);
}

// coverage:ignore-end
