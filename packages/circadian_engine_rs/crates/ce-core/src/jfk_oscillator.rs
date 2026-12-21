//! St. Hilaire (2007b) 7th-order limit-cycle circadian pacemaker coupled with
//! CIE S 026 melanopic EDI retinal phototransduction (Process L) and
//! non-photic sleep-wake drive `N_s` (Module 2).

use core::f64::consts::PI;

use ce_types::{EngineError, EngineState};

/// St. Hilaire (2007b) 7th-order limit-cycle circadian pacemaker.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CircadianOscillator {
    /// Intrinsic period `tau_c` in hours.
    pub tau_xh: f64,
}

/// Backward-compatible alias for [`CircadianOscillator`].
pub type JfkOscillator = CircadianOscillator;

/// Derivative pair `(dx, dxc)` for the JFK limit-cycle oscillator.
#[derive(Debug, Clone, Copy)]
struct OscillatorDerivative {
    /// Rate of change of `x`.
    dx: f64,
    /// Rate of change of `xc`.
    dxc: f64,
}

impl CircadianOscillator {
    /// St. Hilaire (2007b) van der Pol stiffness parameter `mu`.
    pub const MU: f64 = 0.13;
    /// St. Hilaire (2007b) harmonic coupling `q`.
    pub const Q: f64 = 1.0 / 3.0;
    /// St. Hilaire (2007b) photic period modulation `k`.
    pub const K: f64 = 0.55;
    /// Photoreceptor activation rate constant `alpha_0` in min^-1.
    pub const ALPHA0_PER_MIN: f64 = 0.1;
    /// Photoreceptor recovery rate constant `beta` in min^-1.
    pub const BETA_PER_MIN: f64 = 0.007;
    /// Half-saturation irradiance `I_0` in lux.
    pub const I0_LUX: f64 = 9500.0;
    /// Dim-light offset irradiance `I_1` in lux.
    pub const I1_LUX: f64 = 100.0;
    /// Photoreceptor power-law exponent `p`.
    pub const P: f64 = 0.5;
    /// Photic drive gain `G`.
    pub const G: f64 = 37.0;
    /// Period correction factor `0.99729`.
    pub const PERIOD_CORRECTION: f64 = 0.99729;
    /// Sensitivity of photic drive to `x`.
    pub const SENSITIVITY_X: f64 = 0.4;
    /// Sensitivity of photic drive to `xc`.
    pub const SENSITIVITY_XC: f64 = 0.4;
    /// Fixed RK4 sub-step in hours (3 minutes).
    pub const INTEGRATION_STEP_H: f64 = 0.05;
    /// Melatonin coupling gain on `x`.
    pub const MELATONIN_X_GAIN: f64 = -0.48;
    /// Melatonin coupling gain on `xc`.
    pub const MELATONIN_XC_GAIN: f64 = -6.48;

    /// Creates a new [`CircadianOscillator`] with intrinsic period `tau_xh` (h).
    ///
    /// # Errors
    /// Returns [`EngineError::InvalidArgument`] if `tau_xh` is not finite and positive.
    pub fn new(tau_xh: f64) -> Result<Self, EngineError> {
        if !tau_xh.is_finite() || tau_xh <= 0.0 {
            return Err(EngineError::InvalidArgument);
        }
        Ok(Self { tau_xh })
    }

    /// Converts ambient photopic lux to effective retinal melanopic EDI (CIE S 026).
    ///
    /// # Errors
    /// Returns [`EngineError::InvalidArgument`] if any optical input is non-finite or
    /// any attenuation factor is negative.
    pub fn effective_melanopic_lux(
        ambient_lux: f64,
        asleep: bool,
        has_blackout_mask: bool,
        eta_age: f64,
        eta_lens: f64,
        kappa_spec: f64,
    ) -> Result<f64, EngineError> {
        if !ambient_lux.is_finite() {
            return Err(EngineError::InvalidArgument);
        }
        validate_non_negative_finite(&[eta_age, eta_lens, kappa_spec])?;
        if ambient_lux <= 0.0 {
            return Ok(0.0);
        }
        if asleep {
            return Ok(if has_blackout_mask {
                0.0
            } else {
                0.01 * eta_age * kappa_spec * ambient_lux
            });
        }
        Ok(eta_age * eta_lens * kappa_spec * ambient_lux)
    }

