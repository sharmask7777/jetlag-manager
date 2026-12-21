//! Three-compartment melatonin pharmacokinetic/pharmacodynamic model
//! (St. Hilaire et al., 2007, J Pineal Res 43:294-304; Breslow et al., 2013,
//! J Biol Rhythms 28:79-89).

use core::f64::consts::PI;

use ce_types::{EngineError, EngineState};

/// Three-compartment melatonin pharmacokinetic/pharmacodynamic model.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct MelatoninPk;

/// Derivative triple `(dh1, dh2, dh3)` for the melatonin compartments.
#[derive(Debug, Clone, Copy)]
struct MelatoninDerivative {
    /// Rate of change of pineal `H1`.
    dh1: f64,
    /// Rate of change of plasma `H2`.
    dh2: f64,
    /// Rate of change of absorption `H3`.
    dh3: f64,
}

impl MelatoninPk {
    /// Pineal infusion rate `beta_IP` in h^-1 (Breslow 2013 Table 2).
    pub const BETA_IP_PER_H: f64 = 2.8188;
    /// Plasma clearance rate `beta_CP` in h^-1 (Breslow 2013 Table 2).
    pub const BETA_CP_PER_H: f64 = 1.206;
    /// Oral absorption rate `beta_AP` in h^-1.
    pub const BETA_AP_PER_H: f64 = 1.4;
    /// Maximum melatonin receptor drive (Breslow 2013 Table 2).
    pub const M_MAX: f64 = 0.019_513;
    /// Plasma concentration at half-maximal receptor drive in pmol/L.
    pub const H_SAT_PMOL_PER_L: f64 = 861.0;
    /// Sigmoid steepness in pmol/L (Breslow 2013 Table 2).
    pub const SIGMA_PMOL_PER_L: f64 = 50.0;
    /// Light suppression gain `m` in `(1 - m B)` (St. Hilaire 2007).
    pub const LIGHT_SUPPRESSION_M: f64 = 7.0;
    /// Maximum pineal synthesis rate in pmol/L/h (St. Hilaire 2007).
    pub const ENDOGENOUS_PEAK_PMOL_PER_L_PER_H: f64 = 290.04;
    /// Oral bioavailability fraction (Breslow 2013: epsilon = 0.10).
    pub const ORAL_BIOAVAILABILITY: f64 = 0.1;
    /// Apparent distribution volume in litres.
    pub const APPARENT_VOLUME_L: f64 = 100.0;
    /// Melatonin molar mass conversion: 1 mg/L = 4.305e6 pmol/L.
    pub const PMOL_PER_LITRE_PER_MG_PER_LITRE: f64 = 4_305_000.0;
    /// DLMO lead over `CBTmin` in hours.
    pub const DLMO_LEAD_H: f64 = 7.0;
    /// Duration of the nightly synthesis window in hours.
    pub const SYNTHESIS_DURATION_H: f64 = 10.0;
    /// Fixed RK4 step in hours (3 minutes).
    pub const INTEGRATION_STEP_H: f64 = 0.05;

    /// Absorption-compartment bolus (pmol/L) produced by an oral `dose_mg` dose.
    #[must_use]
    pub fn bolus_h3_pmol_per_l(dose_mg: f64) -> f64 {
        dose_mg * Self::ORAL_BIOAVAILABILITY * Self::PMOL_PER_LITRE_PER_MG_PER_LITRE
            / Self::APPARENT_VOLUME_L
    }

    /// Euclidean modulo in `[0, period)`, normalizing `-0.0` to `+0.0` and
    /// clamping `r == period` to `0.0`.
    fn rem_euclid_period(value: f64, period: f64) -> f64 {
        let mut r = value.rem_euclid(period);
        if r == 0.0 || r >= period {
            r = 0.0;
        }
        r
    }

    /// Pineal synthesis rate `A(phi)` in pmol/L/h for oscillator phase `phase_rad`.
    #[must_use]
    pub fn endogenous_synthesis_pmol_per_l_per_h(phase_rad: f64) -> f64 {
        let two_pi = 2.0 * PI;
        let onset_phase = Self::rem_euclid_period(PI + two_pi * Self::DLMO_LEAD_H / 24.0, two_pi);
        let elapsed = Self::rem_euclid_period(onset_phase - phase_rad, two_pi);
        let window = two_pi * Self::SYNTHESIS_DURATION_H / 24.0;
        if elapsed < window {
            Self::ENDOGENOUS_PEAK_PMOL_PER_L_PER_H
        } else {
            0.0
        }
    }

