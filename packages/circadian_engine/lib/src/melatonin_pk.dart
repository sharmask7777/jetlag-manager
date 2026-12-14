import 'dart:math' as math;

import 'package:circadian_engine/src/models.dart';

/// Three-compartment melatonin pharmacokinetic/pharmacodynamic model
/// (St. Hilaire et al., 2007, J Pineal Res 43:294-304; Breslow et al., 2013,
/// J Biol Rhythms 28:79-89), as specified in spec §2.2.
///
/// ```text
/// dH3/dt = -beta_AP * H3 + bolus(t)                 (oral absorption site)
/// dH1/dt = -beta_IP * H1 + A(phi) * (1 - m B)       (pineal)
/// dH2/dt =  beta_IP * H1 - beta_CP * H2 + beta_AP * H3  (plasma)
/// M(H2)  =  M_max / (1 + exp((H_sat - H2) / sigma))
/// ```
///
/// [step] freezes `A(phi)` and the light drive `B` over the requested interval
/// (operator splitting at 0.1 h), matching the solver's fixed-step integration.
class MelatoninPk {
  const new();

  // --- Published PK constants (Breslow 2013 Table 2, s^-1 -> h^-1) ----------

  /// Pineal infusion rate `beta_IP` = 7.83e-4 s^-1.
  static const double betaIpPerH = 2.8188;

  /// Plasma clearance rate `beta_CP` = 3.35e-4 s^-1 (t1/2 ≈ 35 min).
  static const double betaCpPerH = 1.206;

  /// Oral absorption rate `beta_AP`, calibrated to the spec's immediate-release
  /// profile (peak 45-60 min). Breslow's gelatin preparations bracket this:
  /// Aldhous (6.67e-4 s^-1) peaks at ~35 min, Wyatt (1.62e-4 s^-1) at ~70 min;
  /// 1.4 h^-1 (= 3.89e-4 s^-1) sits between them and yields a 46 min peak.
  static const double betaApPerH = 1.4;

  /// Maximum melatonin receptor drive.
  static const double mMax = 0.019513;

  /// Plasma concentration at half-maximal receptor drive: 200 pg/mL.
  static const double hSatPmolPerL = 861;

  /// Sigmoid steepness.
  static const double sigmaPmolPerL = 50;

  /// Light suppression gain `m` in `(1 - m B)` (St. Hilaire 2007 best fit).
  static const double lightSuppressionM = 7;

  /// Maximum pineal synthesis rate, pmol/L/h (St. Hilaire 2007: A = 4.834
  /// pmol/L/min).
  static const double endogenousPeakPmolPerLPerH = 290.04;

  /// Fraction of an oral dose reaching the bloodstream after first-pass
  /// metabolism (Breslow 2013: epsilon = 0.10 for gelatin capsules).
  static const double oralBioavailability = 0.1;

  /// Apparent distribution volume used to convert dose mass to concentration.
  ///
  /// Breslow converts mass to concentration through a 5 L blood volume; that
  /// conversion does not reproduce the paper's own reported Cmax values
  /// (0.3 mg -> ~5e2 pmol/L, 5 mg -> ~1e4 pmol/L). 100 L is the effective
  /// volume that reproduces those published peaks with epsilon = 0.10 and the
  /// [betaApPerH] absorption rate.
  static const double apparentVolumeL = 100;

  /// Melatonin molar mass conversion: 1 mg/L = 4.305e6 pmol/L.
  static const double pmolPerLitrePerMgPerLitre = 4305000;

  /// DLMO lead over CBTmin (spec §2.2: melatonin synthesis turns on ~7 h
  /// before CBTmin).
  static const double dlmoLeadH = 7;

  /// Duration of the nightly synthesis window (Burgess 2008: DLMO-DLMOff
  /// interval 11.0 ± 1.4 h; 10 h keeps the modelled offset inside that band).
  static const double synthesisDurationH = 10;

  /// Fixed RK4 step in hours.
  static const double integrationStepH = 0.1;

