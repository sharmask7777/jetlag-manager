import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/core/time/tz_resolver.dart';

void main() {
  // Expected UTC instants below are derived by hand from the IANA offset in
  // effect (stated in each comment) via plain UTC arithmetic — never by
  // calling the resolver under test.
  group('resolveWall resolved cases', () {
    test('Asia/Kolkata wall resolves with +05:30 offset', () {
      // 2026-06-15T14:30 at UTC+05:30 -> 14:30 - 5:30 = 09:00Z same day.
      final result = resolveWall(ianaTz: 'Asia/Kolkata', wallIso: '2026-06-15T14:30');
      final Resolved(:utcMs, :offsetMin, :tzdataVersion) = result as Resolved;
      expect(utcMs, DateTime.utc(2026, 6, 15, 9).millisecondsSinceEpoch);
      expect(offsetMin, 330);
      expect(tzdataVersion, bundledTzdataVersion);
    });

    test('explicit bundled tzdataVersion is accepted and stamped', () {
      final result = resolveWall(
        ianaTz: 'Asia/Kolkata',
        wallIso: '2026-06-15T14:30',
        tzdataVersion: bundledTzdataVersion,
      );
      expect((result as Resolved).tzdataVersion, bundledTzdataVersion);
    });

    test('UTC zone resolves with zero offset', () {
      final result = resolveWall(ianaTz: 'UTC', wallIso: '2026-06-15T14:30');
      final Resolved(:utcMs, :offsetMin) = result as Resolved;
      expect(utcMs, DateTime.utc(2026, 6, 15, 14, 30).millisecondsSinceEpoch);
      expect(offsetMin, 0);
    });

    test('Chatham summer time uses +13:45 (non-hour offset)', () {
      // Mid-January is NZ daylight time: Pacific/Chatham is UTC+13:45, so
      // 12:00 local - 13:45 = 22:15Z on the previous day.
      final result = resolveWall(ianaTz: 'Pacific/Chatham', wallIso: '2026-01-15T12:00');
      final Resolved(:utcMs, :offsetMin) = result as Resolved;
      expect(utcMs, DateTime.utc(2026, 1, 14, 22, 15).millisecondsSinceEpoch);
      expect(offsetMin, 825);
    });

    test('Chatham winter time uses +12:45 (non-hour offset)', () {
      // Mid-July is NZ standard time: UTC+12:45, so 12:00 - 12:45 = 23:15Z
      // on the previous day.
      final result = resolveWall(ianaTz: 'Pacific/Chatham', wallIso: '2026-07-15T12:00');
      final Resolved(:utcMs, :offsetMin) = result as Resolved;
      expect(utcMs, DateTime.utc(2026, 7, 14, 23, 15).millisecondsSinceEpoch);
      expect(offsetMin, 765);
    });

    test('historical Kolkata wartime offset +06:30 in 1944', () {
      // India observed UTC+06:30 during 1942-45: 12:00 - 6:30 = 05:30Z.
      final result = resolveWall(ianaTz: 'Asia/Kolkata', wallIso: '1944-01-15T12:00');
      final Resolved(:utcMs, :offsetMin) = result as Resolved;
      expect(utcMs, DateTime.utc(1944, 1, 15, 5, 30).millisecondsSinceEpoch);
      expect(offsetMin, 390);
    });

    test('day after Apia skipped 2011-12-30 resolves at +14:00', () {
      // Samoa jumped from UTC-10 to UTC+14 at local midnight ending
      // 2011-12-29: 2011-12-31T12:00 - 14:00 = 2011-12-30T22:00Z.
      final result = resolveWall(ianaTz: 'Pacific/Apia', wallIso: '2011-12-31T12:00');
      final Resolved(:utcMs, :offsetMin) = result as Resolved;
      expect(utcMs, DateTime.utc(2011, 12, 30, 22).millisecondsSinceEpoch);
      expect(offsetMin, 840);
    });

    test('leap day 2024-02-29 is a valid wall time', () {
      // 10:00 at UTC+05:30 -> 04:30Z.
      final result = resolveWall(ianaTz: 'Asia/Kolkata', wallIso: '2024-02-29T10:00');
      final Resolved(:utcMs, :offsetMin) = result as Resolved;
      expect(utcMs, DateTime.utc(2024, 2, 29, 4, 30).millisecondsSinceEpoch);
      expect(offsetMin, 330);
    });
  });

  group('resolveWall DST gaps (NonexistentTime)', () {
    test('America/New_York spring-forward 2026-03-08T02:30 does not exist', () {
      // US DST 2026 starts Sun Mar 8: 02:00 EST -> 03:00 EDT, so 02:30 is
      // skipped entirely.
      final result = resolveWall(ianaTz: 'America/New_York', wallIso: '2026-03-08T02:30');
      final NonexistentTime(:ianaTz, :wallIso) = result as NonexistentTime;
      expect(ianaTz, 'America/New_York');
      expect(wallIso, '2026-03-08T02:30');
    });

    test('Pacific/Chatham spring-forward 2026-09-27T03:00 does not exist', () {
      // NZ DST 2026 starts Sun Sep 27: 02:45 NZST (+12:45) -> 03:45 NZDT
      // (+13:45), so 03:00 falls in the gap.
      final result = resolveWall(ianaTz: 'Pacific/Chatham', wallIso: '2026-09-27T03:00');
      expect(result, isA<NonexistentTime>());
    });

    test('Pacific/Apia skipped the whole of 2011-12-30', () {
      final result = resolveWall(ianaTz: 'Pacific/Apia', wallIso: '2011-12-30T12:00');
      expect(result, isA<NonexistentTime>());
    });
  });

  group('resolveWall DST overlaps (AmbiguousTime)', () {
    test('America/New_York fall-back 2026-11-01T01:30 occurs twice', () {
      // US DST 2026 ends Sun Nov 1: 02:00 EDT -> 01:00 EST. Wall 01:30 first
      // happens at UTC-04:00 (05:30Z), then again at UTC-05:00 (06:30Z).
      final result = resolveWall(ianaTz: 'America/New_York', wallIso: '2026-11-01T01:30');
      final AmbiguousTime(:candidatesUtcMs) = result as AmbiguousTime;
      expect(candidatesUtcMs, [
        DateTime.utc(2026, 11, 1, 5, 30).millisecondsSinceEpoch,
        DateTime.utc(2026, 11, 1, 6, 30).millisecondsSinceEpoch,
      ]);
    });

    test('Pacific/Chatham fall-back 2026-04-05T03:00 occurs twice', () {
      // NZ DST 2026 ends Sun Apr 5: 03:45 NZDT (+13:45) -> 02:45 NZST
      // (+12:45). Wall 03:00 first happens at +13:45 (2026-04-04T13:15Z),
      // then again at +12:45 (2026-04-04T14:15Z).
      final result = resolveWall(ianaTz: 'Pacific/Chatham', wallIso: '2026-04-05T03:00');
      final AmbiguousTime(:candidatesUtcMs) = result as AmbiguousTime;
      expect(candidatesUtcMs, [
        DateTime.utc(2026, 4, 4, 13, 15).millisecondsSinceEpoch,
        DateTime.utc(2026, 4, 4, 14, 15).millisecondsSinceEpoch,
      ]);
    });

    test('ambiguous candidates are sorted ascending and unmodifiable', () {
      final result = resolveWall(ianaTz: 'America/New_York', wallIso: '2026-11-01T01:30');
      final candidates = (result as AmbiguousTime).candidatesUtcMs;
      expect(candidates, [...candidates]..sort());
      expect(() => candidates.add(0), throwsUnsupportedError);
    });
  });

  group('resolveWall malformed wall input (typed InvalidTime, no crash)', () {
    const cases = <(String, WallTimeError)>[
      ('', WallTimeError.malformedFormat),
      ('2026-06-15 14:30', WallTimeError.malformedFormat),
      ('2026-6-15T14:30', WallTimeError.malformedFormat),
      ('2026-06-15T14:30:00', WallTimeError.malformedFormat),
      ('2026-06-15T1430', WallTimeError.malformedFormat),
      ('not-a-date', WallTimeError.malformedFormat),
      ('2026-13-15T14:30', WallTimeError.invalidDate),
      ('2026-02-30T10:00', WallTimeError.invalidDate),
      ('2026-06-31T10:00', WallTimeError.invalidDate),
      ('2026-02-29T10:00', WallTimeError.invalidDate), // 2026 is not a leap year
      ('2026-06-15T24:00', WallTimeError.invalidTimeOfDay),
      ('2026-06-15T14:60', WallTimeError.invalidTimeOfDay),
    ];

    for (final (wallIso, error) in cases) {
      test('"$wallIso" -> $error', () {
        final result = resolveWall(ianaTz: 'Asia/Kolkata', wallIso: wallIso);
        expect(result, isA<InvalidTime>());
        expect((result as InvalidTime).error, error);
      });
    }
  });

  group('resolveWall invalid zone / version (typed InvalidTime, no crash)', () {
    test('unknown IANA zone', () {
      final result = resolveWall(ianaTz: 'Mars/Olympus_Mons', wallIso: '2026-06-15T14:30');
      expect(result, isA<InvalidTime>());
      expect((result as InvalidTime).error, WallTimeError.unknownTimezone);
    });

    test('non-bundled tzdataVersion is rejected', () {
      final result = resolveWall(
        ianaTz: 'Asia/Kolkata',
        wallIso: '2026-06-15T14:30',
        tzdataVersion: '1999a',
      );
      expect(result, isA<InvalidTime>());
      expect((result as InvalidTime).error, WallTimeError.tzdataVersionMismatch);
    });
  });

  test('parseWallTimelineMs exposes the wall-as-UTC timeline value', () {
    expect(
      parseWallTimelineMs('2026-06-15T14:30'),
      DateTime.utc(2026, 6, 15, 14, 30).millisecondsSinceEpoch,
    );
    expect(parseWallTimelineMs('garbage'), isNull);
  });

  test('sealed result is exhausted without a default branch', () {
    String kind(TzResolution r) => switch (r) {
      Resolved() => 'resolved',
      NonexistentTime() => 'nonexistent',
      AmbiguousTime() => 'ambiguous',
      InvalidTime() => 'invalid',
    };
    expect(kind(resolveWall(ianaTz: 'Asia/Kolkata', wallIso: '2026-06-15T14:30')), 'resolved');
    expect(
      kind(resolveWall(ianaTz: 'America/New_York', wallIso: '2026-03-08T02:30')),
      'nonexistent',
    );
    expect(kind(resolveWall(ianaTz: 'America/New_York', wallIso: '2026-11-01T01:30')), 'ambiguous');
    expect(kind(resolveWall(ianaTz: 'Asia/Kolkata', wallIso: 'junk')), 'invalid');
  });

  test('availableIanaTimezones returns sorted, unmodifiable bundled zones', () {
    final zones = availableIanaTimezones();
    expect(zones, containsAll(<String>['Asia/Kolkata', 'America/Los_Angeles', 'UTC']));
    expect(zones, [...zones]..sort());
    expect(() => zones.add('Mars/Olympus_Mons'), throwsUnsupportedError);
    expect(identical(zones, availableIanaTimezones()), isTrue);
  });
}