    /// Melatonin receptor drive `M(H2)` in `[0, M_MAX]`.
    ///
    /// # Errors
    /// Returns [`EngineError::InvalidArgument`] if `h2_pmol_per_l` is not finite.
    pub fn effect(&self, h2_pmol_per_l: f64) -> Result<f64, EngineError> {
        if !h2_pmol_per_l.is_finite() {
            return Err(EngineError::InvalidArgument);
        }
        Ok(Self::M_MAX
            / (1.0
                + ce_math::exp((Self::H_SAT_PMOL_PER_L - h2_pmol_per_l) / Self::SIGMA_PMOL_PER_L)))
    }

    /// Validates arguments and compartment bounds for [`Self::step`].
    fn validate_step_inputs(
        state: &EngineState,
        dt_h: f64,
        light_drive: f64,
        oral_dose_mg: f64,
    ) -> Result<(), EngineError> {
        let valid_scalars = oral_dose_mg.is_finite()
            && oral_dose_mg >= 0.0
            && dt_h.is_finite()
            && (0.0..=0.25).contains(&dt_h)
            && light_drive.is_finite();
        let valid_compartments = [state.melatonin_h1, state.melatonin_h2, state.melatonin_h3]
            .iter()
            .all(|v| v.is_finite() && *v >= 0.0);
        if valid_scalars && valid_compartments {
            Ok(())
        } else {
            Err(EngineError::InvalidArgument)
        }
    }

    /// Advances the melatonin compartments by `dt_h` hours.
    ///
    /// # Errors
    /// Returns [`EngineError::InvalidArgument`] if `oral_dose_mg < 0`, `dt_h` is
    /// outside `[0, 0.25]`, or any input is non-finite.
    #[allow(clippy::while_float)]
    pub fn step(
        &self,
        state: &EngineState,
        dt_h: f64,
        light_drive: f64,
        oral_dose_mg: f64,
    ) -> Result<EngineState, EngineError> {
        Self::validate_step_inputs(state, dt_h, light_drive, oral_dose_mg)?;
        if dt_h == 0.0 {
            return Ok(*state);
        }
        let mut h1 = state.melatonin_h1;
        let mut h2 = state.melatonin_h2;
        let mut h3 = state.melatonin_h3 + Self::bolus_h3_pmol_per_l(oral_dose_mg);
        let suppression = (1.0 - Self::LIGHT_SUPPRESSION_M * light_drive).clamp(0.0, 1.0);
        let synthesis =
            Self::endogenous_synthesis_pmol_per_l_per_h(state.phase_rad()) * suppression;
        let mut remaining = dt_h;
        while remaining > 1e-12 {
            let h = if remaining < Self::INTEGRATION_STEP_H {
                remaining
            } else {
                Self::INTEGRATION_STEP_H
            };
            let k1 = Self::derivative(h1, h2, h3, synthesis);
            let k2 = Self::derivative(
                h1 + h / 2.0 * k1.dh1,
                h2 + h / 2.0 * k1.dh2,
                h3 + h / 2.0 * k1.dh3,
                synthesis,
            );
            let k3 = Self::derivative(
                h1 + h / 2.0 * k2.dh1,
                h2 + h / 2.0 * k2.dh2,
                h3 + h / 2.0 * k2.dh3,
                synthesis,
            );
            let k4 = Self::derivative(h1 + h * k3.dh1, h2 + h * k3.dh2, h3 + h * k3.dh3, synthesis);
            h1 += h / 6.0 * (k1.dh1 + 2.0 * k2.dh1 + 2.0 * k3.dh1 + k4.dh1);
            h2 += h / 6.0 * (k1.dh2 + 2.0 * k2.dh2 + 2.0 * k3.dh2 + k4.dh2);
            h3 += h / 6.0 * (k1.dh3 + 2.0 * k2.dh3 + 2.0 * k3.dh3 + k4.dh3);
            remaining -= h;
        }
        let mut next = *state;
        next.melatonin_h1 = h1;
        next.melatonin_h2 = h2;
        next.melatonin_h3 = h3;
        Ok(next)
    }

    /// Evaluates the 3-compartment melatonin ODE right-hand side.
    fn derivative(h1: f64, h2: f64, h3: f64, synthesis: f64) -> MelatoninDerivative {
        let dh1 = -Self::BETA_IP_PER_H * h1 + synthesis;
        let dh2 = Self::BETA_IP_PER_H * h1 - Self::BETA_CP_PER_H * h2 + Self::BETA_AP_PER_H * h3;
        let dh3 = -Self::BETA_AP_PER_H * h3;
        MelatoninDerivative { dh1, dh2, dh3 }
    }
}
