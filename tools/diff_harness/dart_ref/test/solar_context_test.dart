import 'package:circadian_engine_dart_ref/circadian_engine.dart';
import 'package:test/test.dart';

int _utcMs(int year, int month, int day, [int hour = 0, int minute = 0]) =>
    DateTime.utc(year, month, day, hour, minute).millisecondsSinceEpoch;

FlightLegUtc _leg(DateTime depUtc, DateTime arrUtc) => FlightLegUtc(
  originIata: 'LHR',
  destIata: 'JFK',
  depUtcMs: depUtc.millisecondsSinceEpoch,
  arrUtcMs: arrUtc.millisecondsSinceEpoch,
  depTzOffsetMin: 0,
  arrTzOffsetMin: 0,
  tzdataVersion: 'test-2026a',
);

void main() {
  group('solar elevation independent anchors', () {
    test('equator at March equinox noon is near 90 degrees', () {
      // Geometric noon altitude at the equator at equinox is ~90 deg
      // (declination ~0); tolerance covers the equation-of-time offset of
      // solar noon from 12:00 UTC at lon 0 on 2026-03-20 (~88 deg).
      final elev = solarElevationDeg(latDeg: 0, lonDeg: 0, utcMs: _utcMs(2026, 3, 20, 12));
      expect(elev, inInclusiveRange(85, 90));
    });

    test('London solstice noon altitudes match published values', () {
      // London (51.5 N): noon altitude ~61.9 deg at June solstice and
      // ~15 deg at December solstice (90 - lat +/- 23.44 deg declination).
      const lat = 51.5074;
      const lon = -0.1278;
      final june = solarElevationDeg(latDeg: lat, lonDeg: lon, utcMs: _utcMs(2026, 6, 21, 12));
      expect(june, closeTo(61.9, 1.5));
      final december = solarElevationDeg(latDeg: lat, lonDeg: lon, utcMs: _utcMs(2026, 12, 21, 12));
      expect(december, closeTo(15.0, 1.5));
    });

    test('Tromso June solstice: noon 43.8 deg and sun above horizon at local midnight', () {
      // Tromso (69.65 N, 18.96 E): published maximum solar altitude on
      // 21 June is 43.8 deg at solar noon (~10:45 UTC); midnight sun keeps
      // geometric elevation > 0 through local midnight (22:00 UTC, minimum
      // ~3.1 deg = lat + declination - 90).
      const lat = 69.6492;
      const lon = 18.9553;
      final noon = solarElevationDeg(latDeg: lat, lonDeg: lon, utcMs: _utcMs(2026, 6, 21, 10, 45));
      expect(noon, closeTo(43.8, 1.5));
      final midnight = solarElevationDeg(latDeg: lat, lonDeg: lon, utcMs: _utcMs(2026, 6, 20, 22));
      expect(midnight.isFinite, isTrue);
      expect(midnight, greaterThan(0));
      expect(midnight, inInclusiveRange(1, 6));
    });

    test('Tromso December solstice polar night: noon elevation below zero', () {
      // Polar night: maximum elevation = 90 - lat - 23.44 ~ -3.1 deg.
      final noon = solarElevationDeg(
        latDeg: 69.6492,
        lonDeg: 18.9553,
        utcMs: _utcMs(2026, 12, 21, 12),
      );
      expect(noon.isFinite, isTrue);
      expect(noon, lessThan(0));
      expect(noon, closeTo(-3.1, 2));
    });

    test('Reykjavik December solstice: brief daylight around solar noon', () {
      // Reykjavik (64.15 N, -21.94): published solstice sunrise ~11:22 and
      // sunset ~15:29 GMT; solar-meridian altitude ~2.4 deg
      // (90 - 64.15 - 23.44). Geometric centre elevation at almanac
      // sunrise is ~-0.83 deg (refraction + semidiameter convention).
      const lat = 64.1466;
      const lon = -21.9426;
      final meridian = solarElevationDeg(
        latDeg: lat,
        lonDeg: lon,
        utcMs: _utcMs(2026, 12, 21, 13, 25),
      );
      expect(meridian, closeTo(2.4, 1.5));
      final sunrise = solarElevationDeg(
        latDeg: lat,
        lonDeg: lon,
        utcMs: _utcMs(2026, 12, 21, 11, 22),
      );
      expect(sunrise, inInclusiveRange(-2.5, 0.5));
    });

    test('Reykjavik June solstice: high noon sun, geometric dip just below 0 at midnight', () {
      // Noon altitude 90 - 64.15 + 23.44 ~ 49.3 deg; minimum altitude
      // 64.15 + 23.44 - 90 ~ -2.4 deg (bright twilight, no midnight sun).
      const lat = 64.1466;
      const lon = -21.9426;
      final noon = solarElevationDeg(latDeg: lat, lonDeg: lon, utcMs: _utcMs(2026, 6, 21, 13, 30));
      expect(noon, closeTo(49.3, 1.5));
      final midnight = solarElevationDeg(
        latDeg: lat,
        lonDeg: lon,
        utcMs: _utcMs(2026, 6, 21, 1, 30),
      );
      expect(midnight, lessThan(0));
      expect(midnight, closeTo(-2.4, 1.5));
    });

    test('poles see the declination itself all day long', () {
      final northJune = solarElevationDeg(latDeg: 90, lonDeg: 0, utcMs: _utcMs(2026, 6, 21, 12));
      final northDec = solarElevationDeg(latDeg: 90, lonDeg: 45, utcMs: _utcMs(2026, 12, 21));
      final southJune = solarElevationDeg(latDeg: -90, lonDeg: 0, utcMs: _utcMs(2026, 6, 21, 12));
      final southDec = solarElevationDeg(latDeg: -90, lonDeg: 0, utcMs: _utcMs(2026, 12, 21, 12));
      expect(northJune, closeTo(23.44, 1));
      expect(northDec, closeTo(-23.44, 1));
      expect(southJune, closeTo(-23.44, 1));
      expect(southDec, closeTo(23.44, 1));
    });

    test('equator December solstice noon altitude is 90 - 23.44', () {
      final elev = solarElevationDeg(latDeg: 0, lonDeg: 0, utcMs: _utcMs(2026, 12, 21, 12));
      expect(elev, closeTo(66.56, 1.5));
    });

    test('equation of time shifts solar noon at EoT extrema (Feb 11 / Nov 3)', () {
      // Published NOAA equation-of-time extrema: about -14.23 min on
      // Feb 11 and +16.49 min on Nov 3. At lon 0 the apparent solar noon
      // therefore falls at ~12:14 UTC on Feb 11 and ~11:44 UTC on Nov 3,
      // not at 12:00. The scan finds each day's elevation maximum at the
      // equator (declination only scales the peak, it does not move it).
      int solarNoonMinute(int month, int day) {
        var bestMinute = -1;
        var bestElevation = -double.infinity;
        for (var minute = 0; minute < 1440; minute++) {
          final elev = solarElevationDeg(
            latDeg: 0,
            lonDeg: 0,
            utcMs: _utcMs(2026, month, day) + minute * 60000,
          );
          if (elev > bestElevation) {
            bestElevation = elev;
            bestMinute = minute;
          }
        }
        return bestMinute;
      }

      expect(solarNoonMinute(2, 11), closeTo(720 + 14.23, 2));
      expect(solarNoonMinute(11, 3), closeTo(720 - 16.49, 2));
    });

    test('antimeridian longitudes -180 and 180 agree', () {
      final west = solarElevationDeg(latDeg: 10, lonDeg: -180, utcMs: _utcMs(2026, 9, 23, 3, 30));
      final east = solarElevationDeg(latDeg: 10, lonDeg: 180, utcMs: _utcMs(2026, 9, 23, 3, 30));
      expect(west, closeTo(east, 1e-6));
    });
  });

  group('solar elevation robustness', () {
    test('NaN-free finite sweep over lat/lon/date/time grid', () {
      final failures = <String>[];
      var count = 0;
      final instants = <int>[
        for (final month in [1, 3, 6, 9, 12])
          for (final hour in [0, 6, 12, 18]) _utcMs(2026, month, 21, hour),
      ];
      for (var lat = -90.0; lat <= 90.0; lat += 15) {
        for (var lon = -180.0; lon <= 180.0; lon += 30) {
          for (final utcMs in instants) {
            count++;
            final elev = solarElevationDeg(latDeg: lat, lonDeg: lon, utcMs: utcMs);
            if (!elev.isFinite || elev < -90 || elev > 90) {
              failures.add('lat=$lat lon=$lon utcMs=$utcMs -> $elev');
            }
          }
        }
      }
      expect(count, greaterThan(3000));
      expect(failures, isEmpty, reason: failures.join('\n'));
    });

    test('rejects out-of-range and non-finite coordinates', () {
      final t = _utcMs(2026, 6, 21, 12);
      expect(() => solarElevationDeg(latDeg: 90.1, lonDeg: 0, utcMs: t), throwsArgumentError);
      expect(() => solarElevationDeg(latDeg: -90.1, lonDeg: 0, utcMs: t), throwsArgumentError);
      expect(() => solarElevationDeg(latDeg: 0, lonDeg: 180.1, utcMs: t), throwsArgumentError);
      expect(() => solarElevationDeg(latDeg: 0, lonDeg: -180.1, utcMs: t), throwsArgumentError);
      expect(() => solarElevationDeg(latDeg: double.nan, lonDeg: 0, utcMs: t), throwsArgumentError);
      expect(
        () => solarElevationDeg(latDeg: 0, lonDeg: double.infinity, utcMs: t),
        throwsArgumentError,
      );
    });
  });

  group('context mask window boundaries', () {
    // 8-hour daytime leg over London in June: ground slots outside the
    // transit windows are GROUND_DAY, which pins the window edges.
    final dep = DateTime.utc(2026, 6, 21, 10);
    final arr = DateTime.utc(2026, 6, 21, 18);
    final leg = _leg(dep, arr);

    ContextEnv at(int minutesFromDep) => ContextMask.forSlot(
      slotUtc: dep.add(Duration(minutes: minutesFromDep)),
      legs: [leg],
      lat: 51.5074,
      lon: -0.1278,
    );

    test('pre-departure transit window is [dep-120m, dep)', () {
      expect(at(-121), ContextEnv.groundDay);
      expect(at(-120), ContextEnv.airportTransit);
      expect(at(-60), ContextEnv.airportTransit);
      expect(at(-1), ContextEnv.airportTransit);
    });

    test('takeoff window is [dep, dep+30m), then IN_FLIGHT', () {
      expect(at(0), ContextEnv.takeoffLanding);
      expect(at(29), ContextEnv.takeoffLanding);
      expect(at(30), ContextEnv.inFlight);
      expect(at(240), ContextEnv.inFlight);
    });

    test('landing window is [arr-30m, arr), then post-arrival transit', () {
      expect(at(449), ContextEnv.inFlight);
      expect(at(450), ContextEnv.takeoffLanding);
      expect(at(479), ContextEnv.takeoffLanding);
      expect(at(480), ContextEnv.airportTransit);
      expect(at(539), ContextEnv.airportTransit);
      expect(at(540), ContextEnv.groundDay);
    });

    test('short flight: takeoff/landing windows overlap, never IN_FLIGHT', () {
      final shortDep = DateTime.utc(2026, 6, 21, 10);
      final shortLeg = _leg(shortDep, shortDep.add(const Duration(minutes: 50)));
      ContextEnv shortAt(int m) => ContextMask.forSlot(
        slotUtc: shortDep.add(Duration(minutes: m)),
        legs: [shortLeg],
        lat: 51.5074,
        lon: -0.1278,
      );
      expect(shortAt(0), ContextEnv.takeoffLanding);
      expect(shortAt(25), ContextEnv.takeoffLanding);
      expect(shortAt(30), ContextEnv.takeoffLanding);
      expect(shortAt(49), ContextEnv.takeoffLanding);
      expect(shortAt(50), ContextEnv.airportTransit);
    });

    test('second leg windows apply; aircraft phase wins over other-leg transit', () {
      final leg2 = _leg(DateTime.utc(2026, 6, 21, 19), DateTime.utc(2026, 6, 22, 3));
      ContextEnv at2(DateTime t) =>
          ContextMask.forSlot(slotUtc: t, legs: [leg, leg2], lat: 51.5074, lon: -0.1278);
      // 17:45Z is inside leg 2's pre-departure transit window (from 17:00Z)
      // but leg 1 is still landing; the aircraft phase wins until arrival.
      expect(at2(DateTime.utc(2026, 6, 21, 17, 45)), ContextEnv.takeoffLanding);
      expect(at2(DateTime.utc(2026, 6, 21, 18, 30)), ContextEnv.airportTransit);
      expect(at2(DateTime.utc(2026, 6, 21, 19, 30)), ContextEnv.inFlight);
    });

    test('overlapping legs: TAKEOFF_LANDING beats IN_FLIGHT in both leg orders', () {
      // Physically impossible overlap constructed only to pin precedence:
      // at 13:15 leg B is in its takeoff window while leg A is in flight.
      final legA = _leg(DateTime.utc(2026, 6, 21, 10), DateTime.utc(2026, 6, 21, 18));
      final legB = _leg(DateTime.utc(2026, 6, 21, 13), DateTime.utc(2026, 6, 21, 21));
      final slot = DateTime.utc(2026, 6, 21, 13, 15);
      for (final legs in [
        [legA, legB],
        [legB, legA],
      ]) {
        expect(
          ContextMask.forSlot(slotUtc: slot, legs: legs, lat: 51.5074, lon: -0.1278),
          ContextEnv.takeoffLanding,
        );
      }
    });

    test('classification uses the absolute instant, not the DateTime zone', () {
      final local = DateTime.fromMillisecondsSinceEpoch(
        dep.add(const Duration(minutes: -60)).millisecondsSinceEpoch,
      );
      expect(local.isUtc, isFalse);
      expect(
        ContextMask.forSlot(slotUtc: local, legs: [leg], lat: 51.5074, lon: -0.1278),
        ContextEnv.airportTransit,
      );
    });

    test('rejects invalid coordinates even inside a flight window', () {
      expect(
        () => ContextMask.forSlot(
          slotUtc: dep.add(const Duration(hours: 2)),
          legs: const [],
          lat: 91,
          lon: 0,
        ),
        throwsArgumentError,
      );
      expect(
        () => ContextMask.forSlot(slotUtc: dep, legs: const [], lat: 0, lon: 180.1),
        throwsArgumentError,
      );
      expect(
        () => ContextMask.forSlot(slotUtc: dep, legs: const [], lat: double.nan, lon: 0),
        throwsArgumentError,
      );
    });
  });

  group('context mask ground day/night', () {
    ContextEnv groundAt(int utcMs, double lat, double lon) => ContextMask.forSlot(
      slotUtc: DateTime.fromMillisecondsSinceEpoch(utcMs, isUtc: true),
      legs: const [],
      lat: lat,
      lon: lon,
    );

    test('Tromso local midnight in June is GROUND_DAY (midnight sun)', () {
      expect(groundAt(_utcMs(2026, 6, 20, 22), 69.6492, 18.9553), ContextEnv.groundDay);
    });

    test('Tromso December noon is GROUND_NIGHT (polar night)', () {
      expect(groundAt(_utcMs(2026, 12, 21, 12), 69.6492, 18.9553), ContextEnv.groundNight);
    });

    test('London summer noon day / winter midnight night', () {
      expect(groundAt(_utcMs(2026, 6, 21, 12), 51.5074, -0.1278), ContextEnv.groundDay);
      expect(groundAt(_utcMs(2026, 12, 21), 51.5074, -0.1278), ContextEnv.groundNight);
    });
  });

  group('context lux bounds and forbid sets (spec 2.4)', () {
    test('GROUND_DAY: min 5 lux, max is clamp(10000*sin(elev), 500, 10000)', () {
      final high = ContextMask.luxBounds(ContextEnv.groundDay, elevationDeg: 90);
      expect(high.minLux, 5);
      expect(high.maxLux, closeTo(10000, 1e-6));

      final mid = ContextMask.luxBounds(ContextEnv.groundDay, elevationDeg: 30);
      expect(mid.minLux, 5);
      expect(mid.maxLux, closeTo(5000, 1e-6));

      final low = ContextMask.luxBounds(ContextEnv.groundDay, elevationDeg: 10);
      expect(low.maxLux, closeTo(1736.48, 0.01));

      // Just above the horizon the 500 lux floor binds.
      final horizon = ContextMask.luxBounds(ContextEnv.groundDay, elevationDeg: 1);
      expect(horizon.maxLux, 500);
      expect(horizon.avoidLightFloorLux, 0);
    });

    test('GROUND_NIGHT: [0, 500] lux', () {
      final bounds = ContextMask.luxBounds(ContextEnv.groundNight, elevationDeg: -20);
      expect(bounds.minLux, 0);
      expect(bounds.maxLux, 500);
      expect(bounds.avoidLightFloorLux, 0);
    });

    test('AIRPORT_TRANSIT: avoid-light floor 50 lux, no general cap', () {
      final bounds = ContextMask.luxBounds(ContextEnv.airportTransit);
      expect(bounds.avoidLightFloorLux, 50);
      expect(bounds.minLux, 0);
      expect(bounds.maxLux, 10000);
    });

    test('IN_FLIGHT and TAKEOFF_LANDING: cabin cap 300 lux', () {
      for (final env in [ContextEnv.inFlight, ContextEnv.takeoffLanding]) {
        final bounds = ContextMask.luxBounds(env);
        expect(bounds.minLux, 0, reason: '$env');
        expect(bounds.maxLux, 300, reason: '$env');
        expect(bounds.avoidLightFloorLux, 0, reason: '$env');
      }
    });

    test('sleep and melatonin are forbidden exactly in transit + takeoff/landing', () {
      expect(ContextMask.sleepForbiddenContexts, {
        ContextEnv.airportTransit,
        ContextEnv.takeoffLanding,
      });
      expect(ContextMask.melatoninForbiddenContexts, {
        ContextEnv.airportTransit,
        ContextEnv.takeoffLanding,
      });
      for (final env in ContextEnv.values) {
        final forbidden = env == ContextEnv.airportTransit || env == ContextEnv.takeoffLanding;
        expect(ContextMask.sleepForbidden(env), forbidden, reason: '$env sleep');
        expect(ContextMask.melatoninForbidden(env), forbidden, reason: '$env melatonin');
      }
    });

    test('luxBounds rejects a non-finite elevation', () {
      expect(
        () => ContextMask.luxBounds(ContextEnv.groundDay, elevationDeg: double.nan),
        throwsArgumentError,
      );
      expect(
        () => ContextMask.luxBounds(ContextEnv.groundDay, elevationDeg: double.infinity),
        throwsArgumentError,
      );
    });
  });
}
