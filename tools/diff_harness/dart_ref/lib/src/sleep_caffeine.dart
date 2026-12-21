import 'dart:math' as math;

import 'package:circadian_engine_dart_ref/src/models.dart';

/// One oral caffeine dose, taken at [atH] hours from the simulation origin.
class CaffeineDose {
  const new({required this.atH, required this.mg});

  final double atH;
  final double mg;
}

/// Borbély's two-process sleep homeostasis (Process S) coupled to a
/// one-compartment oral caffeine PK/PD model (spec §2.3).
///
/// Process S:
/// * wake: `S(t+dt) = 1 - (1 - S(t)) * exp(-dt / 18.2)`
/// * sleep: `S(t+dt) = S(t) * exp(-dt / 4.2)`
///
/// Caffeine plasma concentration for doses `d_i` at `t_i`:
///
/// ```text
/// C(t) = sum_i d_i * ka / (Vd * (ka - ke)) * (exp(-ke (t - t_i)) - exp(-ka (t - t_i)))
/// ```
///
/// with `ka = 2.0 h^-1`, `ke = ln(2) / halfLife` and `Vd = 0.6 L/kg`.
///
/// Effective sleep pressure: `S_eff = S * (1 - gMax * C / (C + IC50))`.
abstract final class SleepCaffeine {
  /// Maximum fractional reduction of sleep pressure at saturating caffeine.
  ///
  /// Calibrated value 0.6 (a modeling choice, not a published fit): chosen so
  /// typical doses produce a single-digit to ~25% reduction of effective
  /// sleep pressure — at `C = IC50` the reduction is 30%
  /// (`0.6 * C/(C+IC50) = 0.3`), at the 80 mg Cmax (~1.56 mg/L) ~7%, and at a
  /// 450 mg Cmax (~8.8 mg/L) ~25%. No Emax-form bound is claimed from the
  /// literature: Puckeridge et al. (2011, J Theor Biol 269:1-14) model
  /// caffeine through a neuronal-population parameterization, not this Emax
  /// form, so `gMax` is not derived from their results.
  static const double gMax = 0.6;

  /// Plasma caffeine concentration at half-maximal adenosine A1 receptor
  /// occupancy: 12.5 mg/L (Elmenhorst et al., 2012, J Nucl Med 53:1723-1729,
  /// PET IC50 = 12.5 ± 1.5 mg/L, ~67 umol/L).
  static const double ic50MgL = 12.5;

  // --- Process S ------------------------------------------------------------

  /// Time constant of sleep-pressure build-up during wakefulness (spec §2.3).
  static const double tauWakeH = 18.2;

  /// Time constant of sleep-pressure decay during sleep (spec §2.3).
  static const double tauSleepH = 4.2;

  // --- Caffeine PK ----------------------------------------------------------

  /// Oral absorption rate constant (spec §2.3).
  static const double absorptionRatePerH = 2;

  /// Apparent volume of distribution, 0.6 L/kg.
  ///
  /// Literature value (spec §2.3 does not state a Vd): StatPearls' caffeine
  /// monograph reports ~0.6 L/kg in adults, and systematic reviews report a
  /// 0.5-0.75 L/kg range (Grzegorzewski et al. 2022). The adopted 0.6 L/kg
  /// (42 L at 70 kg) is calibrated so that an 80 mg dose peaks at ~1.56 mg/L
  /// at ~1.4 h (NORMAL metabolism).
  static const double volumeOfDistributionLPerKg = 0.6;

  /// Reference adult body weight for the 42 L reference volume.
  static const double defaultBodyWeightKg = 70;

  /// FR-13 cutoff target: residual plasma caffeine at sleep onset (25% of peak).
  static const double residualFractionTarget = 0.25;

  /// FR-13 floor: the cutoff is never placed less than 6 h before sleep.
  /// Enforced by [fr13CutoffH].
  static const double minimumCutoffH = 6;

  /// Upper bound (hours past the peak) of the residual-fraction search in
  /// [hoursToResidualFraction]; beyond it a [StateError] is thrown.
  static const double maxResidualSearchH = 4096;

