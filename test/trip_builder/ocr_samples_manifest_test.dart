import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/data/db/airport_database.dart';
import 'package:jetlag_manager/data/repositories/airport_repository.dart';
import 'package:jetlag_manager/features/trip_builder/ticket_text_parser.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3pkg;

AirportDatabase makeAirportDb() {
  final raw = sqlite3pkg.sqlite3.openInMemory()
    ..execute('''
    CREATE TABLE airports (
      iata_code TEXT PRIMARY KEY CHECK (length(iata_code) = 3),
      icao_code TEXT,
      name TEXT NOT NULL,
      city TEXT NOT NULL,
      country_iso2 TEXT NOT NULL,
      latitude REAL NOT NULL CHECK (latitude BETWEEN -90.0 AND 90.0),
      longitude REAL NOT NULL CHECK (longitude BETWEEN -180.0 AND 180.0),
      iana_timezone TEXT NOT NULL,
      data_version INTEGER NOT NULL
    );
    ''')
    ..execute(
      'INSERT INTO airports VALUES '
      " ('DEL','VIDP','Indira Gandhi International','Delhi','IN',28.5562,77.1,'Asia/Kolkata',1),"
      " ('BLR','VOBL','Kempegowda International Airport','Bengaluru','IN',13.1986,77.7066,'Asia/Kolkata',1),"
      " ('SFO','KSFO','San Francisco International','San Francisco','US',37.6213,-122.379,'America/Los_Angeles',1),"
      " ('JFK','KJFK','John F. Kennedy International','New York','US',40.6413,-73.7781,'America/New_York',1),"
      " ('LHR','EGLL','London Heathrow','London','GB',51.47,-0.4543,'Europe/London',1),"
      " ('NRT','RJAA','Narita International','Narita','JP',35.772,140.3929,'Asia/Tokyo',1),"
      " ('FRA','EDDF','Frankfurt Airport','Frankfurt','DE',50.0333,8.5706,'Europe/Berlin',1),"
      " ('CAN','ZGGG','Guangzhou Baiyun International','Guangzhou','CN',23.3924,113.2988,'Asia/Shanghai',1),"
      " ('FOR','SBFZ','Pinto Martins International','Fortaleza','BR',-3.7763,-38.5326,'America/Fortaleza',1),"
      " ('CHT',NULL,'Tuuta Airport','Chatham Islands','NZ',-43.8,-176.5,'Pacific/Chatham',1);",
    );
  return AirportDatabase(NativeDatabase.opened(raw, enableMigrations: false));
}

List<dynamic> loadSamples() {
  final manifest = jsonDecode(File('assets/ocr_samples/manifest.json').readAsStringSync());
  return (manifest as Map<String, dynamic>)['samples'] as List<dynamic>;
}

void main() {
  late AirportDatabase airportDb;
  late AirportRepository airportRepository;

  setUp(() {
    airportDb = makeAirportDb();
    airportRepository = AirportRepository(airportDb);
    addTearDown(airportDb.close);
  });

  test('every sample exists with a signature matching its mime', () async {
    for (final sample in loadSamples()) {
      final entry = sample as Map<String, dynamic>;
      final name = entry['file'] as String;
      final file = File('assets/ocr_samples/$name');
      expect(file.existsSync(), isTrue, reason: name);
      final header = await file.openRead(0, 8).expand((b) => b).toList();
      final expected = switch (entry['mime']) {
        'application/pdf' => '%PDF'.codeUnits,
        'image/png' => [0x89, 0x50, 0x4E, 0x47],
        'image/jpeg' => [0xFF, 0xD8],
        _ => fail('unknown mime ${entry['mime']}'),
      };
      expect(header.take(expected.length), expected, reason: name);
    }
  });

  test('ideal OCR text parses to exactly the manifest legs', () async {
    for (final sample in loadSamples()) {
      final entry = sample as Map<String, dynamic>;
      final name = entry['file'] as String;
      final text = (entry['pages'] as List<dynamic>)
          .expand((p) => p as List<dynamic>)
          .cast<String>()
          .join('\n');
      final candidates = await parseTicketText(text, airportRepository, DateTime(2026, 12, 23));
      final expectedLegs = entry['legs'] as List<dynamic>;
      expect(candidates.length, expectedLegs.length, reason: name);
      for (var i = 0; i < candidates.length; i++) {
        final leg = expectedLegs[i] as Map<String, dynamic>;
        expect(candidates[i].originIata, leg['origin'], reason: '$name leg $i');
        expect(candidates[i].destIata, leg['dest'], reason: '$name leg $i');
        expect(candidates[i].carrierIata, leg['carrier'], reason: '$name leg $i');
        expect(candidates[i].flightNumber, leg['flightNumber'], reason: '$name leg $i');
        expect(candidates[i].depLocalWall, leg['depWall'], reason: '$name leg $i');
        expect(candidates[i].arrLocalWall, leg['arrWall'], reason: '$name leg $i');
      }
    }
  });
}
