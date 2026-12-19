import 'dart:convert';
import 'dart:io';

import 'package:circadian_engine_dart_ref/circadian_engine.dart';

void main() {
  final outDir = Directory('vectors');
  if (!outDir.existsSync()) {
    outDir.createSync(recursive: true);
  }

  final data = <String, dynamic>{
    'clinical_gates': _exportClinicalGates(),
    'sleep_policy': _exportSleepPolicy(),
    'trip_segments': _exportTripSegments(),
    'solar_ephemeris': _exportSolarEphemeris(),
    'context_mask': _exportContextMask(),
    'phase_estimator': _exportPhaseEstimator(),
  };

  final file = File('vectors/discrete.json');
  file.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(data));
  stdout.writeln('Wrote ${file.path}');
}

List<Map<String, dynamic>> _exportClinicalGates() {
  final results = <Map<String, dynamic>>[];
  const ages = [18, 35, 59, 60, 100];

  for (var mask = 0; mask < 128; mask++) {
    final screen = ClinicalScreen(
      lightPerception: (mask & 1) != 0,
      bipolarHistory: (mask & 2) != 0,
      retinalDisease: (mask & 4) != 0,
      photosensitizingMeds: (mask & 8) != 0,
      melatoninContraindications: (mask & 16) != 0,
      pregnantOrNursing: (mask & 32) != 0,
      caffeineSensitive: (mask & 64) != 0,
    );
    for (final age in ages) {
      for (final useMel in [false, true]) {
        final profile = ProfileSnapshot(
          ageYears: age,
          chronotype: Chronotype.intermediate,
          sex: Sex.male,
          sleepStartMin: 23 * 60,
          sleepEndMin: 7 * 60,
          useMelatonin: useMel,
          clinicalScreen: screen,
        );
        final res = evaluateClinicalGates(profile);
        results.add({
          'mask': mask,
          'ageYears': age,
          'useMelatonin': useMel,
          'photicEntrainmentEnabled': res.photicEntrainmentEnabled,
          'allowPhaseAdvanceLight': res.allowPhaseAdvanceLight,
          'effectiveUseMelatonin': res.effectiveUseMelatonin,
          'maxPrescribedLux': res.maxPrescribedLux,
          'dailyCaffeineCapMg': res.dailyCaffeineCapMg,
          'photicDurationMultiplier': res.photicDurationMultiplier,
          'warnings': res.warnings,
        });
      }
    }
  }
  return results;
}

Map<String, dynamic> _exportSleepPolicy() {
  const windows = [
    [23 * 60, 7 * 60], // 23:00-07:00
    [2 * 60, 2 * 60], // 02:00-02:00
    [0, 4 * 60], // 00:00-04:00
    [0, 12 * 60], // 00:00-12:00
    [22 * 60, 6 * 60], // 22:00-06:00
    [1 * 60, 9 * 60], // 01:00-09:00
    [23 * 60 + 30, 6 * 60 + 30], // 23:30-06:30
    [0, 0], // 00:00-00:00
    [-10, 420], // invalid
    [1440, 420], // invalid
  ];

  final windowCases = <Map<String, dynamic>>[];
  for (final w in windows) {
    final s = w[0];
    final e = w[1];
    final valid = isValidSleepWindow(s, e);
    final dur = valid ? habitualSleepDurationMin(s, e) : null;
    Map<String, dynamic>? budget;
    if (valid && dur != null && dur >= 240 && dur <= 720) {
      final b = sleepBudgetForWindow(sleepStartMin: s, sleepEndMin: e);
      budget = {
        'targetSleepMin': b.targetSleepMin,
        'maxContinuousSleepSlots': b.maxContinuousSleepSlots,
        'maxRolling24hSleepSlots': b.maxRolling24hSleepSlots,
      };
    }
    windowCases.add({
      'sleepStartMin': s,
      'sleepEndMin': e,
      'isValid': valid,
      'durationMin': dur,
      'budget': budget,
    });
  }

  final oppCases = <Map<String, dynamic>>[];
  final baseMs = DateTime.utc(2026, 6, 15, 0, 0).millisecondsSinceEpoch;
  for (final hour in [-3, 0, 3, 7, 12, 22, 23, 25]) {
    for (final homeOff in [-480, 0, 330, 540]) {
      for (final deltaH in [-8.0, 0.0, 5.5]) {
        final slotMidMs = baseMs + hour * 3600000 + 1800000;
        final inOpp = isInSleepOpportunity(
          slotMidMs: slotMidMs,
          homeOffsetMin: homeOff,
          sleepStartMin: 23 * 60,
          targetSleepMin: 480,
          targetDeltaH: deltaH,
        );
        oppCases.add({
          'slotMidMs': slotMidMs,
          'homeOffsetMin': homeOff,
          'sleepStartMin': 23 * 60,
          'targetSleepMin': 480,
          'targetDeltaH': deltaH,
          'inOpportunity': inOpp,
        });
      }
    }
  }

  return {
    'windows': windowCases,
    'opportunities': oppCases,
  };
}

