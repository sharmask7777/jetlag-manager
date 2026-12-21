import 'dart:math' as math;

import 'package:circadian_engine_dart_ref/circadian_engine.dart';
import 'package:test/test.dart';

void main() {
  group('Process S constants', () {
    test('match spec 2.3', () {
      expect(SleepCaffeine.tauWakeH, 18.2);
      expect(SleepCaffeine.tauSleepH, 4.2);
    });
  });

  group('Process S dynamics', () {
    test('wakefulness saturates towards 1 with tau_w = 18.2 h', () {
      const s0 = 0.2;
      const dt = 8.0;
      final expected = 1 - (1 - s0) * math.exp(-dt / SleepCaffeine.tauWakeH);
      expect(SleepCaffeine.advanceS(s0, false, dt), closeTo(expected, 1e-12));
      expect(SleepCaffeine.advanceS(s0, false, dt), closeTo(0.48454, 1e-4));
    });

    test('sleep decays towards 0 with tau_s = 4.2 h', () {
      const s0 = 0.8;
      const dt = 8.0;
      final expected = s0 * math.exp(-dt / SleepCaffeine.tauSleepH);
      expect(SleepCaffeine.advanceS(s0, true, dt), closeTo(expected, 1e-12));
      expect(SleepCaffeine.advanceS(s0, true, dt), closeTo(0.1191, 1e-4));
    });

    test('wake half-rise time equals tau_w * ln(2)', () {
      var s = 0.5;
      var hours = 0.0;
      while (s < 0.75) {
        s = SleepCaffeine.advanceS(s, false, 0.01);
        hours += 0.01;
      }
      expect(hours, closeTo(SleepCaffeine.tauWakeH * math.log(2), 0.02));
    });

    test('sleep half-life equals tau_s * ln(2)', () {
      var s = 0.8;
      var hours = 0.0;
      while (s > 0.4) {
        s = SleepCaffeine.advanceS(s, true, 0.01);
        hours += 0.01;
      }
      expect(hours, closeTo(SleepCaffeine.tauSleepH * math.log(2), 0.02));
    });

    test('is exactly composable across arbitrary sub-steps', () {
      final whole = SleepCaffeine.advanceS(0.3, false, 8);
      var piecewise = 0.3;
      for (var i = 0; i < 4; i++) {
        piecewise = SleepCaffeine.advanceS(piecewise, false, 2);
      }
      expect(piecewise, closeTo(whole, 1e-12));
    });
  });

  group('caffeine pharmacokinetics', () {
    test('constants follow spec 2.3 and the published literature', () {
      expect(SleepCaffeine.absorptionRatePerH, 2.0);
      expect(SleepCaffeine.volumeOfDistributionLPerKg, 0.6);
      expect(SleepCaffeine.defaultBodyWeightKg, 70.0);
      expect(SleepCaffeine.volumeOfDistributionL(70), closeTo(42, 1e-12));
      expect(SleepCaffeine.volumeOfDistributionL(90), closeTo(54, 1e-12));
      expect(
        SleepCaffeine.eliminationRatePerH(CaffeineMetabolism.normal),
        closeTo(math.log(2) / 4.5, 1e-12),
      );
    });

    test('an 80 mg dose peaks near 1.4 h at ~1.54 mg/L (NORMAL)', () {
      final concentration = SleepCaffeine.concentrationAt(
        doses: const [CaffeineDose(atH: 0, mg: 80)],
        atH: 1.434,
        metabolism: CaffeineMetabolism.normal,
      );
      expect(concentration, closeTo(1.54, 0.03));
      expect(SleepCaffeine.singleDosePeakTimeH(CaffeineMetabolism.normal), closeTo(1.4, 0.15));
      expect(
        SleepCaffeine.singleDosePeakMgL(doseMg: 80, metabolism: CaffeineMetabolism.normal),
        closeTo(1.54, 0.05),
      );
    });

    test('plasma decays with the metabolism half-life', () {
      for (final entry in {
        CaffeineMetabolism.fast: (from: 4.0, to: 4.0 + 3.5),
        CaffeineMetabolism.normal: (from: 4.0, to: 4.0 + 4.5),
        CaffeineMetabolism.slow: (from: 4.0, to: 4.0 + 7.0),
      }.entries) {
        final from = SleepCaffeine.concentrationAt(
          doses: const [CaffeineDose(atH: 0, mg: 80)],
          atH: entry.value.from,
          metabolism: entry.key,
        );
        final to = SleepCaffeine.concentrationAt(
          doses: const [CaffeineDose(atH: 0, mg: 80)],
          atH: entry.value.to,
          metabolism: entry.key,
        );
        expect(to / from, closeTo(0.5, 2e-3), reason: '${entry.key} half-life');
      }
    });

    test('doses taken in the future do not contribute', () {
      final withoutFuture = SleepCaffeine.concentrationAt(
        doses: const [CaffeineDose(atH: 0, mg: 80)],
        atH: 2,
        metabolism: CaffeineMetabolism.normal,
      );
      final withFuture = SleepCaffeine.concentrationAt(
        doses: const [CaffeineDose(atH: 0, mg: 80), CaffeineDose(atH: 5, mg: 80)],
        atH: 2,
        metabolism: CaffeineMetabolism.normal,
      );
      expect(withFuture, closeTo(withoutFuture, 1e-12));
    });

    test('repeated doses superpose linearly', () {
      final single = SleepCaffeine.concentrationAt(
        doses: const [CaffeineDose(atH: 0, mg: 40)],
        atH: 6,
        metabolism: CaffeineMetabolism.normal,
      );
      final doubled = SleepCaffeine.concentrationAt(
        doses: const [CaffeineDose(atH: 0, mg: 40), CaffeineDose(atH: 0, mg: 40)],
        atH: 6,
        metabolism: CaffeineMetabolism.normal,
      );
      expect(doubled, closeTo(2 * single, 1e-12));
    });
  });

  group('input validation guards', () {
    test('negative/non-finite inputs fail loudly instead of producing invalid PK/alertness', () {
      expect(() => SleepCaffeine.volumeOfDistributionL(0), throwsArgumentError);
      expect(() => SleepCaffeine.advanceS(0.5, false, -0.1), throwsArgumentError);
      expect(() => SleepCaffeine.effectiveSleepPressure(0.5, -1), throwsArgumentError);
      expect(() => SleepCaffeine.recommendedDoseMg(0), throwsArgumentError);
      expect(
        () => SleepCaffeine.advanceSModulated(0.5, true, 0.1, caffeineMgL: -1),
        throwsArgumentError,
      );
      expect(
        () => SleepCaffeine.advanceSleepInertia(
          0.2,
          asleep: false,
          justWokeFromLongSleep: false,
          dtH: -1,
        ),
        throwsArgumentError,
      );
      expect(
        () => SleepCaffeine.effectiveAlertness(baseAlertnessValue: 0.5, caffeineMgL: -1),
        throwsArgumentError,
      );
      expect(
        () => SleepCaffeine.concentrationAt(
          doses: const [],
          atH: double.nan,
          metabolism: CaffeineMetabolism.normal,
        ),
        throwsArgumentError,
      );
      expect(
        () => SleepCaffeine.concentrationAt(
          doses: const [CaffeineDose(atH: 0, mg: -1)],
          atH: 1,
          metabolism: CaffeineMetabolism.normal,
        ),
        throwsArgumentError,
      );
      expect(
        () =>
            SleepCaffeine.hoursToResidualFraction(doseMg: 0, metabolism: CaffeineMetabolism.normal),
        throwsArgumentError,
      );
      expect(
        () => SleepCaffeine.hoursToResidualFraction(
          doseMg: 80,
          metabolism: CaffeineMetabolism.normal,
          fraction: 0,
        ),
        throwsArgumentError,
      );
    });
  });

  group('caffeine cutoff rule (FR-13)', () {
    test('80 mg reaches <= 25% of peak at ~10.9 h for NORMAL', () {
      expect(
        SleepCaffeine.hoursToResidualFraction(doseMg: 80, metabolism: CaffeineMetabolism.normal),
        closeTo(10.9, 0.6),
      );
    });

    test('the <= 25% cutoff is earlier for FAST and later for SLOW', () {
      final fast = SleepCaffeine.hoursToResidualFraction(
        doseMg: 80,
        metabolism: CaffeineMetabolism.fast,
      );
      final normal = SleepCaffeine.hoursToResidualFraction(
        doseMg: 80,
        metabolism: CaffeineMetabolism.normal,
      );
      final slow = SleepCaffeine.hoursToResidualFraction(
        doseMg: 80,
        metabolism: CaffeineMetabolism.slow,
      );
      expect(fast, closeTo(8.8, 0.6));
      expect(slow, closeTo(16.0, 0.8));
      expect(fast, lessThan(normal));
      expect(normal, lessThan(slow));
      // FR-13's minimum-6-hours floor is always satisfied by the 25% rule.
      expect(fast, greaterThan(SleepCaffeine.minimumCutoffH));
    });

    test('at the 15% cutoff the model indeed reports 15% of peak', () {
      for (final metabolism in CaffeineMetabolism.values) {
        final hours = SleepCaffeine.hoursToResidualFraction(doseMg: 80, metabolism: metabolism);
        final peak = SleepCaffeine.singleDosePeakMgL(doseMg: 80, metabolism: metabolism);
        final residual = SleepCaffeine.concentrationAt(
          doses: const [CaffeineDose(atH: 0, mg: 80)],
          atH: hours,
          metabolism: metabolism,
        );
        expect(residual / peak, closeTo(SleepCaffeine.residualFractionTarget, 2e-3));
      }
    });

    test('6 h after 80 mg residual is still ~57% of peak (NORMAL)', () {
      // Spec 2.3's parenthetical "(~6-7 hours prior)" is arithmetically
      // inconsistent with the mandated 5 h half-life: 6 h is 1.2 half-lives,
      // i.e. 43.5% of the dose remains, and ~57% of the (1.4 h) peak. The
      // normative rule in FR-13 is "<= 15% of peak, minimum 6 h prior"; the
      // model implements that rule and reaches 15% at 15.6 h (NORMAL).
      for (final metabolism in CaffeineMetabolism.values) {
        final peak = SleepCaffeine.singleDosePeakMgL(doseMg: 80, metabolism: metabolism);
        final at6h = SleepCaffeine.concentrationAt(
          doses: const [CaffeineDose(atH: 0, mg: 80)],
          atH: 6,
          metabolism: metabolism,
        );
        expect(at6h / peak, greaterThan(0.15));
      }
      final normal = SleepCaffeine.concentrationAt(
        doses: const [CaffeineDose(atH: 0, mg: 80)],
        atH: 6,
        metabolism: CaffeineMetabolism.normal,
      );
      final normalPeak = SleepCaffeine.singleDosePeakMgL(
        doseMg: 80,
        metabolism: CaffeineMetabolism.normal,
      );
      expect(normal / normalPeak, closeTo(0.533, 0.015));
    });

    test('fr13CutoffH enforces the 6 h floor for every metabolism', () {
      for (final metabolism in CaffeineMetabolism.values) {
        expect(
          SleepCaffeine.fr13CutoffH(doseMg: 80, metabolism: metabolism),
          greaterThanOrEqualTo(SleepCaffeine.minimumCutoffH),
          reason: '$metabolism',
        );
      }
    });

    test('fr13CutoffH at the default 15% equals the residual time', () {
      for (final metabolism in CaffeineMetabolism.values) {
        expect(
          SleepCaffeine.fr13CutoffH(doseMg: 80, metabolism: metabolism),
          closeTo(SleepCaffeine.hoursToResidualFraction(doseMg: 80, metabolism: metabolism), 1e-9),
          reason: '$metabolism',
        );
      }
    });

    test('fr13CutoffH floor binds for a lax fraction (90% of peak)', () {
      for (final metabolism in CaffeineMetabolism.values) {
        expect(
          SleepCaffeine.fr13CutoffH(doseMg: 80, metabolism: metabolism, fraction: 0.9),
          closeTo(SleepCaffeine.minimumCutoffH, 1e-12),
          reason: '$metabolism',
        );
      }
    });

    test('fr13CutoffH floor binds when the fraction time is under 6 h', () {
      // Unfloored, 50% of peak is reached before 6 h for FAST metabolizers.
      expect(
        SleepCaffeine.hoursToResidualFraction(
          doseMg: 80,
          metabolism: CaffeineMetabolism.fast,
          fraction: 0.5,
        ),
        lessThan(SleepCaffeine.minimumCutoffH),
      );
      expect(
        SleepCaffeine.fr13CutoffH(doseMg: 80, metabolism: CaffeineMetabolism.fast, fraction: 0.5),
        closeTo(SleepCaffeine.minimumCutoffH, 1e-12),
      );
    });

    test('invalid residual-fraction inputs throw instead of returning a time', () {
      double call({double doseMg = 80, double fraction = 0.15}) =>
          SleepCaffeine.hoursToResidualFraction(
            doseMg: doseMg,
            metabolism: CaffeineMetabolism.normal,
            fraction: fraction,
          );

      expect(() => call(fraction: 0), throwsArgumentError);
      expect(() => call(fraction: 1), throwsArgumentError);
      expect(() => call(fraction: 1.5), throwsArgumentError);
      expect(() => call(fraction: -0.1), throwsArgumentError);
      expect(() => call(doseMg: 0), throwsArgumentError);
      expect(() => call(doseMg: -80), throwsArgumentError);
      // A positive but subnormal-tiny dose underflows to a zero peak.
      expect(() => call(doseMg: 1e-323), throwsArgumentError);
      expect(
        () => SleepCaffeine.fr13CutoffH(
          doseMg: 80,
          metabolism: CaffeineMetabolism.normal,
          fraction: 0,
        ),
        throwsArgumentError,
      );
    });

    test('an unreachable residual fraction throws StateError', () {
      expect(
        () => SleepCaffeine.hoursToResidualFraction(
          doseMg: 80,
          metabolism: CaffeineMetabolism.slow,
          fraction: 1e-200,
        ),
        throwsStateError,
      );
    });

    test('residual ordering at 6 h is FAST < NORMAL < SLOW', () {
      final fractions = CaffeineMetabolism.values.map((metabolism) {
        final peak = SleepCaffeine.singleDosePeakMgL(doseMg: 80, metabolism: metabolism);
        final at6h = SleepCaffeine.concentrationAt(
          doses: const [CaffeineDose(atH: 0, mg: 80)],
          atH: 6,
          metabolism: metabolism,
        );
        return at6h / peak;
      }).toList();
      expect(fractions[0], lessThan(fractions[1]));
      expect(fractions[1], lessThan(fractions[2]));
    });
  });

  group('caffeine pharmacodynamics', () {
    test('constants are calibrated to published adenosine antagonism', () {
      expect(SleepCaffeine.gMax, 0.6);
      expect(SleepCaffeine.ic50MgL, 12.5);
    });

    test('effective sleep pressure is reduced by Emax antagonism', () {
      expect(SleepCaffeine.effectiveSleepPressure(0.8, 0), closeTo(0.8, 1e-12));
      expect(
        SleepCaffeine.effectiveSleepPressure(0.8, SleepCaffeine.ic50MgL),
        closeTo(0.8 * (1 - 0.6 / 2), 1e-12),
      );
      expect(SleepCaffeine.effectiveSleepPressure(0.8, 1000000), closeTo(0.8 * 0.4, 1e-4));
      expect(
        SleepCaffeine.effectiveSleepPressure(0.8, 2),
        greaterThan(SleepCaffeine.effectiveSleepPressure(0.8, 8)),
      );
    });
  });
}
