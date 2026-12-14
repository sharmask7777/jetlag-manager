import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

const _defaultInput = 'tool/airports_seed.json';
const _defaultOutput = 'assets/db/airports_ref_v1.sqlite';
const int _maxBytes = 4 * 1024 * 1024;

/// §3.1 schema, verbatim from jetlag-manager-specs.md.
const _createTable = '''
CREATE TABLE airports (
    iata_code       TEXT PRIMARY KEY CHECK (length(iata_code) = 3),
    icao_code       TEXT,
    name            TEXT NOT NULL,
    city            TEXT NOT NULL,
    country_iso2    TEXT NOT NULL,
    latitude        REAL NOT NULL CHECK (latitude BETWEEN -90.0 AND 90.0),
    longitude       REAL NOT NULL CHECK (longitude BETWEEN -180.0 AND 180.0),
    iana_timezone   TEXT NOT NULL,
    data_version    INTEGER NOT NULL
)''';
const _createIndex = 'CREATE INDEX idx_airports_search ON airports(city, name)';
const _insertSql =
    'INSERT INTO airports (iata_code, icao_code, name, city, country_iso2, '
    'latitude, longitude, iana_timezone, data_version) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)';

/// One validated seed row.
typedef _AirportRow = ({
  String iataCode,
  String? icaoCode,
  String name,
  String city,
  String countryIso2,
  double latitude,
  double longitude,
  String ianaTimezone,
});

void main(List<String> args) {
  final input = args.isNotEmpty ? args[0] : _defaultInput;
  final output = args.length > 1 ? args[1] : _defaultOutput;
  final count = buildAirportsDb(inputPath: input, outputPath: output);
  final bytes = File(output).lengthSync();
  stdout.writeln('wrote $count airports to $output ($bytes bytes)');
}

/// Builds the §3.1 seed DB at [outputPath] from the curated JSON dataset at
/// [inputPath] and returns the row count. Re-runnable: any existing output
/// (plus SQLite sidecars) is removed first, rows are inserted sorted by
/// IATA inside one transaction, and the result is asserted to stay under
/// the 4 MB NFR-03 budget. Validation is loud — unknown IANA timezones,
/// duplicate/short IATA codes and out-of-range coordinates abort the build
/// instead of shipping bad reference data.
int buildAirportsDb({required String inputPath, required String outputPath}) {
  final source = File(inputPath);
  if (!source.existsSync()) {
    throw StateError('airport seed source not found: $inputPath');
  }
  final (dataVersion, rows) = _loadRows(source);
  _validateTimezones(rows);

  final output = File(outputPath);
  output.parent.createSync(recursive: true);
  _removeIfPresent(output);
  _removeIfPresent(File('$outputPath-wal'));
  _removeIfPresent(File('$outputPath-shm'));
  _removeIfPresent(File('$outputPath-journal'));

  final db = sqlite3.open(outputPath);
  try {
    db
      ..execute('BEGIN')
      ..execute(_createTable)
      ..execute(_createIndex);
    for (final row in rows) {
      db.execute(_insertSql, [
        row.iataCode,
        row.icaoCode,
        row.name,
        row.city,
        row.countryIso2,
        row.latitude,
        row.longitude,
        row.ianaTimezone,
        dataVersion,
      ]);
    }
    db
      ..execute('COMMIT')
      ..execute('VACUUM');
  } on Object {
    try {
      db.execute('ROLLBACK');
    } on Object {
      // No active transaction (e.g. COMMIT already succeeded); the original
      // error below is the one that matters.
    }
    rethrow;
  } finally {
    db.close();
  }

  final bytes = output.lengthSync();
  if (bytes >= _maxBytes) {
    throw StateError('seed DB is $bytes bytes, over the 4 MB NFR-03 budget');
  }
  return rows.length;
}

(int, List<_AirportRow>) _loadRows(File source) {
  final decoded = jsonDecode(source.readAsStringSync());
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('seed source root must be a JSON object');
  }
  final versionValue = decoded['data_version'];
  if (versionValue is! int) {
    throw const FormatException('seed source data_version must be an integer');
  }
  final rawRows = decoded['airports'];
  if (rawRows is! List<dynamic>) {
    throw const FormatException('seed source airports must be a JSON array');
  }
  final rows = <_AirportRow>[];
  final seen = <String>{};
  for (final raw in rawRows) {
    final row = _parseRow(raw);
    if (!seen.add(row.iataCode)) {
      throw FormatException('duplicate iata_code in seed source: ${row.iataCode}');
    }
    rows.add(row);
  }
  rows.sort((a, b) => a.iataCode.compareTo(b.iataCode));
  return (versionValue, rows);
}

_AirportRow _parseRow(Object? raw) {
  if (raw is! Map<String, dynamic>) {
    throw const FormatException('each airport row must be a JSON object');
  }
  final iata = _stringField(raw, 'iata_code');
  final latitude = _doubleField(raw, 'latitude', iata);
  final longitude = _doubleField(raw, 'longitude', iata);
  if (iata.length != 3) {
    throw FormatException('iata_code must be 3 characters for $iata');
  }
  if (latitude < -90 || latitude > 90) {
    throw FormatException('latitude out of range for $iata: $latitude');
  }
  if (longitude < -180 || longitude > 180) {
    throw FormatException('longitude out of range for $iata: $longitude');
  }
  final country = _stringField(raw, 'country_iso2');
  if (country.length != 2) {
    throw FormatException('country_iso2 must be 2 characters for $iata');
  }
  final icaoValue = raw['icao_code'];
  if (icaoValue != null && icaoValue is! String) {
    throw FormatException('icao_code must be a string or null for $iata');
  }
  return (
    iataCode: iata,
    icaoCode: icaoValue as String?,
    name: _stringField(raw, 'name'),
    city: _stringField(raw, 'city'),
    countryIso2: country,
    latitude: latitude,
    longitude: longitude,
    ianaTimezone: _stringField(raw, 'iana_timezone'),
  );
}

String _stringField(Map<String, dynamic> row, String key) {
  final value = row[key];
  if (value is! String || value.isEmpty) {
    throw FormatException('field $key must be a non-empty string');
  }
  return value;
}

double _doubleField(Map<String, dynamic> row, String key, String iata) {
  final value = row[key];
  if (value is! num) {
    throw FormatException('field $key must be a number for $iata');
  }
  return value.toDouble();
}

void _validateTimezones(List<_AirportRow> rows) {
  tz_data.initializeTimeZones();
  for (final row in rows) {
    try {
      tz.getLocation(row.ianaTimezone);
    } on tz.LocationNotFoundException {
      throw FormatException('unknown IANA timezone ${row.ianaTimezone} for ${row.iataCode}');
    }
  }
}

void _removeIfPresent(File file) {
  if (file.existsSync()) {
    file.deleteSync();
  }
}
