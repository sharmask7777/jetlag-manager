import 'dart:math' as math;

import 'package:circadian_engine/src/models.dart';

/// Forger-Jewett-Kronauer (1999) simplified van der Pol circadian oscillator
/// with retinal photoreceptor preprocessing (Process L), as specified in
/// spec §2.1.
///
/// Equations (state `x`, `xc`, `n`; light drive `B`; melatonin drive `M`):
///
/// ```text
/// dx/dt   = (pi/12) * (xc + B + eta * M)
/// dxc/dt  = (pi/12) * (mu * (xc - 4/3 xc^3) - x * ((24/(0.99669 tau_x))^2 + k B) + xi * M)
/// dn/dt   = 60 * (alpha(I) * (1 - n) - beta * n)
/// B       = G * alpha(I) * (1 - n) * (1 - 0.4 x) * (1 - 0.4 xc)
/// alpha(I)= alpha0 * (I / I0)^p   (0 in darkness / during SLEEP)
/// ```
///
/// Integration is fixed-step RK4 at [integrationStepH] (0.1 h). Callers MUST
/// step with `dtH <= integrationStepH` ([step] throws [ArgumentError]
/// otherwise); subdivide larger decision slots into 0.1 h steps themselves.
///
/// CBTmin corresponds to phase `atan2(xc, x) = pi`, i.e. `x ≈ -1`, `xc = 0`.
class JfkOscillator {
  const new({required this.tauXh});

  /// Intrinsic period `tau_x` in hours (24.2 h ± 0.15 h by chronotype).
  final double tauXh;

  // --- Published constants (spec §2.1, Forger-Jewett-Kronauer 1999) ---------

  /// Oscillator stiffness.
  static const double mu = 0.23;

  /// Light-drive gain in the complementary equation.
  static const double k = 0.55;

  /// Photoreceptor activation rate at [i0Lux], in min^-1.
  static const double alpha0PerMin = 0.05;

  /// Photoreceptor recycling rate, in min^-1.
  static const double betaPerMin = 0.0075;

  /// Reference illuminance for Process L.
  static const double i0Lux = 9500;

  /// Stevens-like exponent of the light activation curve.
  static const double p = 0.5;

  /// Photoreceptor drive gain.
  static const double g = 33.75;

  /// Period correction factor `f` in the intrinsic frequency term.
  static const double periodCorrection = 0.99669;

  /// Phase sensitivity coefficients `b` in the photic-drive modulator.
  static const double sensitivityX = 0.4;
  static const double sensitivityXc = 0.4;

  /// Fixed RK4 step in hours (6 minutes).
  static const double integrationStepH = 0.1;

  // --- Melatonin coupling (gap constants; design §9a) -----------------------

  /// Coupling of the melatonin receptor drive `M` into `dx/dt`.
  ///
  /// St. Hilaire et al. (2007, J Theor Biol 247:583-599) add a non-photic
  /// drive to the Kronauer-form oscillator; Breslow et al. (2013, J Biol
  /// Rhythms 28:79-89, Table 2) fit `eta = 0.04` and `zeta = 0.54`, entering
  /// the equations as `-eta*M` and `-zeta*M`. The spec's simplified JFK form
  /// has the same physical drive direction, so the gains are signed here and
  /// the spec's `+ eta*M` / `+ xi*M` structure is preserved.
  ///
  /// Magnitudes are calibrated to 12x Breslow's fitted values
  /// (`eta = -0.48`, `xi = -6.48`); this is a calibration to an observable,
  /// not a published fit. Breslow explored `eta`/`zeta` over a joint ±10x
  /// sweep (`eta` in [0.004, 0.4], `zeta` in [0.054, 5.4]); the values used
  /// here (0.48, 6.48) EXCEED that sweep and are not claimed to lie within
  /// it. Rationale: the simplified JFK oscillator has no gamma-cubic
  /// stiffness term and therefore a lower phase sensitivity than the
  /// Kronauer form; with Breslow's raw gains a 3 x 3 mg course shifts phase
  /// by only ~0.12 h. The 12x scale is calibrated to the Burgess et al.
  /// (2008, J Physiol 586:639-647) PRC observable (empirical peaks: 1.8 h
  /// advance, 1.3 h delay) and reproduces its amplitude in this oscillator
  /// form (measured with this implementation: 1.22 h advance peak at 14:00,
  /// 1.22 h delay peak at 02:00, 0.72 h for an 18:00 dose, 0.45 h for an
  /// 08:00 dose over 3 daily 3 mg doses).
  static const double melatoninXGain = -0.48;

