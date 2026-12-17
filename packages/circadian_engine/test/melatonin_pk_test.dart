import 'dart:math' as math;

import 'package:circadian_engine/circadian_engine.dart';
import 'package:test/test.dart';

const _dt = 0.1;

/// Advances the coupled oscillator + melatonin system by [dtH].
EngineState _advance(
  EngineState state,
  JfkOscillator oscillator,
  MelatoninPk melatonin, {
  required double dtH,
  required double lux,
  double doseMg = 0,
}) {
  final lightDrive = JfkOscillator.lightDrive(state, lux);
  final withPk = melatonin.step(state, dtH: dtH, lightDrive: lightDrive, oralDoseMg: doseMg);
  return oscillator.step(withPk, lux, dtH, melatonin.effect(withPk.melatoninH2));
}

/// 25 habitual days (16 h at 500 lux, 8 h dark, sleep 23:00-07:00).
EngineState _entrain(JfkOscillator oscillator, MelatoninPk melatonin) {
  var state = const EngineState(x: 0.5, xc: 0, n: 0);
  final steps = (25 * 24 / _dt).round();
  for (var i = 0; i < steps; i++) {
    final clockH = (i * _dt) % 24;
    final asleep = clockH >= 23 || clockH < 7;
    state = _advance(state, oscillator, melatonin, dtH: _dt, lux: asleep ? 0 : 500);
  }
  return state;
}

/// Four free-running days with a daily dose at [doseClockH] for [doses] days.
EngineState _melatoninProtocol(
  JfkOscillator oscillator,
  MelatoninPk melatonin,
  EngineState start, {
  double? doseClockH,
  int doses = 3,
  int days = 4,
}) {
  var state = start;
  final steps = (days * 24 / _dt).round();
  for (var i = 0; i < steps; i++) {
    final t = i * _dt;
    var dose = 0.0;
    for (var k = 0; k < doses; k++) {
      final doseTime = (doseClockH ?? 0) + 24 * k;
      if (doseClockH != null && (t - doseTime).abs() < _dt / 2) {
        dose = 3;
      }
    }
    state = _advance(state, oscillator, melatonin, dtH: _dt, lux: 0, doseMg: dose);
  }
  return state;
}

double _phaseDelta(double a, double b) {
  var delta = a - b;
  while (delta > math.pi) {
    delta -= 2 * math.pi;
  }
  while (delta < -math.pi) {
    delta += 2 * math.pi;
  }
  return delta;
}

/// Negative = advance, positive = delay (phase decreases with time here).
double _shiftHours(double phase, double referencePhase) =>
    _phaseDelta(phase, referencePhase) * 24 / (2 * math.pi);

