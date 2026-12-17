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

    test('generic seek-light/neutral cards stay safe for light-restricted users', () {
      final seek = cards['seek_light'] as Map<String, dynamic>;
      expect(seek['instruction'] as String, contains('retinal disease'));
      expect(seek['instruction'] as String, contains('do not seek outdoor daylight'));
      final groundSeek = cards['SEEK_LIGHT_GROUND_DAY'] as Map<String, dynamic>;
      expect(jsonEncode(groundSeek), contains('capped-light'));
      final neutral = cards['NEUTRAL_GROUND_DAY'] as Map<String, dynamic>;
      expect(neutral['instruction'] as String, contains('photosensitizing'));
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
      final sleepCards = cards.entries
          .where((entry) => entry.key == 'sleep_dark_fallback' || entry.key.startsWith('SLEEP'))
          .toList();
      expect(sleepCards, isNotEmpty);
      for (final entry in sleepCards) {
        final card = entry.value as Map<String, dynamic>;
        expect(card['fallback'], fr10, reason: entry.key);
        expect(jsonEncode(card), contains(fr10), reason: entry.key);
      }
    });

    test('every SLEEP card carries the early-wake escape guidance tip', () {
      const earlyWake =
          "If you wake early, get up and continue the next plan block; don't force extra sleep";
      final sleepCards = cards.entries
          .where((entry) => entry.key == 'sleep_dark_fallback' || entry.key.startsWith('SLEEP'))
          .toList();
      expect(sleepCards, isNotEmpty);
      for (final entry in sleepCards) {
        final card = entry.value as Map<String, dynamic>;
        final tips = (card['tips'] as List<dynamic>).cast<String>();
        expect(tips, contains(earlyWake), reason: entry.key);
      }
    });

    test('SLEEP_GROUND_DAY why-now explains bounded shifted-window sleep', () {
      final card = cards['SLEEP_GROUND_DAY'] as Map<String, dynamic>;
      final whyNow = (card['why_now'] as String).toLowerCase();
      expect(whyNow, contains('bounded'));
      expect(whyNow, contains('shifted'));
      expect(whyNow, contains('sleep window'));
    });

    // Pinned engine emission matrix. The root package has no engine
    // dependency, so the 8 engine-emitted guidance codes are pinned here
    // verbatim from their engine sources:
    // - codes: `_guidanceFor` in packages/circadian_engine/lib/src/
    //   beam_search_solver.dart (seek_light/avoid_light/neutral) plus
    //   sleepDarkFallbackGuidance/napGuidance/caffeineOkGuidance/
    //   caffeineCutoffGuidance/melatoninGuidance in
    //   packages/circadian_engine/lib/src/post_pass.dart:10-22.
    // - contexts: `_allowedActions` in beam_search_solver.dart emits
    //   SEEK/AVOID/NEUTRAL primaries in sleep-forbidden contexts
    //   (AIRPORT_TRANSIT + TAKEOFF_LANDING, ContextMask in context_mask.dart)
    //   and adds SLEEP everywhere else; nap/melatonin post-pass overlays
    //   exclude sleep-forbidden contexts (`_napEligible`, melatoninForbidden);
    //   caffeine overlays layer on any wake slot, so all five contexts are
    //   pinned for them.
    const engineEmissions = <(String, String, List<String>)>[
      (
        'seek_light',
        'SEEK_LIGHT',
        ['GROUND_DAY', 'GROUND_NIGHT', 'AIRPORT_TRANSIT', 'IN_FLIGHT', 'TAKEOFF_LANDING'],
      ),
      (
        'avoid_light',
        'AVOID_LIGHT',
        ['GROUND_DAY', 'GROUND_NIGHT', 'AIRPORT_TRANSIT', 'IN_FLIGHT', 'TAKEOFF_LANDING'],
      ),
      (
        'neutral',
        'NEUTRAL',
        ['GROUND_DAY', 'GROUND_NIGHT', 'AIRPORT_TRANSIT', 'IN_FLIGHT', 'TAKEOFF_LANDING'],
      ),
      ('sleep_dark_fallback', 'SLEEP', ['GROUND_DAY', 'GROUND_NIGHT', 'IN_FLIGHT']),
      ('nap', 'NAP', ['GROUND_DAY', 'GROUND_NIGHT', 'IN_FLIGHT']),
      ('melatonin', 'MELATONIN', ['GROUND_DAY', 'GROUND_NIGHT', 'IN_FLIGHT']),
      (
        'caffeine_ok',
        'CAFFEINE_OK',
        ['GROUND_DAY', 'GROUND_NIGHT', 'AIRPORT_TRANSIT', 'IN_FLIGHT', 'TAKEOFF_LANDING'],
      ),
      (
        'caffeine_cutoff',
        'CAFFEINE_CUTOFF',
        ['GROUND_DAY', 'GROUND_NIGHT', 'AIRPORT_TRANSIT', 'IN_FLIGHT', 'TAKEOFF_LANDING'],
      ),
    ];

    // Documented resolution contract (see the JSON _meta block): context-
    // specific composite key first, then the exact engine guidance_code,
    // then the action-type key.
    Map<String, dynamic>? resolveCard(String code, String actionType, String contextEnv) {
      final direct = cards['${actionType}_$contextEnv'] ?? cards[code] ?? cards[actionType];
      return direct as Map<String, dynamic>?;
    }

    test('every engine-emitted guidance_code resolves in every emitted context', () {
      for (final (code, actionType, contexts) in engineEmissions) {
        for (final context in contexts) {
          final card = resolveCard(code, actionType, context);
          expect(
            card,
            isNotNull,
            reason: 'no guidance card resolves $code / $actionType / $context',
          );
          expect(card!['instruction'] as String, isNotEmpty, reason: '$code / $context');
        }
      }
    });

    test('the 8 engine guidance codes exist as exact keys', () {
      for (final (code, _, _) in engineEmissions) {
        expect(cards.containsKey(code), isTrue, reason: 'missing exact engine code key: $code');
      }
    });

    test('TAKEOFF_LANDING composite cards exist for emitted primary actions', () {
      // _allowedActions emits SEEK_LIGHT/AVOID_LIGHT/NEUTRAL primaries in
      // TAKEOFF_LANDING (sleep-forbidden branch).
      for (final action in ['SEEK_LIGHT', 'AVOID_LIGHT', 'NEUTRAL']) {
        expect(
          cards.containsKey('${action}_TAKEOFF_LANDING'),
          isTrue,
          reason: 'missing ${action}_TAKEOFF_LANDING card',
        );
      }
    });

    test('_meta documents the guidance_code resolution contract', () {
      final meta = root['_meta'] as Map<String, dynamic>;
      final contract = meta['guidance_code_contract'] as String?;
      expect(contract, isNotNull);
      expect(contract, contains('seek_light'));
      expect(contract, contains('sleep_dark_fallback'));
      expect(contract, contains('TAKEOFF_LANDING'));
    });
  });
}