    /// Saturating dim-light photoreceptor activation rate `alpha(I_eff)` in min^-1.
    ///
    /// # Errors
    /// Returns [`EngineError::InvalidArgument`] if `effective_lux` is not finite.
    pub fn activation_rate(effective_lux: f64) -> Result<f64, EngineError> {
        if !effective_lux.is_finite() {
            return Err(EngineError::InvalidArgument);
        }
        if effective_lux <= 0.0 {
            return Ok(0.0);
        }
        Ok(Self::ALPHA0_PER_MIN
            * ce_math::pow(effective_lux / Self::I0_LUX, Self::P)
            * (effective_lux / (effective_lux + Self::I1_LUX)))
    }

    /// Photic drive `B` for `state` under `effective_lux`.
    ///
    /// # Errors
    /// Returns [`EngineError::InvalidArgument`] if `effective_lux` is not finite.
    pub fn light_drive(state: &EngineState, effective_lux: f64) -> Result<f64, EngineError> {
        let alpha = Self::activation_rate(effective_lux)?;
        Ok(Self::G
            * alpha
            * (1.0 - state.n)
            * (1.0 - Self::SENSITIVITY_X * state.x)
            * (1.0 - Self::SENSITIVITY_XC * state.xc))
    }

    /// Exact closed-form exponential update for photoreceptor state `n(t)`.
    ///
    /// # Errors
    /// Returns [`EngineError::InvalidArgument`] if `effective_lux` is not finite or
    /// `dt_h` is negative or non-finite.
    pub fn advance_photoreceptor_exact(
        n: f64,
        effective_lux: f64,
        dt_h: f64,
    ) -> Result<f64, EngineError> {
        if !dt_h.is_finite() || dt_h < 0.0 || !n.is_finite() {
            return Err(EngineError::InvalidArgument);
        }
        let alpha = Self::activation_rate(effective_lux)?;
        Self::advance_photoreceptor_with_alpha(n, alpha, dt_h)
    }

    /// Exact closed-form exponential update using a precomputed activation rate `alpha`.
    fn advance_photoreceptor_with_alpha(n: f64, alpha: f64, dt_h: f64) -> Result<f64, EngineError> {
        if !dt_h.is_finite() || dt_h < 0.0 || !n.is_finite() || !alpha.is_finite() {
            return Err(EngineError::InvalidArgument);
        }
        let rate = alpha + Self::BETA_PER_MIN;
        if rate <= 0.0 {
            return Ok(n);
        }
        let n_inf = alpha / rate;
        Ok(n_inf + (n - n_inf) * ce_math::exp(-60.0 * rate * dt_h))
    }

    /// Clamped hyperbolic tangent matching Dart's `_tanh`.
    fn tanh_clamped(z: f64) -> f64 {
        let e2 = ce_math::exp(2.0 * z.clamp(-20.0, 20.0));
        (e2 - 1.0) / (e2 + 1.0)
    }

    /// Non-photic sleep-wake drive `N_s(xc, asleep)`.
    #[must_use]
    pub fn non_photic_drive(xc: f64, asleep: Option<bool>) -> f64 {
        let Some(is_asleep) = asleep else {
            return 0.0;
        };
        let u_sleep = if is_asleep { 1.0 } else { 0.0 };
        0.032 * (1.0 / 3.0 - u_sleep) * (1.0 - Self::tanh_clamped(10.0 * xc))
    }

    /// Advances `(x, xc, n)` by `dt_h` hours (subdivided into `<= 0.05` h steps).
    ///
    /// # Errors
    /// Returns [`EngineError::InvalidArgument`] if `tau_xh <= 0`, `effective_lux < 0`,
    /// `dt_h` is outside `[0, 0.25]`, or any input is non-finite.
    #[allow(clippy::while_float)]
    pub fn step(
        &self,
        state: &EngineState,
        effective_lux: f64,
        dt_h: f64,
        melatonin_effect: f64,
        asleep: Option<bool>,
    ) -> Result<EngineState, EngineError> {
        self.validate_step_args(effective_lux, dt_h, melatonin_effect)?;
        let mut current = *state;
        let mut remaining = dt_h;
        while remaining > 1e-12 {
            let h = remaining.min(Self::INTEGRATION_STEP_H);
            current = self.step_sub(&current, effective_lux, h, melatonin_effect, asleep)?;
            remaining -= h;
        }
        Ok(current)
    }

