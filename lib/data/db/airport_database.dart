// Drift .check() DSL self-references (see app_database.dart).
// ignore_for_file: recursive_getters

import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3pkg;

part 'airport_database.g.dart';

// coverage:ignore-start
// Declarative Drift schema (see app_database.dart): never executes at
// runtime, excluded from coverage; the AirportDatabase logic below counts.
/// §3.1 read-only reference table: bundled airports with IATA/ICAO codes,
/// coordinates and IANA timezones. Lives in its own database file so the
/// dataset can be swapped atomically without touching user data.
@TableIndex(name: 'idx_airports_search', columns: {#city, #name})
class Airports extends Table {
  TextColumn get iataCode => text().customConstraint('NOT NULL CHECK (length(iata_code) = 3)')();

  TextColumn get icaoCode => text().named('icao_code').nullable()();

  TextColumn get name => text()();

  TextColumn get city => text()();

  TextColumn get countryIso2 => text().named('country_iso2')();

  RealColumn get latitude => real().check(latitude.isBetweenValues(-90, 90))();

  RealColumn get longitude => real().check(longitude.isBetweenValues(-180, 180))();

  TextColumn get ianaTimezone => text().named('iana_timezone')();

  IntColumn get dataVersion => integer()();

  @override
  Set<Column> get primaryKey => {iataCode};
}

@DriftDatabase(tables: [Airports])
// coverage:ignore-end
class AirportDatabase extends _$AirportDatabase {
  new(super.e);

  /// Opens [file] through SQLite's read-only mode (`mode=ro`): any write
  /// attempt fails at the SQLite layer, not just by app convention.
  /// Migrations are disabled — the bundled file already carries the schema
  /// (built by `tool/build_airports_db.dart`).
  factory forFile(File file) {
    final raw = sqlite3pkg.sqlite3.open(file.path, mode: sqlite3pkg.OpenMode.readOnly);
    return AirportDatabase(NativeDatabase.opened(raw, enableMigrations: false));
  }

  /// Writes bundled asset [bytes] to [targetFile] and opens it read-only.
  ///
  /// Flutter assets are immutable bundles, so the app copies the seed file
  /// into its documents/cache directory on first launch (Task 10 wiring);
  /// the copy is then opened with [AirportDatabase.forFile].
  static Future<AirportDatabase> openFromBytes(Uint8List bytes, File targetFile) async {
    await targetFile.parent.create(recursive: true);
    await targetFile.writeAsBytes(bytes, flush: true);
    return AirportDatabase.forFile(targetFile);
  }

  @override
  int get schemaVersion => 1;
}