  /// Advances Process S by [dtH] hours.
  ///
  /// [asleep] selects the sleep decay branch; the wake branch saturates at 1.
  static double advanceS(double s, bool asleep, double dtH) {
    if (!dtH.isFinite || dtH < 0) {
      throw ArgumentError.value(dtH, 'dtH', 'must be finite and >= 0');
    }
    if (asleep) {
      return s * math.exp(-dtH / tauSleepH);
    }
    return 1 - (1 - s) * math.exp(-dtH / tauWakeH);
  }

  /// Apparent caffeine distribution volume for [bodyWeightKg], in litres.
  static double volumeOfDistributionL(double bodyWeightKg) {
    if (!bodyWeightKg.isFinite || bodyWeightKg <= 0) {
      throw ArgumentError.value(bodyWeightKg, 'bodyWeightKg', 'must be finite and positive');
    }
    return volumeOfDistributionLPerKg * bodyWeightKg;
  }

  /// First-order elimination rate `ke = ln(2) / halfLife`, in h^-1.
  static double eliminationRatePerH(CaffeineMetabolism metabolism) =>
      math.log(2) / metabolism.halfLifeH;

  /// Plasma caffeine concentration in mg/L at [atH] hours.
  ///
  /// Doses scheduled after [atH] do not contribute (the sum only runs over
  /// `t_i <= t`).
  static double concentrationAt({
    required List<CaffeineDose> doses,
    required double atH,
    required CaffeineMetabolism metabolism,
    double bodyWeightKg = defaultBodyWeightKg,
  }) {
    if (!atH.isFinite) {
      throw ArgumentError.value(atH, 'atH', 'must be finite');
    }
    final ke = eliminationRatePerH(metabolism);
    final vd = volumeOfDistributionL(bodyWeightKg);
    final scale = (absorptionRatePerH - ke).abs() < 1e-9
        ? 0.0
        : absorptionRatePerH / (vd * (absorptionRatePerH - ke));
    var total = 0.0;
    for (final dose in doses) {
      if (!dose.mg.isFinite || dose.mg < 0 || !dose.atH.isFinite) {
        throw ArgumentError('caffeine doses must have finite non-negative mg and finite atH');
      }
      final elapsed = atH - dose.atH;
      if (elapsed < 0) {
        continue;
      }
      if ((absorptionRatePerH - ke).abs() < 1e-9) {
        total +=
            dose.mg / vd * absorptionRatePerH * elapsed * math.exp(-absorptionRatePerH * elapsed);
      } else {
        total +=
            dose.mg * scale * (math.exp(-ke * elapsed) - math.exp(-absorptionRatePerH * elapsed));
      }
    }
    return total;
  }

  /// Time of peak plasma concentration for a single dose, in hours.
  ///
  /// `t_max = ln(ka / ke) / (ka - ke)` for the one-compartment oral model.
  static double singleDosePeakTimeH(CaffeineMetabolism metabolism) {
    final ke = eliminationRatePerH(metabolism);
    if ((absorptionRatePerH - ke).abs() < 1e-9) {
      return 1.0 / absorptionRatePerH;
    }
    if (ke > absorptionRatePerH) {
      return 0;
    }
    return math.log(absorptionRatePerH / ke) / (absorptionRatePerH - ke);
  }

  /// Peak plasma concentration (Cmax) for one [doseMg] dose, in mg/L.
  static double singleDosePeakMgL({
    required double doseMg,
    required CaffeineMetabolism metabolism,
    double bodyWeightKg = defaultBodyWeightKg,
  }) {
    return concentrationAt(
      doses: [CaffeineDose(atH: 0, mg: doseMg)],
      atH: singleDosePeakTimeH(metabolism),
      metabolism: metabolism,
      bodyWeightKg: bodyWeightKg,
    );
  }

