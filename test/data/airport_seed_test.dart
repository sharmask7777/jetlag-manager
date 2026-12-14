import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/data/db/airport_database.dart';
import 'package:jetlag_manager/data/repositories/airport_repository.dart';

void main() {
  group('bundled airport seed DB (assets/db/airports_ref_v1.sqlite)', () {
    final seedFile = File('assets/db/airports_ref_v1.sqlite');

    test('exists and stays under the 4 MB NFR-03 budget', () {
      expect(seedFile.existsSync(), isTrue, reason: 'run tool/build_airports_db.dart');
      final bytes = seedFile.lengthSync();
      expect(bytes, lessThan(4 * 1024 * 1024));
      expect(bytes, greaterThan(1024));
    });

    test('contains spec airports with correct tz and coordinates', () async {
      final db = AirportDatabase.forFile(seedFile);
      addTearDown(db.close);
      final repo = AirportRepository(db);

      final blr = await repo.byIata('BLR');
      expect(blr, isNotNull);
      expect(blr!.ianaTimezone, 'Asia/Kolkata');
      expect(blr.latitude, closeTo(13.1986, 0.02));
      expect(blr.longitude, closeTo(77.7066, 0.02));
      expect(blr.countryIso2, 'IN');
      expect(blr.dataVersion, 1);

      final sfo = await repo.byIata('SFO');
      expect(sfo!.ianaTimezone, 'America/Los_Angeles');
      expect(sfo.latitude, closeTo(37.6213, 0.02));
      expect(sfo.longitude, closeTo(-122.379, 0.02));

      final nrt = await repo.byIata('NRT');
      expect(nrt!.ianaTimezone, 'Asia/Tokyo');
      expect(nrt.latitude, closeTo(35.772, 0.02));
      expect(nrt.longitude, closeTo(140.3929, 0.02));

      final lhr = await repo.byIata('LHR');
      expect(lhr!.ianaTimezone, 'Europe/London');

      final jfk = await repo.byIata('JFK');
      expect(jfk!.ianaTimezone, 'America/New_York');

      expect(await repo.byIata('ZZZ'), isNull);
      final countRow = await db.customSelect('SELECT COUNT(*) AS n FROM airports').getSingle();
      expect(countRow.read<int>('n'), greaterThanOrEqualTo(200));
    });

    test('opens truly read-only: writes are rejected by SQLite', () async {
      final db = AirportDatabase.forFile(seedFile);
      addTearDown(db.close);
      await expectLater(
        db.customStatement(
          "INSERT INTO airports VALUES ('XXX', NULL, 'X', 'X', 'XX', 0, 0, 'UTC', 1)",
        ),
        throwsA(anything),
      );
    });

    test('openFromBytes copies bytes then opens read-only', () async {
      final bytes = seedFile.readAsBytesSync();
      final dir = await Directory.systemTemp.createTemp('jetlag_airport_test');
      addTearDown(() async {
        await dir.delete(recursive: true);
      });
      final target = File('${dir.path}/airports_ref.sqlite');
      final db = await AirportDatabase.openFromBytes(bytes, target);
      addTearDown(db.close);
      final repo = AirportRepository(db);
      expect((await repo.byIata('BLR'))?.ianaTimezone, 'Asia/Kolkata');
      expect(target.existsSync(), isTrue);
    });
  });

  group('guidance cards (assets/copy/guidance_cards_en.json)', () {
    late Map<String, dynamic> root;
    late Map<String, dynamic> cards;

    setUp(() async {
      final text = await File('assets/copy/guidance_cards_en.json').readAsString();
      root = jsonDecode(text) as Map<String, dynamic>;
      cards = root['cards'] as Map<String, dynamic>;
    });

    test('is marked DRAFT pending clinical review', () {
      final meta = root['_meta'] as Map<String, dynamic>;
      expect(meta['status'] as String, contains('DRAFT'));
    });

    test('every action_type has at least one card', () {
      const actionTypes = [
        'SEEK_LIGHT',
        'AVOID_LIGHT',
        'SLEEP',
        'NAP',
        'MELATONIN',
        'CAFFEINE_OK',
        'CAFFEINE_CUTOFF',
        'NEUTRAL',
      ];
      for (final actionType in actionTypes) {
        final hasCard = cards.keys.any(
          (code) => code == actionType || code.startsWith('${actionType}_'),
        );
        expect(hasCard, isTrue, reason: 'missing guidance card for $actionType');
      }
    });

    test('every card has instruction, why-now rationale and tips', () {
      for (final entry in cards.entries) {
        final card = entry.value as Map<String, dynamic>;
        expect(card['instruction'] as String, isNotEmpty, reason: entry.key);
        expect(card['why_now'] as String, isNotEmpty, reason: entry.key);
        final tips = card['tips'] as List<dynamic>;
        expect(tips, isNotEmpty, reason: entry.key);
        expect(tips.every((tip) => (tip as String).isNotEmpty), isTrue);
      }
    });

    test('every SLEEP card carries the exact FR-10 fallback string', () {
      const fr10 = 'If unable to sleep, remain in darkness / keep eye mask on';
      final sleepCards = cards.entries.where((entry) => entry.key.startsWith('SLEEP')).toList();
      expect(sleepCards, isNotEmpty);
      for (final entry in sleepCards) {
        final card = entry.value as Map<String, dynamic>;
        expect(card['fallback'], fr10, reason: entry.key);
        expect(jsonEncode(card), contains(fr10), reason: entry.key);
      }
    });
  });
}