  /// Absorption-compartment bolus (pmol/L) produced by an oral [doseMg] dose.
  static double bolusH3PmolPerL(double doseMg) =>
      doseMg * oralBioavailability * pmolPerLitrePerMgPerLitre / apparentVolumeL;

  /// Pineal synthesis rate `A(phi)` in pmol/L/h for oscillator phase
  /// [phaseRad].
  ///
  /// Synthesis is on for [synthesisDurationH] hours starting [dlmoLeadH] hours
  /// before CBTmin (phase pi). In this phase convention phase decreases with
  /// time, so the window opens at `pi + 2*pi*7/24` and closes 10 h later.
  static double endogenousSynthesisPmolPerLPerH(double phaseRad) {
    const onsetPhase = (math.pi + 2 * math.pi * dlmoLeadH / 24) % (2 * math.pi);
    final elapsed = (onsetPhase - phaseRad) % (2 * math.pi);
    const window = 2 * math.pi * synthesisDurationH / 24;
    return elapsed < window ? endogenousPeakPmolPerLPerH : 0;
  }

  /// Melatonin receptor drive `M(H2)` in [0, [mMax]].
  double effect(double h2PmolPerL) =>
      mMax / (1 + math.exp((hSatPmolPerL - h2PmolPerL) / sigmaPmolPerL));

  /// Advances the melatonin compartments by [dtH] hours.
  ///
  /// [lightDrive] is the oscillator's photic drive `B` at the current state
  /// (see `JfkOscillator.lightDrive`). An [oralDoseMg] bolus is added to `H3`
  /// at the start of the interval. Only the three melatonin compartments
  /// change; the oscillator, Process S and caffeine are preserved.
  EngineState step(
    EngineState state, {
    required double dtH,
    required double lightDrive,
    double oralDoseMg = 0,
  }) {
    var h1 = state.melatoninH1;
    var h2 = state.melatoninH2;
    var h3 = state.melatoninH3 + bolusH3PmolPerL(oralDoseMg);
    final suppression = 1 - lightSuppressionM * lightDrive;
    final synthesis =
        endogenousSynthesisPmolPerLPerH(state.phaseRad) * (suppression > 0 ? suppression : 0);
    var remaining = dtH;
    while (remaining > 1e-12) {
      final h = remaining < integrationStepH ? remaining : integrationStepH;
      final k1 = _derivative(h1, h2, h3, synthesis);
      final k2 = _derivative(
        h1 + h / 2 * k1.dh1,
        h2 + h / 2 * k1.dh2,
        h3 + h / 2 * k1.dh3,
        synthesis,
      );
      final k3 = _derivative(
        h1 + h / 2 * k2.dh1,
        h2 + h / 2 * k2.dh2,
        h3 + h / 2 * k2.dh3,
        synthesis,
      );
      final k4 = _derivative(h1 + h * k3.dh1, h2 + h * k3.dh2, h3 + h * k3.dh3, synthesis);
      h1 += h / 6 * (k1.dh1 + 2 * k2.dh1 + 2 * k3.dh1 + k4.dh1);
      h2 += h / 6 * (k1.dh2 + 2 * k2.dh2 + 2 * k3.dh2 + k4.dh2);
      h3 += h / 6 * (k1.dh3 + 2 * k2.dh3 + 2 * k3.dh3 + k4.dh3);
      remaining -= h;
    }
    return state.copyWith(melatoninH1: h1, melatoninH2: h2, melatoninH3: h3);
  }

  static ({double dh1, double dh2, double dh3}) _derivative(
    double h1,
    double h2,
    double h3,
    double synthesis,
  ) {
    final dh1 = -betaIpPerH * h1 + synthesis;
    final dh2 = betaIpPerH * h1 - betaCpPerH * h2 + betaApPerH * h3;
    final dh3 = -betaApPerH * h3;
    return (dh1: dh1, dh2: dh2, dh3: dh3);
  }
}
