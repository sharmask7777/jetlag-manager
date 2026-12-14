import 'dart:math' as math;

import 'package:circadian_engine/src/models.dart';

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
  /// Calibrated to 0.6: caffeine attenuates but never abolishes homeostatic
  /// sleep pressure. Puckeridge et al. (2011, J Theor Biol 269:1-14) constrain
  /// the caffeine-induced reduction of the homeostatic drive to well under
  /// 100%; 0.6 is the upper end of their reported range and keeps `S_eff >= 0`.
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

  /// Apparent volume of distribution, 0.6 L/kg (spec §2.3; StatPearls /
  /// Grzegorzewski et al. 2022 systematic review report 0.5-0.75 L/kg).
  static const double volumeOfDistributionLPerKg = 0.6;

  /// Reference adult body weight for the 42 L reference volume.
  static const double defaultBodyWeightKg = 70;

  /// FR-13 cutoff target: residual plasma caffeine at sleep onset.
  static const double residualFractionTarget = 0.15;

  /// FR-13 floor: the cutoff is never placed less than 6 h before sleep.
  static const double minimumCutoffH = 6;

  /// Advances Process S by [dtH] hours.
  ///
  /// [asleep] selects the sleep decay branch; the wake branch saturates at 1.
  static double advanceS(double s, bool asleep, double dtH) {
    if (asleep) {
      return s * math.exp(-dtH / tauSleepH);
    }
    return 1 - (1 - s) * math.exp(-dtH / tauWakeH);
  }

  /// Apparent caffeine distribution volume for [bodyWeightKg], in litres.
  static double volumeOfDistributionL(double bodyWeightKg) =>
      volumeOfDistributionLPerKg * bodyWeightKg;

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
    final ke = eliminationRatePerH(metabolism);
    final vd = volumeOfDistributionL(bodyWeightKg);
    final scale = absorptionRatePerH / (vd * (absorptionRatePerH - ke));
    var total = 0.0;
    for (final dose in doses) {
      final elapsed = atH - dose.atH;
      if (elapsed < 0) {
        continue;
      }
      total +=
          dose.mg * scale * (math.exp(-ke * elapsed) - math.exp(-absorptionRatePerH * elapsed));
    }
    return total;
  }

  /// Time of peak plasma concentration for a single dose, in hours.
  ///
  /// `t_max = ln(ka / ke) / (ka - ke)` for the one-compartment oral model.
  static double singleDosePeakTimeH(CaffeineMetabolism metabolism) {
    final ke = eliminationRatePerH(metabolism);
    if (ke >= absorptionRatePerH) {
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
  static double hoursToResidualFraction({
    required double doseMg,
    required CaffeineMetabolism metabolism,
    double bodyWeightKg = defaultBodyWeightKg,
    double fraction = residualFractionTarget,
  }) {
    final peak = singleDosePeakMgL(
      doseMg: doseMg,
      metabolism: metabolism,
      bodyWeightKg: bodyWeightKg,
    );
    final target = fraction * peak;
    var low = singleDosePeakTimeH(metabolism);
    var high = low + 1;
    while (_residualAt(
          doseMg: doseMg,
          hours: high,
          metabolism: metabolism,
          bodyWeightKg: bodyWeightKg,
        ) >
        target) {
      high += 1;
      if (high > 240) {
        return high;
      }
    }
    for (var i = 0; i < 60; i++) {
      final mid = (low + high) / 2;
      final residual = _residualAt(
        doseMg: doseMg,
        hours: mid,
        metabolism: metabolism,
        bodyWeightKg: bodyWeightKg,
      );
      if (residual > target) {
        low = mid;
      } else {
        high = mid;
      }
    }
    return high;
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
    return s * (1 - gMax * caffeineMgL / (caffeineMgL + ic50MgL));
  }
}
