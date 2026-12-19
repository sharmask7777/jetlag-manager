import 'dart:math' as math;

import 'package:circadian_engine_dart_ref/src/models.dart';

/// Backward-compatible alias for [CircadianOscillator].
typedef JfkOscillator = CircadianOscillator;

/// St. Hilaire (2007b) 7th-order limit-cycle circadian pacemaker coupled with
/// CIE S 026 melanopic EDI retinal phototransduction (Process L) and
/// non-photic sleep-wake drive `N_s` (Module 2).
///
/// Integration decouples the 15-min control grid from ODE stepping:
/// * `n(t)` advances via its exact closed-form exponential over each sub-step
///   to eliminate stiffness at high lux (`tau_n ≈ 3.1 min`).
/// * `(x, xc)` advance via 4th-order Runge-Kutta (RK4) at [integrationStepH]
///   (`0.05 h` = 3 min).
class CircadianOscillator {
  const new({required this.tauXh})
    : assert(tauXh > 0 && tauXh < double.infinity, 'tauXh must be positive and finite');

  /// Intrinsic period `tau_c` in hours.
  final double tauXh;

  // --- St. Hilaire (2007b) + CIE S 026 constants ----------------------------

  static const double mu = 0.13;
  static const double q = 1.0 / 3.0;
  static const double k = 0.55;
  static const double alpha0PerMin = 0.1;
  static const double betaPerMin = 0.007;
  static const double i0Lux = 9500;
  static const double i1Lux = 100;
  static const double p = 0.5;
  static const double g = 37;
  static const double periodCorrection = 0.99729;
  static const double sensitivityX = 0.4;
  static const double sensitivityXc = 0.4;

  /// Fixed RK4 sub-step in hours (3 minutes).
  static const double integrationStepH = 0.05;

  /// Dual-component melatonin coupling gains calibrated to the 7th-order
  /// limit-cycle PRC (advance peak 3-5 h pre-DLMO, delay peak 12-14 h post-DLMO).
  static const double melatoninXGain = -0.48;
  static const double melatoninXcGain = -6.48;

  /// Converts ambient photopic lux to effective retinal melanopic EDI (CIE S 026).
  static double effectiveMelanopicLux({
    required double ambientLux,
    required bool asleep,
    bool hasBlackoutMask = false,
    double etaAge = 1.0,
    double etaLens = 1.0,
    double kappaSpec = 1.0,
  }) {
    if (!ambientLux.isFinite ||
        !etaAge.isFinite ||
        !etaLens.isFinite ||
        !kappaSpec.isFinite ||
        etaAge < 0 ||
        etaLens < 0 ||
        kappaSpec < 0) {
      throw ArgumentError('optical inputs must be finite and non-negative');
    }
    if (ambientLux <= 0) {
      return 0;
    }
    if (asleep) {
      return hasBlackoutMask ? 0 : 0.01 * etaAge * kappaSpec * ambientLux;
    }
    return etaAge * etaLens * kappaSpec * ambientLux;
  }

  /// Saturating dim-light photoreceptor activation rate `alpha(I_eff)` in min^-1.
  static double activationRate(double effectiveLux) {
    if (!effectiveLux.isFinite) {
      throw ArgumentError.value(effectiveLux, 'effectiveLux', 'must be finite');
    }
    if (effectiveLux <= 0) {
      return 0;
    }
    return alpha0PerMin *
        math.pow(effectiveLux / i0Lux, p).toDouble() *
        (effectiveLux / (effectiveLux + i1Lux));
  }

  /// Photic drive `B` for [state] under [effectiveLux].
  static double lightDrive(EngineState state, double effectiveLux) {
    final alpha = activationRate(effectiveLux);
    return g *
        alpha *
        (1.0 - state.n) *
        (1.0 - sensitivityX * state.x) *
        (1.0 - sensitivityXc * state.xc);
  }

  /// Exact closed-form exponential update for photoreceptor state `n(t)`.
  static double advancePhotoreceptorExact(double n, double effectiveLux, double dtH) {
    final alpha = activationRate(effectiveLux);
    final rate = alpha + betaPerMin;
    if (rate <= 0) {
      return n;
    }
    final nInf = alpha / rate;
    return nInf + (n - nInf) * math.exp(-60.0 * rate * dtH);
  }