Map<String, dynamic> _exportTripSegments() {
  final t0 = DateTime.utc(2026, 6, 10, 10, 0).millisecondsSinceEpoch;
  const h = 3600000;

  FlightLegUtc leg(int depH, int arrH, int depOff, int arrOff) => FlightLegUtc(
        originIata: 'AAA',
        destIata: 'BBB',
        depUtcMs: t0 + depH * h,
        arrUtcMs: t0 + arrH * h,
        depTzOffsetMin: depOff,
        arrTzOffsetMin: arrOff,
        tzdataVersion: '2026a',
      );

  final oneWay = [leg(0, 8, -300, 60)];

  final roundTripQuick = [
    leg(0, 7, -300, 60),
    leg(30, 38, 60, -300),
  ];

  final multiStopRoundTrip = [
    leg(0, 6, -480, -300),
    leg(10, 17, -300, 60),
    leg(100, 108, 60, -300),
    leg(112, 118, -300, -480),
  ];

  final trips = [
    {'name': 'one_way', 'legs': oneWay},
    {'name': 'round_trip_quick', 'legs': roundTripQuick},
    {'name': 'multi_stop_round_trip', 'legs': multiStopRoundTrip},
  ];

  final tripCases = <Map<String, dynamic>>[];
  for (final t in trips) {
    final legs = t['legs']! as List<FlightLegUtc>;
    final segs = splitTripSegments(legs);
    final turnaround = describeTurnaround(legs);
    final quick = isQuickTurnaroundCandidate(legs);
    tripCases.add({
      'name': t['name'],
      'legs': legs
          .map((l) => {
                'depUtcMs': l.depUtcMs,
                'arrUtcMs': l.arrUtcMs,
                'depTzOffsetMin': l.depTzOffsetMin,
                'arrTzOffsetMin': l.arrTzOffsetMin,
              })
          .toList(),
      'segments': segs
          .map((s) => {
                'index': s.index,
                'type': s.type.name,
                'legCount': s.legs.length,
                'firstDepartureMs': s.firstDepartureMs,
                'lastArrivalMs': s.lastArrivalMs,
              })
          .toList(),
      'turnaround': turnaround == null
          ? null
          : {
              'homeOffsetMin': turnaround.homeOffsetMin,
              'destinationOffsetMin': turnaround.destinationOffsetMin,
              'destinationDeltaPhi': turnaround.destinationDeltaPhi,
              'outboundArrivalMs': turnaround.outboundArrivalMs,
              'returnDepartureMs': turnaround.returnDepartureMs,
              'finalArrivalMs': turnaround.finalArrivalMs,
              'stayMs': turnaround.stayMs,
            },
      'isQuickTurnaroundCandidate': quick,
    });
  }

  final deltaPhiCases = <Map<String, dynamic>>[];
  for (final home in [-480, -300, 0, 330, 540, 720]) {
    for (final dest in [-480, -300, 0, 330, 540, 720]) {
      final d = shortestShiftDeltaPhi(home, dest);
      final strat = shiftStrategyForDeltaPhi(d);
      deltaPhiCases.add({
        'homeOffsetMin': home,
        'destOffsetMin': dest,
        'deltaPhi': d,
        'strategy': strat.name,
      });
    }
  }

  final shiftCases = <Map<String, dynamic>>[];
  for (final dtH in [-24, 0, 12, 24, 48, 72]) {
    final tMs = t0 + dtH * h;
    shiftCases.add({
      'tMs': tMs,
      'startMs': t0,
      'departureMs': t0 + 48 * h,
      'allowedShiftH': cumulativeAllowedShiftH(
        tMs: tMs,
        startMs: t0,
        departureMs: t0 + 48 * h,
      ),
    });
  }

  return {
    'trips': tripCases,
    'deltaPhi': deltaPhiCases,
    'cumulativeAllowedShiftH': shiftCases,
  };
}

List<Map<String, dynamic>> _exportSolarEphemeris() {
  const lats = [-90.0, -89.5, -70.0, -33.87, 0.0, 37.77, 70.0, 89.5, 90.0];
  const lons = [-122.42, 0.0, 139.69];
  final times = [
    DateTime.utc(2026, 3, 20, 12, 0).millisecondsSinceEpoch,
    DateTime.utc(2026, 6, 21, 0, 0).millisecondsSinceEpoch,
    DateTime.utc(2026, 12, 21, 18, 0).millisecondsSinceEpoch,
  ];

  final cases = <Map<String, dynamic>>[];
  for (final lat in lats) {
    for (final lon in lons) {
      for (final utcMs in times) {
        cases.add({
          'latDeg': lat,
          'lonDeg': lon,
          'utcMs': utcMs,
          'elevationDeg': solarElevationDeg(
            latDeg: lat,
            lonDeg: lon,
            utcMs: utcMs,
          ),
        });
      }
    }
  }
  return cases;
}

