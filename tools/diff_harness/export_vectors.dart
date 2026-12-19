import 'dart:convert';
import 'dart:io';

import 'package:circadian_engine_dart_ref/circadian_engine.dart';

Future<void> main(List<String> args) async {
  if (args.isNotEmpty && (args[0] == 'solve-json' || args[0] == 'trace-json')) {
    await _runNdjsonWorker(withTrace: args[0] == 'trace-json');
    return;
  }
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

  final continuousData = <String, dynamic>{
    'jfk_oscillator': _exportJfkOscillator(),
    'melatonin_pk': _exportMelatoninPk(),
    'sleep_caffeine': _exportSleepCaffeine(),
  };

  final continuousFile = File('vectors/continuous.json');
  continuousFile.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(continuousData));
  stdout.writeln('Wrote ${continuousFile.path}');
}

Future<void> _runNdjsonWorker({required bool withTrace}) async {
  await for (final line in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    try {
      final map = jsonDecode(trimmed) as Map<String, dynamic>;
      final input = SolverInput.fromJson(map);
      if (withTrace) {
        final trace = solveTripWithTrace(input);
        stdout.writeln(jsonEncode(trace.toJson()));
      } else {
        final result = solveTrip(input);
        stdout.writeln(jsonEncode(result.toJson()));
      }
    } catch (e) {
      stdout.writeln(jsonEncode({'error': e.toString()}));
    }
    await stdout.flush();
  }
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


Map<String, dynamic> _exportJfkOscillator() {
  final effectiveLuxCases = <Map<String, dynamic>>[];
  for (final ambientLux in [0.0, 500.0, 100000.0]) {
    for (final asleep in [false, true]) {
      for (final mask in [false, true]) {
        effectiveLuxCases.add({
          'ambientLux': ambientLux,
          'asleep': asleep,
          'hasBlackoutMask': mask,
          'etaAge': 0.85,
          'etaLens': 0.9,
          'kappaSpec': 1.05,
          'result': CircadianOscillator.effectiveMelanopicLux(
            ambientLux: ambientLux,
            asleep: asleep,
            hasBlackoutMask: mask,
            etaAge: 0.85,
            etaLens: 0.9,
            kappaSpec: 1.05,
          ),
        });
      }
    }
  }

  final activationCases = <Map<String, dynamic>>[];
  for (final lux in [0.0, 10.0, 500.0, 100000.0]) {
    activationCases.add({
      'effectiveLux': lux,
      'result': CircadianOscillator.activationRate(lux),
    });
  }

  const baseState = EngineState(
    x: -0.7,
    xc: 0.65,
    n: 0.25,
    s: 0.4,
    caffeineMgL: 1.2,
    melatoninH1: 50.0,
    melatoninH2: 120.0,
    melatoninH3: 300.0,
    sleepInertiaW: 0.1,
    phaseSigmaH: 1.2,
  );

  final lightDriveCases = <Map<String, dynamic>>[];
  for (final lux in [0.0, 500.0, 100000.0]) {
    lightDriveCases.add({
      'x': baseState.x,
      'xc': baseState.xc,
      'n': baseState.n,
      'effectiveLux': lux,
      'result': CircadianOscillator.lightDrive(baseState, lux),
    });
  }

  final photoreceptorCases = <Map<String, dynamic>>[];
  for (final dtH in [0.0, 0.05, 0.15, 0.25]) {
    for (final lux in [0.0, 500.0, 100000.0]) {
      photoreceptorCases.add({
        'n': baseState.n,
        'effectiveLux': lux,
        'dtH': dtH,
        'result': CircadianOscillator.advancePhotoreceptorExact(baseState.n, lux, dtH),
      });
    }
  }

  final nonPhoticCases = <Map<String, dynamic>>[];
  for (final xc in [-5.0, -0.5, 0.0, 0.5, 5.0]) {
    for (final asleep in [true, false, null]) {
      nonPhoticCases.add({
        'xc': xc,
        'asleep': asleep,
        'result': CircadianOscillator.nonPhoticDrive(xc, asleep),
      });
    }
  }

  const osc = CircadianOscillator(tauXh: 24.2);
  final stepCases = <Map<String, dynamic>>[];
  for (final dtH in [0.0, 0.05, 0.15, 0.25]) {
    for (final asleep in [true, false, null]) {
      for (final lux in [0.0, 1000.0, 100000.0]) {
        final next = osc.step(baseState, lux, dtH, 0.015, asleep: asleep);
        stepCases.add({
          'tauXh': 24.2,
          'x': baseState.x,
          'xc': baseState.xc,
          'n': baseState.n,
          'effectiveLux': lux,
          'dtH': dtH,
          'melatoninEffect': 0.015,
          'asleep': asleep,
          'nextX': next.x,
          'nextXc': next.xc,
          'nextN': next.n,
        });
      }
    }
  }

  return {
    'effective_melanopic_lux': effectiveLuxCases,
    'activation_rate': activationCases,
    'light_drive': lightDriveCases,
    'advance_photoreceptor_exact': photoreceptorCases,
    'non_photic_drive': nonPhoticCases,
    'step': stepCases,
  };
}

Map<String, dynamic> _exportMelatoninPk() {
  const pk = MelatoninPk();
  final bolusCases = <Map<String, dynamic>>[];
  for (final dose in [0.0, 0.3, 3.0, 5.0]) {
    bolusCases.add({
      'doseMg': dose,
      'result': MelatoninPk.bolusH3PmolPerL(dose),
    });
  }

  final synthesisCases = <Map<String, dynamic>>[];
  for (var i = 0; i < 12; i++) {
    final phaseRad = i * 0.55;
    synthesisCases.add({
      'phaseRad': phaseRad,
      'result': MelatoninPk.endogenousSynthesisPmolPerLPerH(phaseRad),
    });
  }

  final effectCases = <Map<String, dynamic>>[];
  for (final h2 in [0.0, 200.0, 861.0, 5000.0]) {
    effectCases.add({
      'h2PmolPerL': h2,
      'result': pk.effect(h2),
    });
  }

  const baseState = EngineState(
    x: -0.95,
    xc: 0.25,
    n: 0.05,
    s: 0.3,
    caffeineMgL: 0.0,
    melatoninH1: 40.0,
    melatoninH2: 150.0,
    melatoninH3: 100.0,
    sleepInertiaW: 0.0,
    phaseSigmaH: 1.0,
  );

  final stepCases = <Map<String, dynamic>>[];
  for (final dtH in [0.0, 0.05, 0.15, 0.25]) {
    for (final oralDoseMg in [0.0, 3.0]) {
      for (final lightDrive in [0.0, 0.1]) {
        final next = pk.step(
          baseState,
          dtH: dtH,
          lightDrive: lightDrive,
          oralDoseMg: oralDoseMg,
        );
        stepCases.add({
          'x': baseState.x,
          'xc': baseState.xc,
          'h1': baseState.melatoninH1,
          'h2': baseState.melatoninH2,
          'h3': baseState.melatoninH3,
          'dtH': dtH,
          'lightDrive': lightDrive,
          'oralDoseMg': oralDoseMg,
          'nextH1': next.melatoninH1,
          'nextH2': next.melatoninH2,
          'nextH3': next.melatoninH3,
        });
      }
    }
  }

  return {
    'bolus_h3_pmol_per_l': bolusCases,
    'endogenous_synthesis_pmol_per_l_per_h': synthesisCases,
    'effect': effectCases,
    'step': stepCases,
  };
}

Map<String, dynamic> _exportSleepCaffeine() {
  final advanceSCases = <Map<String, dynamic>>[];
  for (final asleep in [false, true]) {
    for (final dtH in [0.0, 0.05, 0.15, 0.25]) {
      advanceSCases.add({
        's': 0.55,
        'asleep': asleep,
        'dtH': dtH,
        'result': SleepCaffeine.advanceS(0.55, asleep, dtH),
      });
    }
  }

  final pkByPhenotype = <Map<String, dynamic>>[];
  final multiDoses = [
    const CaffeineDose(atH: 0.0, mg: 100.0),
    const CaffeineDose(atH: 4.0, mg: 80.0),
    const CaffeineDose(atH: 8.0, mg: 60.0),
  ];

  for (final met in CaffeineMetabolism.values) {
    final concAt = <Map<String, dynamic>>[];
    for (final atH in [2.0, 6.0, 10.0, 18.0]) {
      concAt.add({
        'atH': atH,
        'result': SleepCaffeine.concentrationAt(
          doses: multiDoses,
          atH: atH,
          metabolism: met,
          bodyWeightKg: 70.0,
        ),
      });
    }
    pkByPhenotype.add({
      'metabolism': met.dbValue,
      'eliminationRatePerH': SleepCaffeine.eliminationRatePerH(met),
      'singleDosePeakTimeH': SleepCaffeine.singleDosePeakTimeH(met),
      'singleDosePeakMgL': SleepCaffeine.singleDosePeakMgL(
        doseMg: 80.0,
        metabolism: met,
        bodyWeightKg: 70.0,
      ),
      'hoursToResidualFraction25': SleepCaffeine.hoursToResidualFraction(
        doseMg: 80.0,
        metabolism: met,
        bodyWeightKg: 70.0,
        fraction: 0.25,
      ),
      'fr13CutoffH25': SleepCaffeine.fr13CutoffH(
        doseMg: 80.0,
        metabolism: met,
        bodyWeightKg: 70.0,
        fraction: 0.25,
      ),
      'fr13CutoffH80Floor': SleepCaffeine.fr13CutoffH(
        doseMg: 80.0,
        metabolism: met,
        bodyWeightKg: 70.0,
        fraction: 0.80,
      ),
      'multiDoseConcentrationAt': concAt,
    });
  }

  final bodyWeightCases = <Map<String, dynamic>>[];
  for (final bw in [50.0, 70.0, 95.0]) {
    bodyWeightCases.add({
      'bodyWeightKg': bw,
      'volumeOfDistributionL': SleepCaffeine.volumeOfDistributionL(bw),
      'recommendedDoseMg': SleepCaffeine.recommendedDoseMg(bw),
      'recommendedMinDoseMg': SleepCaffeine.recommendedMinDoseMg(bw),
    });
  }

  final effectiveSleepPressureCases = <Map<String, dynamic>>[];
  for (final caf in [0.0, 1.5, 12.5]) {
    effectiveSleepPressureCases.add({
      's': 0.72,
      'caffeineMgL': caf,
      'result': SleepCaffeine.effectiveSleepPressure(0.72, caf),
    });
  }

  final advanceSModulatedCases = <Map<String, dynamic>>[];
  for (final asleep in [false, true]) {
    for (final caf in [0.0, 0.5, 2.5]) {
      advanceSModulatedCases.add({
        's': 0.65,
        'asleep': asleep,
        'dtH': 0.25,
        'oscX': -0.8,
        'caffeineMgL': caf,
        'caffeineThreshMgL': 1.0,
        'result': SleepCaffeine.advanceSModulated(
          0.65,
          asleep,
          0.25,
          oscX: -0.8,
          caffeineMgL: caf,
          caffeineThreshMgL: 1.0,
        ),
      });
    }
  }

  final inertiaCases = <Map<String, dynamic>>[];
  for (final asleep in [false, true]) {
    for (final woke in [false, true]) {
      inertiaCases.add({
        'w': 0.2,
        'asleep': asleep,
        'justWokeFromLongSleep': woke,
        'dtH': 0.25,
        'result': SleepCaffeine.advanceSleepInertia(
          0.2,
          asleep: asleep,
          justWokeFromLongSleep: woke,
          dtH: 0.25,
        ),
      });
    }
  }

  final alertnessCases = <Map<String, dynamic>>[];
  for (final caf in [0.0, 2.0]) {
    final circ = SleepCaffeine.circadianAlertness(0.5, -0.4, 0.6);
    final base = SleepCaffeine.baseAlertness(
      s: 0.4,
      x: 0.5,
      xc: -0.4,
      sleepInertiaW: 0.1,
    );
    final eff = SleepCaffeine.effectiveAlertness(
      baseAlertnessValue: base,
      caffeineMgL: caf,
    );
    alertnessCases.add({
      's': 0.4,
      'x': 0.5,
      'xc': -0.4,
      'h': 0.6,
      'sleepInertiaW': 0.1,
      'caffeineMgL': caf,
      'circadianAlertness': circ,
      'baseAlertness': base,
      'effectiveAlertness': eff,
    });
  }

  return {
    'advance_s': advanceSCases,
    'pk_by_phenotype': pkByPhenotype,
    'body_weight': bodyWeightCases,
    'effective_sleep_pressure': effectiveSleepPressureCases,
    'advance_s_modulated': advanceSModulatedCases,
    'advance_sleep_inertia': inertiaCases,
    'alertness': alertnessCases,
  };
}