void main() {
  group('melatonin constants', () {
    test('match St. Hilaire 2007 / Breslow 2013 Table 2', () {
      expect(MelatoninPk.betaIpPerH, closeTo(2.8188, 1e-3));
      expect(MelatoninPk.betaCpPerH, closeTo(1.206, 1e-3));
      expect(MelatoninPk.betaApPerH, 1.4);
      expect(MelatoninPk.mMax, 0.019513);
      expect(MelatoninPk.hSatPmolPerL, 861.0);
      expect(MelatoninPk.sigmaPmolPerL, 50.0);
      expect(MelatoninPk.lightSuppressionM, 7.0);
      expect(MelatoninPk.oralBioavailability, 0.1);
      expect(MelatoninPk.apparentVolumeL, 100.0);
      expect(MelatoninPk.endogenousPeakPmolPerLPerH, closeTo(290.04, 1e-2));
      expect(MelatoninPk.dlmoLeadH, 7.0);
      expect(MelatoninPk.synthesisDurationH, 10.0);
    });

    test('a 3 mg oral dose becomes a ~12900 pmol/L absorption bolus', () {
      expect(MelatoninPk.bolusH3PmolPerL(3), closeTo(12915, 1));
      expect(MelatoninPk.bolusH3PmolPerL(0.5), closeTo(2152.5, 1));
    });
  });

  group('receptor drive M(H2)', () {
    const melatonin = MelatoninPk();

    test('is half-maximal at H_sat and saturates above it', () {
      expect(melatonin.effect(MelatoninPk.hSatPmolPerL), closeTo(MelatoninPk.mMax / 2, 1e-12));
      expect(melatonin.effect(0), lessThan(1e-5));
      expect(melatonin.effect(2000), greaterThan(0.99 * MelatoninPk.mMax));
      expect(melatonin.effect(861), lessThan(melatonin.effect(900)));
    });

    test('endogenous nocturnal levels barely drive the receptor', () {
      // ~240 pmol/L is a physiological nocturnal peak; Breslow's sigmoid is
      // tuned so that only exogenous (mg-scale) doses engage the receptor.
      expect(melatonin.effect(240), lessThan(1e-4));
    });
  });

  group('endogenous synthesis A(phi)', () {
    test('is on around DLMO and off during the day', () {
      const dlmoPhase = (math.pi + 2 * math.pi * MelatoninPk.dlmoLeadH / 24) % (2 * math.pi);
      expect(
        MelatoninPk.endogenousSynthesisPmolPerLPerH(dlmoPhase),
        MelatoninPk.endogenousPeakPmolPerLPerH,
      );
      const oppositePhase = (dlmoPhase + math.pi) % (2 * math.pi);
      expect(MelatoninPk.endogenousSynthesisPmolPerLPerH(oppositePhase), 0);
    });
  });

  group('oral pharmacokinetics', () {
    test('a 3 mg immediate-release dose peaks in plasma at 45-60 min', () {
      const melatonin = MelatoninPk();
      // Phase 0 rad is daytime: endogenous synthesis is off, isolating PK.
      var state = const EngineState(x: 0.5, xc: 0, n: 0);
      state = melatonin.step(state, dtH: 0, lightDrive: 0, oralDoseMg: 3);
      var peakH2 = state.melatoninH2;
      var peakTimeH = 0.0;
      for (var i = 1; i <= 600; i++) {
        state = melatonin.step(state, dtH: _dt, lightDrive: 0);
        if (state.melatoninH2 > peakH2) {
          peakH2 = state.melatoninH2;
          peakTimeH = i * _dt;
        }
      }
      expect(peakTimeH, inInclusiveRange(0.75, 1.0));
      expect(peakH2, inInclusiveRange(3000, 8000));
    });

    test('peak plasma concentration scales with dose', () {
      const melatonin = MelatoninPk();
      double peakFor(double doseMg) {
        var state = const EngineState(x: 0.5, xc: 0, n: 0);
        state = melatonin.step(state, dtH: 0, lightDrive: 0, oralDoseMg: doseMg);
        var peak = state.melatoninH2;
        for (var i = 1; i <= 300; i++) {
          state = melatonin.step(state, dtH: _dt, lightDrive: 0);
          if (state.melatoninH2 > peak) {
            peak = state.melatoninH2;
          }
        }
        return peak;
      }

      final three = peakFor(3);
      final half = peakFor(0.5);
      expect(three / half, closeTo(6, 0.1));
      expect(melatonin.effect(three), greaterThan(0.9 * MelatoninPk.mMax));
      // A 0.5 mg dose peaks near H_sat (861 pmol/L) and therefore engages
      // roughly half the receptor drive; Burgess 2010 measured only a ~4%
      // smaller PRC than 3 mg because the downstream phase response saturates.
      expect(melatonin.effect(half), greaterThan(0.4 * MelatoninPk.mMax));
      expect(melatonin.effect(three), greaterThan(melatonin.effect(half)));
    });

    test('rejects step sizes above the 0.25 h contract', () {
      const melatonin = MelatoninPk();
      const seed = EngineState(x: 0.5, xc: 0, n: 0);
      expect(() => melatonin.step(seed, dtH: 0.3, lightDrive: 0), throwsArgumentError);
      expect(() => melatonin.step(seed, dtH: 1, lightDrive: 0, oralDoseMg: 3), throwsArgumentError);
      expect(() => melatonin.step(seed, dtH: -0.1, lightDrive: 0), throwsArgumentError);
    });

    test('step preserves the oscillator and sleep/caffeine compartments', () {
      const melatonin = MelatoninPk();
      const seed = EngineState(x: 0.1, xc: 0.2, n: 0.3, s: 0.4, caffeineMgL: 1.5);
      final next = melatonin.step(seed, dtH: 0.1, lightDrive: 0, oralDoseMg: 1);
      expect(next.x, seed.x);
      expect(next.xc, seed.xc);
      expect(next.n, seed.n);
      expect(next.s, seed.s);
      expect(next.caffeineMgL, seed.caffeineMgL);
      expect(next.melatoninH3, greaterThan(0));
      expect(next.melatoninH2, greaterThan(0));
    });
  });

  group('light suppression of pineal synthesis', () {
    test('bright light during the biological night suppresses plasma melatonin', () {
      const melatonin = MelatoninPk();
      const oscillator = JfkOscillator(tauXh: 24.2);
      final entrained = _entrain(oscillator, melatonin);

      var dark = entrained;
      var bright = entrained;
      for (var i = 0; i < 40; i++) {
        dark = _advance(dark, oscillator, melatonin, dtH: _dt, lux: 0);
        bright = _advance(bright, oscillator, melatonin, dtH: _dt, lux: 10000);
      }
      expect(dark.melatoninH2, greaterThan(100));
      expect(bright.melatoninH2, lessThan(dark.melatoninH2 * 0.1));
    });
  });

  group('melatonin phase response (Burgess 2008 protocol)', () {
    late JfkOscillator oscillator;
    late MelatoninPk melatonin;
    late EngineState entrained;

    setUp(() {
      oscillator = JfkOscillator(tauXh: Chronotype.intermediate.tauXh);
      melatonin = const MelatoninPk();
      entrained = _entrain(oscillator, melatonin);
    });

    // Tightened bands (Task 5, was [0.2, 2.0] / [0.1, 1.5]): measured on the
    // calibrated implementation (18:00 x3 advance 0.716 h, 08:00 x3 delay
    // 0.449 h, single 18:00 dose 0.239 h) with ~30% margins, pinning the
    // calibrated melatonin PRC amplitude alongside the solver goldens.
    test('three evening doses advance the circadian clock', () {
      final control = _melatoninProtocol(oscillator, melatonin, entrained);
      final dosed = _melatoninProtocol(oscillator, melatonin, entrained, doseClockH: 18);
      final advanceH = -_shiftHours(dosed.phaseRad, control.phaseRad);
      expect(advanceH, closeTo(0.72, 0.22));
    });

    test('three morning doses delay the circadian clock', () {
      final control = _melatoninProtocol(oscillator, melatonin, entrained);
      final dosed = _melatoninProtocol(oscillator, melatonin, entrained, doseClockH: 8);
      final delayH = _shiftHours(dosed.phaseRad, control.phaseRad);
      expect(delayH, closeTo(0.45, 0.14));
    });

    test('a single evening dose already advances, with a smaller shift', () {
      final control = _melatoninProtocol(oscillator, melatonin, entrained);
      final single = _melatoninProtocol(oscillator, melatonin, entrained, doseClockH: 18, doses: 1);
      final triple = _melatoninProtocol(oscillator, melatonin, entrained, doseClockH: 18);
      final singleAdvance = -_shiftHours(single.phaseRad, control.phaseRad);
      final tripleAdvance = -_shiftHours(triple.phaseRad, control.phaseRad);
      // Measured single/triple ratio ~0.33 (0.239 h vs 0.716 h).
      expect(singleAdvance, closeTo(0.24, 0.08));
      expect(singleAdvance, lessThan(0.5 * tripleAdvance));
    });
  });
}
