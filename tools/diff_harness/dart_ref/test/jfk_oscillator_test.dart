import 'dart:math' as math;

import 'package:circadian_engine_dart_ref/circadian_engine.dart';
import 'package:test/test.dart';

const _dt = 0.1;
const _sleepStartH = 23.0;
const _sleepEndH = 7.0;

/// Advances [state] through [days] of a habitual 16 h light / 8 h dark cycle.
/// The cycle is anchored so the subject sleeps 23:00-07:00 and wakes in 500 lux.
EngineState _entrain(
  JfkOscillator oscillator, {
  int days = 20,
  double dayLux = 500,
  EngineState state = const EngineState(x: 0.5, xc: 0, n: 0),
  void Function(int index, EngineState state, double clockH)? onStep,
}) {
  var current = state;
  final steps = (days * 24 / _dt).round();
  for (var i = 0; i < steps; i++) {
    final clockH = (i * _dt) % 24;
    final asleep = clockH >= _sleepStartH || clockH < _sleepEndH;
    current = oscillator.step(current, asleep ? 0 : dayLux, _dt, 0);
    onStep?.call(i, current, clockH);
  }
  return current;
}

/// Four free-running days in darkness, optionally with one bright-light pulse.
EngineState _darkRun(
  JfkOscillator oscillator,
  EngineState start, {
  double? pulseStartH,
  double pulseLux = 10000,
  double pulseDurationH = 4,
  int days = 4,
}) {
  var current = start;
  final steps = (days * 24 / _dt).round();
  for (var i = 0; i < steps; i++) {
    final t = i * _dt;
    final inPulse = pulseStartH != null && t >= pulseStartH && t < pulseStartH + pulseDurationH;
    current = oscillator.step(current, inPulse ? pulseLux : 0, _dt, 0);
  }
  return current;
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

/// Phase in this convention decreases with time, so a negative delta is an
/// advance (the clock is further along its cycle) and a positive delta a delay.
double _shiftHours(double phase, double referencePhase) =>
    _phaseDelta(phase, referencePhase) * 24 / (2 * math.pi);

/// Clock-time drift between two successive CBTmin detections, in (-12, 12] h.
/// A free-running period is 24 h plus this drift.
double _clockDrift(double later, double earlier) {
  var drift = later - earlier;
  while (drift > 12) {
    drift -= 24;
  }
  while (drift <= -12) {
    drift += 24;
  }
  return drift;
}

List<int> _cbtMinIndices(List<double> xs, {int fromIndex = 0}) {
  final indices = <int>[];
  for (var i = math.max(1, fromIndex); i < xs.length - 1; i++) {
    if (xs[i] < xs[i - 1] && xs[i] <= xs[i + 1]) {
      indices.add(i);
    }
  }
  return indices;
}

void main() {
  group('JFK (1999) constants', () {
    test('match spec 2.1 verbatim', () {
      expect(JfkOscillator.mu, 0.13);
      expect(JfkOscillator.k, 0.55);
      expect(JfkOscillator.alpha0PerMin, 0.1);
      expect(JfkOscillator.betaPerMin, 0.007);
      expect(JfkOscillator.i0Lux, 9500.0);
      expect(JfkOscillator.p, 0.5);
      expect(JfkOscillator.g, 37.0);
      expect(JfkOscillator.periodCorrection, 0.99729);
      expect(JfkOscillator.integrationStepH, 0.05);
      expect(JfkOscillator.sensitivityX, 0.4);
      expect(JfkOscillator.sensitivityXc, 0.4);
    });

    test('melatonin coupling gains are signed and calibrated', () {
      // Breslow 2013 Table 2 publishes eta = 0.04 and zeta = 0.54 with the
      // melatonin drive entering the Kronauer-form equations negatively
      // (-eta*M, -zeta*M). The simplified JFK form used by the spec has the
      // same physical drive direction, hence the signed gains; the 12x scale
      // compensates for the lower phase sensitivity of the simplified form and
      // is calibrated against the Burgess 2008 PRC amplitude (see docs).
      expect(JfkOscillator.melatoninXGain, closeTo(-0.48, 1e-12));
      expect(JfkOscillator.melatoninXcGain, closeTo(-6.48, 1e-12));
    });
  });

  group('Process L', () {
    test('activation rate is zero in darkness and follows (I/I0)^p', () {
      expect(JfkOscillator.activationRate(0), 0);
      expect(JfkOscillator.activationRate(-10), 0);
      expect(JfkOscillator.activationRate(9500), closeTo(0.1 * 9500 / 9600, 1e-12));
      expect(JfkOscillator.activationRate(38000), closeTo(0.1 * 2.0 * 38000 / 38100, 1e-12));
    });

    test('photic drive matches G*alpha*(1-n)*(1-0.4x)*(1-0.4xc)', () {
      const state = EngineState(x: 0.2, xc: -0.3, n: 0.4);
      const lux = 2000.0;
      final alpha = JfkOscillator.activationRate(lux);
      final expected =
          JfkOscillator.g * alpha * (1 - state.n) * (1 - 0.4 * state.x) * (1 - 0.4 * state.xc);
      expect(JfkOscillator.lightDrive(state, lux), closeTo(expected, 1e-12));
      expect(JfkOscillator.lightDrive(state, 0), 0);
    });
  });

  group('free-running oscillator', () {
    test('free-runs at its intrinsic period with amplitude >= 0.75', () {
      final oscillator = JfkOscillator(tauXh: Chronotype.intermediate.tauXh);
      final xs = <double>[];
      final clocks = <double>[];
      final radii = <double>[];
      var state = const EngineState(x: 0.5, xc: 0, n: 0);
      final steps = (30 * 24 / _dt).round();
      for (var i = 0; i < steps; i++) {
        state = oscillator.step(state, 0, _dt, 0);
        xs.add(state.x);
        clocks.add((i * _dt) % 24);
        if (i > steps - 24 * 10) {
          radii.add(state.r);
        }
      }

      expect(radii.reduce((a, b) => a < b ? a : b), greaterThanOrEqualTo(0.75));
      expect(radii.reduce((a, b) => a > b ? a : b), lessThanOrEqualTo(1.4));

      final minima = _cbtMinIndices(xs, fromIndex: steps - 240 * 20);
      expect(minima.length, greaterThanOrEqualTo(3));
      for (var i = 1; i < minima.length; i++) {
        final drift = _clockDrift(clocks[minima[i]], clocks[minima[i - 1]]);
        expect(24 + drift, closeTo(Chronotype.intermediate.tauXh, 0.15));
      }
    });

    test('extreme chronotypes free-run at 24.05 h and 24.35 h', () {
      for (final chronotype in [Chronotype.extremeMorning, Chronotype.extremeEvening]) {
        final oscillator = JfkOscillator(tauXh: chronotype.tauXh);
        final xs = <double>[];
        final clocks = <double>[];
        var state = const EngineState(x: 0.5, xc: 0, n: 0);
        final steps = (40 * 24 / _dt).round();
        for (var i = 0; i < steps; i++) {
          state = oscillator.step(state, 0, _dt, 0);
          xs.add(state.x);
          clocks.add((i * _dt) % 24);
        }
        final minima = _cbtMinIndices(xs, fromIndex: steps - 240 * 20);
        final drift = _clockDrift(clocks[minima.last], clocks[minima[minima.length - 2]]);
        expect(24 + drift, closeTo(chronotype.tauXh, 0.15));
      }
    });
  });

  group('14-day habitual spin-up', () {
    test('settles on the limit cycle with CBTmin near phase pi', () {
      final oscillator = JfkOscillator(tauXh: Chronotype.intermediate.tauXh);
      final states = <EngineState>[];
      final clocks = <double>[];
      const lastDayStart = 13 * 24 * 10;
      _entrain(
        oscillator,
        days: 14,
        // Start well off the limit cycle: the 14-day spin-up must converge.
        state: const EngineState(x: 0, xc: 1.2, n: 0),
        onStep: (index, state, clockH) {
          if (index >= lastDayStart) {
            states.add(state);
            clocks.add(clockH);
          }
        },
      );

      final radii = states.map((state) => state.r).toList();
      expect(radii.reduce((a, b) => a < b ? a : b), greaterThanOrEqualTo(0.75));
      expect(radii.reduce((a, b) => a > b ? a : b), lessThanOrEqualTo(1.4));

      final minima = _cbtMinIndices(states.map((state) => state.x).toList());
      expect(minima, isNotEmpty);
      final cbtMinClock = clocks[minima.first];
      // CBTmin lands in the second half of the dark window, 0.5-4.5 h before
      // habitual wake at 07:00 (JFK entrained phase angle).
      expect(cbtMinClock, inInclusiveRange(2.5, 6.5));
      expect(_sleepEndH - cbtMinClock, inInclusiveRange(0.5, 4.5));

      // Phase at CBTmin is pi by definition of the model: x ~ -1, xc ~ 0.
      final cbtMinState = states[minima.first];
      expect(cbtMinState.x, lessThan(-0.8));
      expect(_phaseDelta(cbtMinState.phaseRad, math.pi).abs(), lessThan(0.45));
    });
  });

  group('light phase response', () {
    // Tightened bands (Task 5, was [0.3, 3.0]): measured on the calibrated
    // implementation (morning +1.259 h, evening +1.144 h, midday 0.576 h)
    // with ~30% margins. Cross-platform float/libm variation is orders of
    // magnitude below these margins; the bands now pin the calibrated PRC
    // shape instead of merely its sign, complementing the solver goldens.
    test('a morning bright pulse advances the clock', () {
      final oscillator = JfkOscillator(tauXh: Chronotype.intermediate.tauXh);
      final entrained = _entrain(oscillator);
      final control = _darkRun(oscillator, entrained);
      final pulsed = _darkRun(oscillator, entrained, pulseStartH: 4);
      final advanceH = -_shiftHours(pulsed.phaseRad, control.phaseRad);
      expect(advanceH, closeTo(1.26, 0.38));
    });

    test('an evening bright pulse delays the clock', () {
      final oscillator = JfkOscillator(tauXh: Chronotype.intermediate.tauXh);
      final entrained = _entrain(oscillator);
      final control = _darkRun(oscillator, entrained);
      final pulsed = _darkRun(oscillator, entrained, pulseStartH: 20);
      final delayH = _shiftHours(pulsed.phaseRad, control.phaseRad);
      expect(delayH, closeTo(1.14, 0.34));
    });

    test('the same pulse at midday shifts less than in the evening', () {
      final oscillator = JfkOscillator(tauXh: Chronotype.intermediate.tauXh);
      final entrained = _entrain(oscillator);
      final control = _darkRun(oscillator, entrained);
      final midday = _darkRun(oscillator, entrained, pulseStartH: 12);
      final evening = _darkRun(oscillator, entrained, pulseStartH: 20);
      final middayAbs = _shiftHours(midday.phaseRad, control.phaseRad).abs();
      final eveningAbs = _shiftHours(evening.phaseRad, control.phaseRad).abs();
      // Measured midday 0.576 h vs evening 1.144 h (ratio ~0.50).
      expect(middayAbs, closeTo(0.58, 0.18));
      expect(middayAbs, lessThan(0.65 * eveningAbs));
    });
  });

  group('stepping contract', () {
    test('rejects step sizes above the 0.25 h contract', () {
      const oscillator = JfkOscillator(tauXh: 24.2);
      const seed = EngineState(x: 0.2, xc: -0.1, n: 0.3);
      expect(() => oscillator.step(seed, 1000, 0.3, 0), throwsArgumentError);
      expect(() => oscillator.step(seed, 1000, 1, 0), throwsArgumentError);
      expect(() => oscillator.step(seed, 1000, -0.1, 0), throwsArgumentError);
      // The maximum allowed step itself is accepted.
      expect(oscillator.step(seed, 1000, 0.25, 0).x, isNot(seed.x));
    });

    test('advances only oscillator state and preserves coupled compartments', () {
      const oscillator = JfkOscillator(tauXh: 24.2);
      const seed = EngineState(
        x: 0.1,
        xc: 0.2,
        n: 0.3,
        s: 0.4,
        caffeineMgL: 1.5,
        melatoninH1: 10,
        melatoninH2: 20,
        melatoninH3: 30,
      );
      final next = oscillator.step(seed, 500, 0.1, 0.02);
      expect(next.s, seed.s);
      expect(next.caffeineMgL, seed.caffeineMgL);
      expect(next.melatoninH1, seed.melatoninH1);
      expect(next.melatoninH2, seed.melatoninH2);
      expect(next.melatoninH3, seed.melatoninH3);
      expect(next.x, isNot(seed.x));
    });

    test('a melatonin drive displaces the oscillator', () {
      const oscillator = JfkOscillator(tauXh: 24.2);
      const seed = EngineState(x: 0.1, xc: 0.2, n: 0.3);
      var without = seed;
      var withDrive = seed;
      for (var i = 0; i < 10; i++) {
        without = oscillator.step(without, 0, 0.1, 0);
        withDrive = oscillator.step(withDrive, 0, 0.1, 0.019513);
      }
      expect(withDrive.xc, isNot(closeTo(without.xc, 1e-9)));
    });
  });
}