  static double _tanh(double z) {
    final e2 = math.exp(2.0 * z.clamp(-20.0, 20.0));
    return (e2 - 1.0) / (e2 + 1.0);
  }

  static double nonPhoticDrive(double xc, bool? asleep) {
    if (asleep == null) {
      return 0;
    }
    final uSleep = asleep ? 1.0 : 0.0;
    return 0.032 * (1.0 / 3.0 - uSleep) * (1.0 - _tanh(10.0 * xc));
  }

  /// Advances `(x, xc, n)` by [dtH] hours (subdivided into <= 0.05 h steps).
  /// Passing `asleep == null` runs pure photic/dark dynamics without sleep-wake
  /// non-photic bias (free-running protocol).
  EngineState step(
    EngineState state,
    double effectiveLux,
    double dtH,
    double melatoninEffect, {
    bool? asleep,
  }) {
    if (!tauXh.isFinite || tauXh <= 0) {
      throw ArgumentError.value(tauXh, 'tauXh', 'must be finite and positive');
    }
    if (!effectiveLux.isFinite || effectiveLux < 0) {
      throw ArgumentError.value(effectiveLux, 'effectiveLux', 'must be finite and >= 0');
    }
    if (!melatoninEffect.isFinite) {
      throw ArgumentError.value(melatoninEffect, 'melatoninEffect', 'must be finite');
    }
    if (!dtH.isFinite || dtH < 0 || dtH > 0.25) {
      throw ArgumentError.value(dtH, 'dtH', 'must be in [0, 0.25] h');
    }
    var current = state;
    var remaining = dtH;
    while (remaining > 1e-12) {
      final h = remaining < integrationStepH ? remaining : integrationStepH;
      current = _stepSub(current, effectiveLux, h, melatoninEffect, asleep);
      remaining -= h;
    }
    return current;
  }

  EngineState _stepSub(EngineState s, double effectiveLux, double h, double m, bool? asleep) {
    final alpha = activationRate(effectiveLux);
    final nMid = advancePhotoreceptorExact(s.n, effectiveLux, h / 2);
    final nextN = advancePhotoreceptorExact(s.n, effectiveLux, h);
    final bHat0 = g * alpha * (1.0 - s.n);
    final bHatMid = g * alpha * (1.0 - nMid);
    final bHatEnd = g * alpha * (1.0 - nextN);
    final k1 = _derivative(s.x, s.xc, bHat0, m, asleep);
    final k2 = _derivative(s.x + h / 2 * k1.dx, s.xc + h / 2 * k1.dxc, bHatMid, m, asleep);
    final k3 = _derivative(s.x + h / 2 * k2.dx, s.xc + h / 2 * k2.dxc, bHatMid, m, asleep);
    final k4 = _derivative(s.x + h * k3.dx, s.xc + h * k3.dxc, bHatEnd, m, asleep);
    return s.copyWith(
      x: s.x + h / 6 * (k1.dx + 2 * k2.dx + 2 * k3.dx + k4.dx),
      xc: s.xc + h / 6 * (k1.dxc + 2 * k2.dxc + 2 * k3.dxc + k4.dxc),
      n: nextN,
    );
  }

  ({double dx, double dxc}) _derivative(double x, double xc, double bHat, double m, bool? asleep) {
    final b = bHat * (1.0 - sensitivityX * x) * (1.0 - sensitivityXc * xc);
    final ns = nonPhoticDrive(xc, asleep);
    final freq = math.pow(24.0 / (periodCorrection * tauXh), 2).toDouble();
    final x3 = x * x * x;
    final x7 = x3 * x3 * x;
    final dx =
        (math.pi / 12.0) *
        (xc + mu * (x / 3.0 + 4.0 * x3 / 3.0 - 256.0 * x7 / 105.0) + b + ns + melatoninXGain * m);
    final dxc = (math.pi / 12.0) * (q * b * xc - (freq + k * b) * x + melatoninXcGain * m);
    return (dx: dx, dxc: dxc);
  }
}