    /// Validates `step` arguments.
    fn validate_step_args(
        self,
        effective_lux: f64,
        dt_h: f64,
        melatonin_effect: f64,
    ) -> Result<(), EngineError> {
        if !self.tau_xh.is_finite() || self.tau_xh <= 0.0 || !melatonin_effect.is_finite() {
            return Err(EngineError::InvalidArgument);
        }
        if !effective_lux.is_finite() || effective_lux < 0.0 {
            return Err(EngineError::InvalidArgument);
        }
        if !dt_h.is_finite() || !(0.0..=0.25).contains(&dt_h) {
            return Err(EngineError::InvalidArgument);
        }
        Ok(())
    }

    /// Executes a single RK4 sub-step of size `h <= 0.05` h.
    fn step_sub(
        self,
        s: &EngineState,
        effective_lux: f64,
        h: f64,
        m: f64,
        asleep: Option<bool>,
    ) -> Result<EngineState, EngineError> {
        let alpha = Self::activation_rate(effective_lux)?;
        let freq = ce_math::pow(24.0 / (Self::PERIOD_CORRECTION * self.tau_xh), 2.0);
        let n_mid = Self::advance_photoreceptor_with_alpha(s.n, alpha, h / 2.0)?;
        let next_n = Self::advance_photoreceptor_with_alpha(s.n, alpha, h)?;
        let b_hat0 = Self::G * alpha * (1.0 - s.n);
        let b_hat_mid = Self::G * alpha * (1.0 - n_mid);
        let b_hat_end = Self::G * alpha * (1.0 - next_n);
        let k1 = Self::derivative(s.x, s.xc, b_hat0, m, asleep, freq);
        let k2 = Self::derivative(
            s.x + h / 2.0 * k1.dx,
            s.xc + h / 2.0 * k1.dxc,
            b_hat_mid,
            m,
            asleep,
            freq,
        );
        let k3 = Self::derivative(
            s.x + h / 2.0 * k2.dx,
            s.xc + h / 2.0 * k2.dxc,
            b_hat_mid,
            m,
            asleep,
            freq,
        );
        let k4 = Self::derivative(
            s.x + h * k3.dx,
            s.xc + h * k3.dxc,
            b_hat_end,
            m,
            asleep,
            freq,
        );
        let mut next = *s;
        next.x = s.x + h / 6.0 * (k1.dx + 2.0 * k2.dx + 2.0 * k3.dx + k4.dx);
        next.xc = s.xc + h / 6.0 * (k1.dxc + 2.0 * k2.dxc + 2.0 * k3.dxc + k4.dxc);
        next.n = next_n;
        Ok(next)
    }

    /// Evaluates the JFK oscillator right-hand side at `(x, xc)`.
    fn derivative(
        x: f64,
        xc: f64,
        b_hat: f64,
        m: f64,
        asleep: Option<bool>,
        freq: f64,
    ) -> OscillatorDerivative {
        let b = b_hat * (1.0 - Self::SENSITIVITY_X * x) * (1.0 - Self::SENSITIVITY_XC * xc);
        let ns = Self::non_photic_drive(xc, asleep);
        let x3 = x * x * x;
        let x7 = x3 * x3 * x;
        let dx = (PI / 12.0)
            * (xc
                + Self::MU * (x / 3.0 + 4.0 * x3 / 3.0 - 256.0 * x7 / 105.0)
                + b
                + ns
                + Self::MELATONIN_X_GAIN * m);
        let dxc = (PI / 12.0)
            * (Self::Q * b * xc - (freq + Self::K * b) * x + Self::MELATONIN_XC_GAIN * m);
        OscillatorDerivative { dx, dxc }
    }
}

/// Validates that every value in `vals` is finite and non-negative.
fn validate_non_negative_finite(vals: &[f64]) -> Result<(), EngineError> {
    for &v in vals {
        if !v.is_finite() || v < 0.0 {
            return Err(EngineError::InvalidArgument);
        }
    }
    Ok(())
}
