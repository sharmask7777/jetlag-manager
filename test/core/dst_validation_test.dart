import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/core/time/dst_validation.dart';
import 'package:jetlag_manager/core/time/tz_resolver.dart';

void main() {
  // Expected UTC instants are derived by hand from the stated IANA offsets
  // via plain UTC arithmetic (see comments), never via the resolver itself.
  int utc(int y, int mo, int d, [int h = 0, int mi = 0]) =>
      DateTime.utc(y, mo, d, h, mi).millisecondsSinceEpoch;

  LegValidationResult leg({
    String depIanaTz = 'America/New_York',
    String depWall = '2026-06-01T08:00',
    String arrIanaTz = 'Europe/London',
    String arrWall = '2026-06-01T20:00',
    int? depChoice,
    int? arrChoice,
    String? tzdataVersion,
  }) => validateLeg(
    originIata: 'JFK',
    destIata: 'LHR',
    depIanaTz: depIanaTz,
    depLocalWall: depWall,
    arrIanaTz: arrIanaTz,
    arrLocalWall: arrWall,
    depAmbiguousChoiceUtcMs: depChoice,
    arrAmbiguousChoiceUtcMs: arrChoice,
    tzdataVersion: tzdataVersion,
  );

  Invalid invalidOf(LegValidationResult result) {
    expect(result, isA<Invalid>());
    return result as Invalid;
  }

  group('validateLeg valid legs', () {
    test('NY morning -> London evening in June is valid and dual-stored', () {
      // Dep 08:00 EDT (UTC-04:00) = 12:00Z; arr 20:00 BST (UTC+01:00) =
      // 19:00Z. Duration 7 h, within [20 min, 22 h].
      final result = leg();
      expect(result, isA<Valid>());
      final resolved = (result as Valid).leg;
      expect(resolved.originIata, 'JFK');
      expect(resolved.destIata, 'LHR');
      expect(resolved.depIanaTz, 'America/New_York');
      expect(resolved.arrIanaTz, 'Europe/London');
      expect(resolved.depWall, '2026-06-01T08:00');
      expect(resolved.arrWall, '2026-06-01T20:00');
      expect(resolved.depUtcMs, utc(2026, 6, 1, 12));
      expect(resolved.arrUtcMs, utc(2026, 6, 1, 19));
      expect(resolved.depTzOffsetMin, -240);
      expect(resolved.arrTzOffsetMin, 60);
      expect(resolved.tzdataVersion, bundledTzdataVersion);
      expect(resolved.durationH, 7);
    });

    test('exactly 20 minutes is valid (lower boundary)', () {
      // Both walls in New York (EDT): 08:00 -> 08:20 local = 20 min UTC.
      final result = leg(arrIanaTz: 'America/New_York', arrWall: '2026-06-01T08:20');
      expect(result, isA<Valid>());
      expect((result as Valid).leg.durationH, closeTo(20 / 60, 1e-9));
    });

    test('exactly 22 hours is valid (upper boundary)', () {
      // 2026-06-01T08:00 EDT -> 2026-06-02T06:00 EDT is exactly 22 h.
      final result = leg(arrIanaTz: 'America/New_York', arrWall: '2026-06-02T06:00');
      expect(result, isA<Valid>());
      expect((result as Valid).leg.durationH, 22);
    });
  });

  group('validateLeg FR-04 duration rules', () {
    test('10-minute flight is rejected as too short', () {
      final invalid = invalidOf(leg(arrIanaTz: 'America/New_York', arrWall: '2026-06-01T08:10'));
      expect(invalid.reason, LegInvalidReason.durationTooShort);
    });

    test('19-minute flight is rejected as too short', () {
      final invalid = invalidOf(leg(arrIanaTz: 'America/New_York', arrWall: '2026-06-01T08:19'));
      expect(invalid.reason, LegInvalidReason.durationTooShort);
    });

    test('23-hour flight is rejected as too long', () {
      // 2026-06-01T08:00 EDT -> 2026-06-02T07:00 EDT is 23 h.
      final invalid = invalidOf(leg(arrIanaTz: 'America/New_York', arrWall: '2026-06-02T07:00'));
      expect(invalid.reason, LegInvalidReason.durationTooLong);
    });

    test('22h01m flight is rejected as too long', () {
      final invalid = invalidOf(leg(arrIanaTz: 'America/New_York', arrWall: '2026-06-02T06:01'));
      expect(invalid.reason, LegInvalidReason.durationTooLong);
    });

    test('arrival before departure is rejected', () {
      final invalid = invalidOf(leg(arrIanaTz: 'America/New_York', arrWall: '2026-06-01T07:00'));
      expect(invalid.reason, LegInvalidReason.arrivalNotAfterDeparture);
    });

    test('arrival equal to departure is rejected', () {
      final invalid = invalidOf(leg(arrIanaTz: 'America/New_York', arrWall: '2026-06-01T08:00'));
      expect(invalid.reason, LegInvalidReason.arrivalNotAfterDeparture);
    });
  });

  group('validateLeg DST gap/overlap propagation', () {
    test('nonexistent departure wall is rejected with the resolution attached', () {
      final invalid = invalidOf(leg(depWall: '2026-03-08T02:30', arrWall: '2026-03-08T20:00'));
      expect(invalid.reason, LegInvalidReason.departureNonexistent);
      expect(invalid.offending, isA<NonexistentTime>());
    });

    test('nonexistent arrival wall is rejected with the resolution attached', () {
      // Arrive New York 2026-03-08T02:30 local — inside the spring-forward gap.
      final invalid = invalidOf(
        leg(
          depWall: '2026-03-07T08:00',
          arrIanaTz: 'America/New_York',
          arrWall: '2026-03-08T02:30',
        ),
      );
      expect(invalid.reason, LegInvalidReason.arrivalNonexistent);
      expect(invalid.offending, isA<NonexistentTime>());
    });

    test('ambiguous departure without a choice is rejected with both candidates', () {
      // 2026-11-01T01:30 NY: EDT occurrence 05:30Z, EST occurrence 06:30Z.
      final invalid = invalidOf(leg(depWall: '2026-11-01T01:30', arrWall: '2026-11-01T20:00'));
      expect(invalid.reason, LegInvalidReason.departureAmbiguous);
      final offending = invalid.offending! as AmbiguousTime;
      expect(offending.candidatesUtcMs, [utc(2026, 11, 1, 5, 30), utc(2026, 11, 1, 6, 30)]);
    });

    test('ambiguous departure with the EST choice resolves at UTC-05:00', () {
      final result = leg(
        depWall: '2026-11-01T01:30',
        depChoice: utc(2026, 11, 1, 6, 30),
        arrWall: '2026-11-01T20:00',
      );
      expect(result, isA<Valid>());
      final resolved = (result as Valid).leg;
      expect(resolved.depUtcMs, utc(2026, 11, 1, 6, 30));
      expect(resolved.depTzOffsetMin, -300);
    });

    test('ambiguous departure with the EDT choice resolves at UTC-04:00', () {
      final result = leg(
        depWall: '2026-11-01T01:30',
        depChoice: utc(2026, 11, 1, 5, 30),
        arrWall: '2026-11-01T20:00',
      );
      expect(result, isA<Valid>());
      final resolved = (result as Valid).leg;
      expect(resolved.depUtcMs, utc(2026, 11, 1, 5, 30));
      expect(resolved.depTzOffsetMin, -240);
    });

    test('a choice outside the candidates is rejected', () {
      final invalid = invalidOf(
        leg(
          depWall: '2026-11-01T01:30',
          depChoice: utc(2026, 11, 1, 7, 30),
          arrWall: '2026-11-01T20:00',
        ),
      );
      expect(invalid.reason, LegInvalidReason.departureAmbiguous);
    });

    test('ambiguous arrival without a choice is rejected', () {
      final invalid = invalidOf(
        leg(
          depWall: '2026-10-31T20:00',
          arrIanaTz: 'America/New_York',
          arrWall: '2026-11-01T01:30',
        ),
      );
      expect(invalid.reason, LegInvalidReason.arrivalAmbiguous);
      expect(invalid.offending, isA<AmbiguousTime>());
    });

    test('ambiguous arrival with the EDT choice resolves at UTC-04:00', () {
      // Dep London 2026-10-31T20:00 GMT (UTC+00:00 after Oct 25) = 20:00Z;
      // arr NY 01:30 EDT = 05:30Z -> 9.5 h flight.
      final result = leg(
        depIanaTz: 'Europe/London',
        depWall: '2026-10-31T20:00',
        arrIanaTz: 'America/New_York',
        arrWall: '2026-11-01T01:30',
        arrChoice: utc(2026, 11, 1, 5, 30),
      );
      expect(result, isA<Valid>());
      final resolved = (result as Valid).leg;
      expect(resolved.arrUtcMs, utc(2026, 11, 1, 5, 30));
      expect(resolved.arrTzOffsetMin, -240);
    });
  });

  group('validateLeg malformed / unknown input propagation', () {
    test('malformed departure wall maps to departureUnresolvable', () {
      final invalid = invalidOf(leg(depWall: '2026-03-08 02:30'));
      expect(invalid.reason, LegInvalidReason.departureUnresolvable);
      expect((invalid.offending! as InvalidTime).error, WallTimeError.malformedFormat);
    });

    test('unknown arrival zone maps to arrivalUnresolvable', () {
      final invalid = invalidOf(leg(arrIanaTz: 'Nowhere/Special'));
      expect(invalid.reason, LegInvalidReason.arrivalUnresolvable);
      expect((invalid.offending! as InvalidTime).error, WallTimeError.unknownTimezone);
    });

    test('tzdataVersion mismatch surfaces on the departure side', () {
      final invalid = invalidOf(leg(tzdataVersion: '1999a'));
      expect(invalid.reason, LegInvalidReason.departureUnresolvable);
      expect((invalid.offending! as InvalidTime).error, WallTimeError.tzdataVersionMismatch);
    });
  });

  test('duration constants match FR-04 (20 min / 22 h)', () {
    expect(minFlightDurationMs, 20 * Duration.millisecondsPerMinute);
    expect(maxFlightDurationMs, 22 * Duration.millisecondsPerHour);
  });
}
