import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jetlag_manager/app.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/core/time/tz_resolver.dart';
import 'package:jetlag_manager/data/db/airport_database.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/db/db_key_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

/// Opens both databases under [directory]: the writable user DB and the
/// read-only airport reference DB copied from the bundled asset bytes.
///
/// Encryption (NFR-06): this currently opens the user DB **plaintext**
/// through [NoDbKeyProvider]. That is a loud, documented gap, not a claim of
/// encryption at rest — wiring a per-install random key persisted in the
/// platform keystore (Android Keystore / iOS Keychain) through a real
/// [DbKeyProvider] with `sqlCipher: true` lands with the Task 12 platform
/// work. See README "NFR-06 status".
Future<({AppDatabase appDb, AirportDatabase airportDb})> openDatabases({
  required Directory directory,
  required AssetBundle bundle,
}) async {
  final appDb = await AppDatabase.open(
    File('${directory.path}/user_app.sqlite'),
    keyProvider: const NoDbKeyProvider(),
  );
  final seed = await bundle.load('assets/db/airports_ref_v1.sqlite');
  final airportDb = await AirportDatabase.openFromBytes(
    seed.buffer.asUint8List(seed.offsetInBytes, seed.lengthInBytes),
    File('${directory.path}/airports_ref.sqlite'),
  );
  return (appDb: appDb, airportDb: airportDb);
}

/// Builds the root [ProviderScope] with both databases opened under
/// [directory]. Split from [main] so the wiring is testable without the
/// platform plugins (`path_provider`) that only exist on device.
Future<ProviderScope> createAppScope({
  required Directory directory,
  required AssetBundle bundle,
}) async {
  final databases = await openDatabases(directory: directory, bundle: bundle);
  return ProviderScope(
    overrides: [
      appDatabaseProvider.overrideWithValue(databases.appDb),
      airportDatabaseProvider.overrideWithValue(databases.airportDb),
    ],
    child: const JetlagManagerApp(),
  );
}

// coverage:ignore-start
// Platform glue only: binding init, tzdata init, the path_provider lookup
// and runApp. path_provider has no implementation in the test VM, so these
// lines are exercised on device (Task 14) instead; everything they wire
// together (openDatabases/createAppScope above) is tested.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  initializeTzResolver();
  final directory = await getApplicationDocumentsDirectory();
  runApp(await createAppScope(directory: directory, bundle: rootBundle));
}

// coverage:ignore-end