  /// Hours after a [doseMg] dose at which residual plasma falls to [fraction]
  /// of its peak (default: FR-13's 15%).
  ///
  /// The model is unimodal, so the answer is found by bisecting the
  /// monotonically decreasing post-peak branch.
  ///
  /// Error signalling (deliberate choice): invalid inputs throw
  /// [ArgumentError] — a non-positive [doseMg], or a [fraction] outside the
  /// open interval (0, 1). If the residual is still above target after
  /// searching [maxResidualSearchH] hours past the peak, a [StateError] is
  /// thrown rather than returning a bogus time. This function never returns a
  /// placeholder value.
  static double hoursToResidualFraction({
    required double doseMg,
    required CaffeineMetabolism metabolism,
    double bodyWeightKg = defaultBodyWeightKg,
    double fraction = residualFractionTarget,
  }) {
    if (!doseMg.isFinite || doseMg <= 0) {
      throw ArgumentError.value(doseMg, 'doseMg', 'must be finite and positive');
    }
    if (!fraction.isFinite || fraction <= 0 || fraction >= 1) {
      throw ArgumentError.value(fraction, 'fraction', 'must be finite in (0, 1)');
    }
    final peak = singleDosePeakMgL(
      doseMg: doseMg,
      metabolism: metabolism,
      bodyWeightKg: bodyWeightKg,
    );
    if (peak <= 0) {
      throw ArgumentError.value(doseMg, 'doseMg', 'produces no measurable plasma peak');
    }
    final target = fraction * peak;
    final low = singleDosePeakTimeH(metabolism);
    var offset = 1.0;
    while (_residualAt(
          doseMg: doseMg,
          hours: low + offset,
          metabolism: metabolism,
          bodyWeightKg: bodyWeightKg,
        ) >
        target) {
      offset *= 2;
      if (offset > maxResidualSearchH) {
        throw StateError(
          'residual fraction $fraction unreachable within $maxResidualSearchH h past peak',
        );
      }
    }
    var lo = low;
    var hi = low + offset;
    for (var i = 0; i < 60; i++) {
      final mid = (lo + hi) / 2;
      final residual = _residualAt(
        doseMg: doseMg,
        hours: mid,
        metabolism: metabolism,
        bodyWeightKg: bodyWeightKg,
      );
      if (residual > target) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return hi;
  }

  /// FR-13 caffeine cutoff: hours before the next core SLEEP block at which
  /// the last dose must be taken.
  ///
  /// Returns `max([minimumCutoffH], t)` where `t` is the time for residual
  /// plasma to fall to [fraction] of peak (default [residualFractionTarget],
  /// 15%). The 6 h floor is therefore enforced for every metabolism and every
  /// fraction, including non-default ones. Invalid inputs propagate the
  /// [ArgumentError]/[StateError] of [hoursToResidualFraction].
  static double fr13CutoffH({
    required double doseMg,
    required CaffeineMetabolism metabolism,
    double bodyWeightKg = defaultBodyWeightKg,
    double fraction = residualFractionTarget,
  }) {
    final residualTime = hoursToResidualFraction(
      doseMg: doseMg,
      metabolism: metabolism,
      bodyWeightKg: bodyWeightKg,
      fraction: fraction,
    );
    return residualTime < minimumCutoffH ? minimumCutoffH : residualTime;
  }

  static double _residualAt({
    required double doseMg,
    required double hours,
    required CaffeineMetabolism metabolism,
    required double bodyWeightKg,
  }) {
    return concentrationAt(
      doses: [CaffeineDose(atH: 0, mg: doseMg)],
      atH: hours,
      metabolism: metabolism,
      bodyWeightKg: bodyWeightKg,
    );
  }

  /// Effective sleep pressure after adenosine-receptor antagonism.
  static double effectiveSleepPressure(double s, double caffeineMgL) {
    if (!caffeineMgL.isFinite || caffeineMgL < 0) {
      throw ArgumentError.value(caffeineMgL, 'caffeineMgL', 'must be finite and >= 0');
    }
    return s * (1 - gMax * caffeineMgL / (caffeineMgL + ic50MgL));
  }

  // --- Jewett & Kronauer (1999) CPSS Alertness & Sleep Inertia (Module 2D) -

  /// Critical alertness threshold below which `PEAK_FATIGUE` is flagged.
  static const double criticalAlertnessThreshold = 0.45;

  /// Target alertness threshold for caffeine dosing (`A_base < A_target`).
  static const double targetAlertnessThreshold = 0.65;

  /// Sleep-inertia decay time constant (hours, ~27 min).
  static const double tauInertiaH = 0.45;

  /// Recommended "little and often" caffeine dose: 0.6 mg/kg q2h.
  static double recommendedDoseMg(double bodyWeightKg) {
    if (!bodyWeightKg.isFinite || bodyWeightKg <= 0) {
      throw ArgumentError.value(bodyWeightKg, 'bodyWeightKg', 'must be finite and positive');
    }
    return 0.6 * bodyWeightKg;
  }

  /// Lower bound of the recommended "little and often" caffeine dose range: 0.3 mg/kg.
  static double recommendedMinDoseMg(double bodyWeightKg) {
    if (!bodyWeightKg.isFinite || bodyWeightKg <= 0) {
      throw ArgumentError.value(bodyWeightKg, 'bodyWeightKg', 'must be finite and positive');
    }
    return 0.3 * bodyWeightKg;
  }

  /// Advances Process S with circadian sleep-recovery modulation `(1 - 0.1*x)`
  /// and optional caffeine sleep-recovery penalty.
  static double advanceSModulated(
    double s,
    bool asleep,
    double dtH, {
    double oscX = 0.0,
    double caffeineMgL = 0.0,
    double caffeineThreshMgL = 1.0,
  }) {
    if (!dtH.isFinite || dtH < 0 || !oscX.isFinite || !caffeineMgL.isFinite || caffeineMgL < 0) {
      throw ArgumentError('dtH, oscX, and caffeineMgL must be finite with dtH/caffeine >= 0');
    }
    if (!asleep) {
      return 1.0 - (1.0 - s) * math.exp(-dtH / tauWakeH);
    }
    final circMod = (1.0 - 0.1 * oscX).clamp(0.85, 1.15);
    final cafPenalty = caffeineMgL > caffeineThreshMgL
        ? (1.0 - 0.35 * ((caffeineMgL - caffeineThreshMgL) / (caffeineMgL + 1.0))).clamp(0.5, 1.0)
        : 1.0;
    final effectiveTau = tauSleepH / (circMod * cafPenalty);
    return s * math.exp(-dtH / effectiveTau);
  }

  /// Exponentially decaying post-awakening sleep inertia `W(t)` in [0, 1].
  static double advanceSleepInertia(
    double w, {
    required bool asleep,
    required bool justWokeFromLongSleep,
    required double dtH,
  }) {
    if (!dtH.isFinite || dtH < 0) {
      throw ArgumentError.value(dtH, 'dtH', 'must be finite and >= 0');
    }
    if (asleep) {
      return 0;
    }
    final initial = justWokeFromLongSleep ? math.max(w, 0.35) : w;
    return initial * math.exp(-dtH / tauInertiaH);
  }

  /// Skewed Jewett & Kronauer (1999) CPSS circadian alertness waveform.
  ///
  /// Peaks in the late-afternoon/evening Wake Maintenance Zone (`x > 0, xc < 0`)
  /// and reaches its nadir at CBTmin (`x ≈ -1, xc = 0`).
  static double circadianAlertness(double x, double xc, double h) {
    final ac = (0.18 + 0.10 * (1.0 - h)).clamp(0.10, 0.30);
    final psiSkew = (0.97 * x - 0.22 * xc - 0.44 * x * xc).clamp(-1.1, 1.1);
    return ac * psiSkew;
  }

  /// Base alertness `A_base(t) = H(t) + C(x, xc, H) - W(t)` clamped to [0, 1].
  static double baseAlertness({
    required double s,
    required double x,
    required double xc,
    required double sleepInertiaW,
  }) {
    final h = (1.0 - s).clamp(0.0, 1.0);
    final c = circadianAlertness(x, xc, h);
    return (h + c - sleepInertiaW).clamp(0.0, 1.0);
  }

  /// Effective alertness `A_eff(t)` with multiplicative caffeine masking.
  static double effectiveAlertness({
    required double baseAlertnessValue,
    required double caffeineMgL,
  }) {
    if (!caffeineMgL.isFinite || caffeineMgL < 0) {
      throw ArgumentError.value(caffeineMgL, 'caffeineMgL', 'must be finite and >= 0');
    }
    final mask = gMax * caffeineMgL / (caffeineMgL + ic50MgL);
    return (baseAlertnessValue + (1.0 - baseAlertnessValue) * mask).clamp(0.0, 1.0);
  }
}
