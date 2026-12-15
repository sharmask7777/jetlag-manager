import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/app.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/db/db_key_provider.dart';
import 'package:jetlag_manager/data/repositories/airport_repository.dart';
import 'package:jetlag_manager/data/repositories/profile_repository.dart';
import 'package:jetlag_manager/main.dart' as app_main;
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('boots to onboarding when no profile exists', (tester) async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const JetlagManagerApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('onboarding_age')), findsOneWidget);
  });

  // The bootstrap tests are plain async tests (not testWidgets): opening
  // real files and loading bundled assets cannot complete inside the
  // fake-async zone. main()'s own plugin glue (path_provider + runApp) is
  // covered by the Task 14 device smoke instead — see lib/main.dart.
  test('openDatabases creates the user DB and copies the airport seed', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final dir = Directory.systemTemp.createTempSync('jetlag_open_dbs_test');
    addTearDown(() {
      dir.deleteSync(recursive: true);
    });
    final databases = await app_main.openDatabases(directory: dir, bundle: rootBundle);
    addTearDown(databases.appDb.close);
    addTearDown(databases.airportDb.close);

    // The user DB file appears on first query (drift opens lazily).
    expect(await ProfileRepository(databases.appDb).getSingle(), isNull);
    expect(File('${dir.path}/user_app.sqlite').existsSync(), isTrue);
    expect(File('${dir.path}/airports_ref.sqlite').existsSync(), isTrue);
    final airport = await AirportRepository(databases.airportDb).byIata('BLR');
    expect(airport?.ianaTimezone, 'Asia/Kolkata');
  });

  test('openDatabases on mobile refuses plaintext when the key is missing (I1)', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final dir = Directory.systemTemp.createTempSync('jetlag_open_mobile_test');
    addTearDown(() {
      dir.deleteSync(recursive: true);
    });

    await expectLater(
      app_main.openDatabases(
        directory: dir,
        bundle: rootBundle,
        keyProvider: const NoDbKeyProvider(),
        isMobilePlatform: true,
      ),
      throwsStateError,
    );
    // The probe fires before anything writable is opened.
    expect(File('${dir.path}/user_app.sqlite').existsSync(), isFalse);
    expect(File('${dir.path}/airports_ref.sqlite').existsSync(), isFalse);
  });

  test('openDatabases keeps the desktop plaintext seam when not mobile (I1)', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final dir = Directory.systemTemp.createTempSync('jetlag_open_desktop_test');
    addTearDown(() {
      dir.deleteSync(recursive: true);
    });

    final databases = await app_main.openDatabases(
      directory: dir,
      bundle: rootBundle,
      keyProvider: const NoDbKeyProvider(),
      isMobilePlatform: false,
    );
    addTearDown(databases.appDb.close);
    addTearDown(databases.airportDb.close);

    expect(await ProfileRepository(databases.appDb).getSingle(), isNull);
    expect(File('${dir.path}/user_app.sqlite').existsSync(), isTrue);
  });

  test('createAppScope wires both database overrides', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final dir = Directory.systemTemp.createTempSync('jetlag_app_scope_test');
    addTearDown(() {
      dir.deleteSync(recursive: true);
    });

    final scope = await app_main.createAppScope(directory: dir, bundle: rootBundle);

    expect(scope.overrides, hasLength(2));
    expect(scope.child, isA<JetlagManagerApp>());
  });
}
