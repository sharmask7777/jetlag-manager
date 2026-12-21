import 'dart:math' as math;

import 'package:circadian_engine_dart_ref/src/models.dart';

/// Roenneberg MCTQ sleep-corrected chronotype & social jetlag metrics (Module 1).
class MctqMetrics {
  const new({
    required this.msfH,
    required this.mswH,
    required this.sdWorkH,
    required this.sdFreeH,
    required this.sdWeekH,
    required this.msfScH,
    required this.socialJetlagH,
  });

  final double msfH;
  final double mswH;
  final double sdWorkH;
  final double sdFreeH;
  final double sdWeekH;
  final double msfScH;
  final double socialJetlagH;
}

/// Baseline circadian phase, intrinsic period, and optical modifiers (Module 1).
class BaselinePhaseEstimate {
  const new({
    required this.mctq,
    required this.dlmo0H,
    required this.cbtMin0H,
    required this.sigmaPhi0H,
    required this.tauCH,
    required this.etaAge,
  });

  final MctqMetrics mctq;
  final double dlmo0H;
  final double cbtMin0H;
  final double sigmaPhi0H;
  final double tauCH;
  final double etaAge;
}

double _mod24(double hours) {
  final r = hours % 24.0;
  return r < 0 ? r + 24.0 : r;
}

double _sleepDurationH(int startMin, int endMin) {
  final diff = (endMin - startMin) % 1440;
  return (diff < 0 ? diff + 1440 : diff) / 60.0;
}

double _circDiffH(double a, double b) {
  var d = _mod24(a - b);
  if (d > 12.0) {
    d -= 24.0;
  }
  return d;
}

/// Computes MCTQ MSF, MSW, MSF_sc, and social jetlag from workday/free-day sleep.
MctqMetrics computeMctq(ProfileSnapshot profile) {
  final sdWork = _sleepDurationH(profile.workSleepStartMin, profile.workSleepEndMin);
  final sdFree = _sleepDurationH(profile.freeSleepStartMin, profile.freeSleepEndMin);
  final soWork = profile.workSleepStartMin / 60.0;
  final soFree = profile.freeSleepStartMin / 60.0;
  final msw = _mod24(soWork + sdWork / 2.0);
  final msf = _mod24(soFree + sdFree / 2.0);
  final sdWeek = (5.0 * sdWork + 2.0 * sdFree) / 7.0;
  final msfSc = sdFree > sdWork ? _mod24(msf - 0.5 * (sdFree - sdWeek)) : msf;
  final sjl = _circDiffH(msf, msw).abs();
  return MctqMetrics(
    msfH: msf,
    mswH: msw,
    sdWorkH: sdWork,
    sdFreeH: sdFree,
    sdWeekH: sdWeek,
    msfScH: msfSc,
    socialJetlagH: sjl,
  );
}

/// Maps chronotype / MEQ to intrinsic period tau_c in [23.85, 24.45] h
/// with Duffy et al. (2011) -0.09 h female sex prior.
double estimateTauC(ProfileSnapshot profile) {
  final double baseOffset;
  final meq = profile.meqScore;
  if (meq != null) {
    final norm = ((50 - meq) / 35.0).clamp(-1.0, 1.0);
    baseOffset = norm * 0.25;
  } else {
    baseOffset = profile.chronotype.tauOffsetH * (0.25 / 0.15);
  }
  final sexPrior = switch (profile.sex) {
    Sex.female => -0.09,
    Sex.male => 0.0,
    Sex.otherUnspecified => -0.045,
  };
  return (24.18 + baseOffset + sexPrior).clamp(23.85, 24.45);
}

/// Age-adjusted ocular transmittance factor in [0.35, 1.0] (1.0 <= 35y, 0.40 at 70y).
double estimateEtaAge(int ageYears) {
  if (ageYears <= 35) {
    return 1;
  }
  final raw = 1.0 - 0.60 * ((ageYears - 35) / 35.0);
  return math.max(0.35, raw);
}

/// Estimates baseline DLMO_0, CBTmin_0, sigma_phi_0, tau_c, and eta_age (Module 1).
BaselinePhaseEstimate estimateBaselinePhase(ProfileSnapshot profile) {
  final mctq = computeMctq(profile);
  // When free-day sleep reflects catch-up oversleep (SD_f > SD_w), derive wake
  // from sleep-corrected MSF_sc so oversleep does not bias DLMO late.
  final rawWakeFree = mctq.sdFreeH > mctq.sdWorkH
      ? _mod24(mctq.msfScH + 0.5 * mctq.sdWeekH)
      : profile.freeSleepEndMin / 60.0;
  // A linear 0.8 slope is not 24 h-periodic, so the regression has one
  // canonical branch cut. Shift post-15:00 wakes back a day so the cut sits
  // at 15:00 and the regression is continuous across midnight and 02:00.
  // The residual ~4.8 h step at 15:00 is an accepted domain limitation
  // outside the fitted habitual wake range (<=15:00).
  final canonicalWake = rawWakeFree > 15.0 ? rawWakeFree - 24.0 : rawWakeFree;
  final dlmo0 = _mod24(0.80 * canonicalWake + 15.17);
  final cbtMin0 = _mod24(dlmo0 + 7.0);
  final sigmaPhi0 = mctq.socialJetlagH > 2.0 ? 2.0 : 1.5;
  return BaselinePhaseEstimate(
    mctq: mctq,
    dlmo0H: dlmo0,
    cbtMin0H: cbtMin0,
    sigmaPhi0H: sigmaPhi0,
    tauCH: estimateTauC(profile),
    etaAge: estimateEtaAge(profile.ageYears),
  );
}