List<Map<String, dynamic>> _exportContextMask() {
  final t0 = DateTime.utc(2026, 6, 10, 10, 0).millisecondsSinceEpoch;
  const minMs = 60000;
  const h = 3600000;

  final legs = [
    FlightLegUtc(
      originIata: 'JFK',
      destIata: 'LHR',
      depUtcMs: t0,
      arrUtcMs: t0 + 8 * h,
      depTzOffsetMin: -300,
      arrTzOffsetMin: 60,
      tzdataVersion: '2026a',
    ),
    FlightLegUtc(
      originIata: 'LHR',
      destIata: 'CDG',
      depUtcMs: t0 + 12 * h,
      arrUtcMs: t0 + 16 * h,
      depTzOffsetMin: 60,
      arrTzOffsetMin: 120,
      tzdataVersion: '2026a',
    ),
  ];

  final slotOffsetsMin = [-120, 0, 30, 45, 120, 450, 480, 540, 720, 1020];

  final cases = <Map<String, dynamic>>[];
  for (final offMin in slotOffsetsMin) {
    final slotMs = t0 + offMin * minMs;
    final slotUtc = DateTime.fromMillisecondsSinceEpoch(slotMs, isUtc: true);
    for (final lat in [0.0, 51.47]) {
      for (final lon in [0.0, -0.45]) {
        final env = ContextMask.forSlot(
          slotUtc: slotUtc,
          legs: legs,
          lat: lat,
          lon: lon,
        );
        final elev = solarElevationDeg(latDeg: lat, lonDeg: lon, utcMs: slotMs);
        final bounds = ContextMask.luxBounds(env, elevationDeg: elev);
        cases.add({
          'slotMs': slotMs,
          'lat': lat,
          'lon': lon,
          'elevationDeg': elev,
          'env': env.name,
          'luxMin': bounds.minLux,
          'luxMax': bounds.maxLux,
          'sleepForbidden': ContextMask.sleepForbidden(env),
          'melatoninForbidden': ContextMask.melatoninForbidden(env),
        });
      }
    }
  }
  return cases;
}

List<Map<String, dynamic>> _exportPhaseEstimator() {
  const chronotypes = Chronotype.values;
  const sexes = Sex.values;
  const ages = [18, 35, 59, 60, 100];
  // Include sleep midpoints around 15:00 (900 min) branch cut
  const sleepWindows = [
    [23 * 60, 7 * 60], // mid = 3:00
    [10 * 60, 18 * 60], // mid = 14:00
    [10 * 60 + 59, 18 * 60 + 59], // mid = 14:59
    [11 * 60, 19 * 60], // mid = 15:00
    [11 * 60 + 1, 19 * 60 + 1], // mid = 15:01
    [12 * 60, 20 * 60], // mid = 16:00
  ];

  final cases = <Map<String, dynamic>>[];
  for (final age in ages) {
    for (final chrono in chronotypes) {
      for (final sex in sexes) {
        for (final sw in sleepWindows) {
          final profile = ProfileSnapshot(
            ageYears: age,
            chronotype: chrono,
            sex: sex,
            sleepStartMin: sw[0],
            sleepEndMin: sw[1],
          );
          final mctq = computeMctq(profile);
          final tauC = estimateTauC(profile);
          final etaAge = estimateEtaAge(age);
          final base = estimateBaselinePhase(profile);
          cases.add({
            'ageYears': age,
            'chronotype': chrono.name,
            'sex': sex.name,
            'sleepStartMin': sw[0],
            'sleepEndMin': sw[1],
            'mctq': {
              'msfH': mctq.msfH,
              'mswH': mctq.mswH,
              'sdWorkH': mctq.sdWorkH,
              'sdFreeH': mctq.sdFreeH,
              'sdWeekH': mctq.sdWeekH,
              'msfScH': mctq.msfScH,
              'socialJetlagH': mctq.socialJetlagH,
            },
            'tauC': tauC,
            'etaAge': etaAge,
            'baseline': {
              'dlmo0H': base.dlmo0H,
              'cbtMin0H': base.cbtMin0H,
              'sigmaPhi0H': base.sigmaPhi0H,
              'tauCH': base.tauCH,
              'etaAge': base.etaAge,
            },
          });
        }
      }
    }
  }
  return cases;
}