  /// Coupling of the melatonin receptor drive `M` into `dxc/dt`
  /// (see [melatoninXGain] for provenance and calibration).
  static const double melatoninXcGain = -6.48;

  /// Photoreceptor activation rate `alpha(I)` in min^-1.
  static double activationRate(double lightLux) {
    if (lightLux <= 0) {
      return 0;
    }
    return alpha0PerMin * math.pow(lightLux / i0Lux, p).toDouble();
  }

  /// Photic drive `B` for [state] under [lightLux], in oscillator units.
  ///
  /// Exposed so the melatonin model and solver can reuse the exact drive that
  /// the oscillator sees (endogenous melatonin suppression uses `1 - m*B`).
  static double lightDrive(EngineState state, double lightLux) {
    final alpha = activationRate(lightLux);
    return g *
        alpha *
        (1 - state.n) *
        (1 - sensitivityX * state.x) *
        (1 - sensitivityXc * state.xc);
  }

  /// Advances the oscillator by [dtH] hours under constant [lightLux] and a
  /// constant melatonin receptor drive [melatoninEffect] (`M`, 0..~0.0195).
  ///
  /// **Step-size contract (enforced):** callers MUST pass `dtH <=`
  /// [integrationStepH] (0.1 h); larger or negative [dtH] throws
  /// [ArgumentError]. [lightLux] and [melatoninEffect] are frozen for the
  /// whole step.
  ///
  /// **SLEEP contract (caller obligation):** during SLEEP slots callers MUST
  /// pass `lightLux = 0` — the spec's `alpha = 0` in SLEEP (eyelids closed) is
  /// realised by the caller, since this method has no sleep flag.
  ///
  /// Only `x`, `xc` and `n` change; Process S, caffeine and melatonin
  /// compartments are preserved.
  EngineState step(EngineState state, double lightLux, double dtH, double melatoninEffect) {
    if (dtH < 0 || dtH > integrationStepH) {
      throw ArgumentError.value(
        dtH,
        'dtH',
        'must be in [0, $integrationStepH] h; subdivide larger slots into <=0.1 h steps',
      );
    }
    var current = state;
    var remaining = dtH;
    while (remaining > 1e-12) {
      final h = remaining < integrationStepH ? remaining : integrationStepH;
      current = _rk4(current, lightLux, h, melatoninEffect);
      remaining -= h;
    }
    return current;
  }

  EngineState _rk4(EngineState s, double lightLux, double h, double m) {
    final k1 = _derivative(s.x, s.xc, s.n, lightLux, m);
    final k2 = _derivative(
      s.x + h / 2 * k1.dx,
      s.xc + h / 2 * k1.dxc,
      s.n + h / 2 * k1.dn,
      lightLux,
      m,
    );
    final k3 = _derivative(
      s.x + h / 2 * k2.dx,
      s.xc + h / 2 * k2.dxc,
      s.n + h / 2 * k2.dn,
      lightLux,
      m,
    );
    final k4 = _derivative(s.x + h * k3.dx, s.xc + h * k3.dxc, s.n + h * k3.dn, lightLux, m);
    return s.copyWith(
      x: s.x + h / 6 * (k1.dx + 2 * k2.dx + 2 * k3.dx + k4.dx),
      xc: s.xc + h / 6 * (k1.dxc + 2 * k2.dxc + 2 * k3.dxc + k4.dxc),
      n: s.n + h / 6 * (k1.dn + 2 * k2.dn + 2 * k3.dn + k4.dn),
    );
  }

  ({double dx, double dxc, double dn}) _derivative(
    double x,
    double xc,
    double n,
    double lightLux,
    double m,
  ) {
    final alpha = activationRate(lightLux);
    final b = g * alpha * (1 - n) * (1 - sensitivityX * x) * (1 - sensitivityXc * xc);
    final frequency = math.pow(24 / (periodCorrection * tauXh), 2).toDouble();
    final dx = math.pi / 12 * (xc + b + melatoninXGain * m);
    final dxc =
        math.pi /
        12 *
        (mu * (xc - 4 / 3 * xc * xc * xc) - x * (frequency + k * b) + melatoninXcGain * m);
    final dn = 60 * (alpha * (1 - n) - betaPerMin * n);
    return (dx: dx, dxc: dxc, dn: dn);
  }
}
