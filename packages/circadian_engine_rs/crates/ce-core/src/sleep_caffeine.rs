//! Borbély's two-process sleep homeostasis (Process S) coupled to a
//! one-compartment oral caffeine PK/PD model and Jewett & Kronauer (1999)
//! CPSS alertness and sleep inertia.

use ce_types::{CaffeineMetabolism, EngineError};

/// One oral caffeine dose, taken at `at_h` hours from the simulation origin.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CaffeineDose {
    /// Time of administration in hours from simulation origin.
    pub at_h: f64,
    /// Oral dose in milligrams.
    pub mg: f64,
}

/// Borbély's two-process sleep homeostasis (Process S) and caffeine PK/PD.
pub struct SleepCaffeine;

impl SleepCaffeine {
    /// Maximum fractional reduction of sleep pressure at saturating caffeine.
    pub const G_MAX: f64 = 0.6;
    /// Plasma caffeine concentration at half-maximal A1 receptor occupancy (mg/L).
    pub const IC50_MG_L: f64 = 12.5;
    /// Time constant of sleep-pressure build-up during wakefulness (h).
    pub const TAU_WAKE_H: f64 = 18.2;
    /// Time constant of sleep-pressure decay during sleep (h).
    pub const TAU_SLEEP_H: f64 = 4.2;
    /// Oral absorption rate constant (h^-1).
    pub const ABSORPTION_RATE_PER_H: f64 = 2.0;
    /// Apparent volume of distribution per kg (L/kg).
    pub const VOLUME_OF_DISTRIBUTION_L_PER_KG: f64 = 0.6;
    /// Reference adult body weight (kg).
    pub const DEFAULT_BODY_WEIGHT_KG: f64 = 70.0;
    /// FR-13 cutoff target: residual plasma caffeine at sleep onset.
    pub const RESIDUAL_FRACTION_TARGET: f64 = 0.25;
    /// FR-13 floor: the cutoff is never placed less than 6 h before sleep.
    pub const MINIMUM_CUTOFF_H: f64 = 6.0;
    /// Upper bound (hours past the peak) of the residual-fraction search.
    pub const MAX_RESIDUAL_SEARCH_H: f64 = 4096.0;
    /// Critical alertness threshold below which `PEAK_FATIGUE` is flagged.
    pub const CRITICAL_ALERTNESS_THRESHOLD: f64 = 0.45;
    /// Target alertness threshold for caffeine dosing.
    pub const TARGET_ALERTNESS_THRESHOLD: f64 = 0.65;
    /// Sleep-inertia decay time constant (hours).
    pub const TAU_INERTIA_H: f64 = 0.45;

    /// Advances Process S by `dt_h` hours.
    ///
    /// # Errors
    /// Returns [`EngineError::InvalidArgument`] if `dt_h` is negative or non-finite.
    pub fn advance_s(s: f64, asleep: bool, dt_h: f64) -> Result<f64, EngineError> {
        if !dt_h.is_finite() || dt_h < 0.0 {
            return Err(EngineError::InvalidArgument);
        }
        if asleep {
            return Ok(s * ce_math::exp(-dt_h / Self::TAU_SLEEP_H));
        }
        Ok(1.0 - (1.0 - s) * ce_math::exp(-dt_h / Self::TAU_WAKE_H))
    }

    /// Apparent caffeine distribution volume for `body_weight_kg`, in litres.
    ///
    /// # Errors
    /// Returns [`EngineError::InvalidArgument`] if `body_weight_kg` is not finite and positive.
    pub fn volume_of_distribution_l(body_weight_kg: f64) -> Result<f64, EngineError> {
        if !body_weight_kg.is_finite() || body_weight_kg <= 0.0 {
            return Err(EngineError::InvalidArgument);
        }
        Ok(Self::VOLUME_OF_DISTRIBUTION_L_PER_KG * body_weight_kg)
    }

    /// First-order elimination rate `ke = ln(2) / half_life`, in h^-1.
    #[must_use]
    pub fn elimination_rate_per_h(metabolism: CaffeineMetabolism) -> f64 {
        ce_math::ln(2.0) / metabolism.half_life_h()
    }

    /// Plasma caffeine concentration in mg/L at `at_h` hours.
    ///
    /// # Errors
    /// Returns [`EngineError::InvalidArgument`] if `at_h` is non-finite, `body_weight_kg <= 0`,
    /// or any dose has negative or non-finite `mg` or non-finite `at_h`.
    pub fn concentration_at(
        doses: &[CaffeineDose],
        at_h: f64,
        metabolism: CaffeineMetabolism,
        body_weight_kg: f64,
    ) -> Result<f64, EngineError> {
        if !at_h.is_finite() {
            return Err(EngineError::InvalidArgument);
        }
        let ke = Self::elimination_rate_per_h(metabolism);
        let vd = Self::volume_of_distribution_l(body_weight_kg)?;
        let near_equal = (Self::ABSORPTION_RATE_PER_H - ke).abs() < 1e-9;
        let scale = if near_equal {
            0.0
        } else {
            Self::ABSORPTION_RATE_PER_H / (vd * (Self::ABSORPTION_RATE_PER_H - ke))
        };
        let mut total = 0.0;
        for dose in doses {
            if !dose.mg.is_finite() || dose.mg < 0.0 || !dose.at_h.is_finite() {
                return Err(EngineError::InvalidArgument);
            }
            let elapsed = at_h - dose.at_h;
            if elapsed < 0.0 {
                continue;
            }
            if near_equal {
                total += dose.mg / vd
                    * Self::ABSORPTION_RATE_PER_H
                    * elapsed
                    * ce_math::exp(-Self::ABSORPTION_RATE_PER_H * elapsed);
            } else {
                total += dose.mg
                    * scale
                    * (ce_math::exp(-ke * elapsed)
                        - ce_math::exp(-Self::ABSORPTION_RATE_PER_H * elapsed));
            }
        }
        Ok(total)
    }

    /// Time of peak plasma concentration for a single dose, in hours.
    #[must_use]
    pub fn single_dose_peak_time_h(metabolism: CaffeineMetabolism) -> f64 {
        let ke = Self::elimination_rate_per_h(metabolism);
        if (Self::ABSORPTION_RATE_PER_H - ke).abs() < 1e-9 {
            return 1.0 / Self::ABSORPTION_RATE_PER_H;
        }
        if ke > Self::ABSORPTION_RATE_PER_H {
            return 0.0;
        }
        ce_math::ln(Self::ABSORPTION_RATE_PER_H / ke) / (Self::ABSORPTION_RATE_PER_H - ke)
    }

    /// Peak plasma concentration (Cmax) for one `dose_mg` dose, in mg/L.
    ///
    /// # Errors
    /// Returns [`EngineError::InvalidArgument`] if `dose_mg` or `body_weight_kg` is invalid.
    pub fn single_dose_peak_mg_l(
        dose_mg: f64,
        metabolism: CaffeineMetabolism,
        body_weight_kg: f64,
    ) -> Result<f64, EngineError> {
        let doses = [CaffeineDose {
            at_h: 0.0,
            mg: dose_mg,
        }];
        Self::concentration_at(
            &doses,
            Self::single_dose_peak_time_h(metabolism),
            metabolism,
            body_weight_kg,
        )
    }

    /// Hours after a `dose_mg` dose at which residual plasma falls to `fraction` of its peak.
    ///
    /// # Errors
    /// Returns [`EngineError::InvalidArgument`] if `dose_mg <= 0`, `fraction` is outside
    /// `(0, 1)`, `body_weight_kg <= 0`, or the residual target is unreachable within
    /// [`Self::MAX_RESIDUAL_SEARCH_H`] hours past the peak.
    #[allow(clippy::while_float, clippy::manual_midpoint)]
    pub fn hours_to_residual_fraction(
        dose_mg: f64,
        metabolism: CaffeineMetabolism,
        body_weight_kg: f64,
        fraction: f64,
    ) -> Result<f64, EngineError> {
        Self::validate_residual_inputs(dose_mg, fraction)?;
        let peak = Self::single_dose_peak_mg_l(dose_mg, metabolism, body_weight_kg)?;
        if peak <= 0.0 {
            return Err(EngineError::InvalidArgument);
        }
        let target = fraction * peak;
        let low = Self::single_dose_peak_time_h(metabolism);
        let hi = Self::find_residual_upper_bound(dose_mg, metabolism, body_weight_kg, low, target)?;
        Self::bisect_residual_time(dose_mg, metabolism, body_weight_kg, low, hi, target)
    }

    /// Validates dose and residual fraction inputs.
    fn validate_residual_inputs(dose_mg: f64, fraction: f64) -> Result<(), EngineError> {
        if !dose_mg.is_finite() || dose_mg <= 0.0 {
            return Err(EngineError::InvalidArgument);
        }
        if !fraction.is_finite() || !(0.0..1.0).contains(&fraction) || fraction == 0.0 {
            return Err(EngineError::InvalidArgument);
        }
        Ok(())
    }

    /// Finds an upper time bound where residual caffeine drops below `target`.
    fn find_residual_upper_bound(
        dose_mg: f64,
        metabolism: CaffeineMetabolism,
        body_weight_kg: f64,
        low: f64,
        target: f64,
    ) -> Result<f64, EngineError> {
        let mut offset = 1.0;
        loop {
            if Self::residual_at(dose_mg, low + offset, metabolism, body_weight_kg)? <= target {
                break;
            }
            offset *= 2.0;
            if offset > Self::MAX_RESIDUAL_SEARCH_H {
                return Err(EngineError::InvalidArgument);
            }
        }
        Ok(low + offset)
    }

    /// Bisects `[lo, hi]` to locate the residual fraction crossing time.
    fn bisect_residual_time(
        dose_mg: f64,
        metabolism: CaffeineMetabolism,
        body_weight_kg: f64,
        mut lo: f64,
        mut hi: f64,
        target: f64,
    ) -> Result<f64, EngineError> {
        for _ in 0..60 {
            let mid = f64::midpoint(lo, hi);
            let residual = Self::residual_at(dose_mg, mid, metabolism, body_weight_kg)?;
            if residual > target {
                lo = mid;
            } else {
                hi = mid;
            }
        }
        Ok(hi)
    }

    /// FR-13 caffeine cutoff: hours before the next core `SLEEP` block at which
    /// the last dose must be taken (enforcing the 6 h floor).
    ///
    /// # Errors
    /// Propagates [`EngineError::InvalidArgument`] from [`Self::hours_to_residual_fraction`].
    pub fn fr13_cutoff_h(
        dose_mg: f64,
        metabolism: CaffeineMetabolism,
        body_weight_kg: f64,
        fraction: f64,
    ) -> Result<f64, EngineError> {
        let residual_time =
            Self::hours_to_residual_fraction(dose_mg, metabolism, body_weight_kg, fraction)?;
        Ok(if residual_time < Self::MINIMUM_CUTOFF_H {
            Self::MINIMUM_CUTOFF_H
        } else {
            residual_time
        })
    }

    /// Helper evaluating single-dose concentration at `hours`.
    fn residual_at(
        dose_mg: f64,
        hours: f64,
        metabolism: CaffeineMetabolism,
        body_weight_kg: f64,
    ) -> Result<f64, EngineError> {
        let doses = [CaffeineDose {
            at_h: 0.0,
            mg: dose_mg,
        }];
        Self::concentration_at(&doses, hours, metabolism, body_weight_kg)
    }

    /// Effective sleep pressure after adenosine-receptor antagonism.
    ///
    /// # Errors
    /// Returns [`EngineError::InvalidArgument`] if `caffeine_mg_l` is negative or non-finite.
    pub fn effective_sleep_pressure(s: f64, caffeine_mg_l: f64) -> Result<f64, EngineError> {
        if !caffeine_mg_l.is_finite() || caffeine_mg_l < 0.0 {
            return Err(EngineError::InvalidArgument);
        }
        Ok(s * (1.0 - Self::G_MAX * caffeine_mg_l / (caffeine_mg_l + Self::IC50_MG_L)))
    }

    /// Recommended "little and often" caffeine dose: `0.6 mg/kg` q2h.
    ///
    /// # Errors
    /// Returns [`EngineError::InvalidArgument`] if `body_weight_kg` is not finite and positive.
    pub fn recommended_dose_mg(body_weight_kg: f64) -> Result<f64, EngineError> {
        if !body_weight_kg.is_finite() || body_weight_kg <= 0.0 {
            return Err(EngineError::InvalidArgument);
        }
        Ok(0.6 * body_weight_kg)
    }

    /// Lower bound of the recommended "little and often" caffeine dose range: `0.3 mg/kg`.
    ///
    /// # Errors
    /// Returns [`EngineError::InvalidArgument`] if `body_weight_kg` is not finite and positive.
    pub fn recommended_min_dose_mg(body_weight_kg: f64) -> Result<f64, EngineError> {
        if !body_weight_kg.is_finite() || body_weight_kg <= 0.0 {
            return Err(EngineError::InvalidArgument);
        }
        Ok(0.3 * body_weight_kg)
    }

    /// Advances Process S with circadian sleep-recovery modulation `(1 - 0.1*x)`
    /// and optional caffeine sleep-recovery penalty.
    ///
    /// # Errors
    /// Returns [`EngineError::InvalidArgument`] if `dt_h < 0`, `caffeine_mg_l < 0`,
    /// or any input is non-finite.
    pub fn advance_s_modulated(
        s: f64,
        asleep: bool,
        dt_h: f64,
        osc_x: f64,
        caffeine_mg_l: f64,
        caffeine_thresh_mg_l: f64,
    ) -> Result<f64, EngineError> {
        if !dt_h.is_finite()
            || dt_h < 0.0
            || !osc_x.is_finite()
            || !caffeine_mg_l.is_finite()
            || caffeine_mg_l < 0.0
            || !caffeine_thresh_mg_l.is_finite()
            || caffeine_thresh_mg_l < 0.0
        {
            return Err(EngineError::InvalidArgument);
        }
        if !asleep {
            return Ok(1.0 - (1.0 - s) * ce_math::exp(-dt_h / Self::TAU_WAKE_H));
        }
        let circ_mod = (1.0 - 0.1 * osc_x).clamp(0.85, 1.15);
        let caf_penalty = if caffeine_mg_l > caffeine_thresh_mg_l {
            (1.0 - 0.35 * ((caffeine_mg_l - caffeine_thresh_mg_l) / (caffeine_mg_l + 1.0)))
                .clamp(0.5, 1.0)
        } else {
            1.0
        };
        let effective_tau = Self::TAU_SLEEP_H / (circ_mod * caf_penalty);
        Ok(s * ce_math::exp(-dt_h / effective_tau))
    }

    /// Exponentially decaying post-awakening sleep inertia `W(t)` in `[0, 1]`.
    ///
    /// # Errors
    /// Returns [`EngineError::InvalidArgument`] if `dt_h` is negative or non-finite.
    pub fn advance_sleep_inertia(
        w: f64,
        asleep: bool,
        just_woke_from_long_sleep: bool,
        dt_h: f64,
    ) -> Result<f64, EngineError> {
        if !dt_h.is_finite() || dt_h < 0.0 {
            return Err(EngineError::InvalidArgument);
        }
        if asleep {
            return Ok(0.0);
        }
        let initial = if just_woke_from_long_sleep {
            w.max(0.35)
        } else {
            w
        };
        Ok(initial * ce_math::exp(-dt_h / Self::TAU_INERTIA_H))
    }

    /// Skewed Jewett & Kronauer (1999) CPSS circadian alertness waveform.
    #[must_use]
    pub fn circadian_alertness(x: f64, xc: f64, h: f64) -> f64 {
        let ac = (0.18 + 0.10 * (1.0 - h)).clamp(0.10, 0.30);
        let psi_skew = (0.97 * x - 0.22 * xc - 0.44 * x * xc).clamp(-1.1, 1.1);
        ac * psi_skew
    }

    /// Base alertness `A_base(t) = H(t) + C(x, xc, H) - W(t)` clamped to `[0, 1]`.
    #[must_use]
    pub fn base_alertness(s: f64, x: f64, xc: f64, sleep_inertia_w: f64) -> f64 {
        let h = (1.0 - s).clamp(0.0, 1.0);
        let c = Self::circadian_alertness(x, xc, h);
        (h + c - sleep_inertia_w).clamp(0.0, 1.0)
    }

    /// Effective alertness `A_eff(t)` with multiplicative caffeine masking.
    ///
    /// # Errors
    /// Returns [`EngineError::InvalidArgument`] if `caffeine_mg_l` is negative or non-finite.
    pub fn effective_alertness(
        base_alertness_value: f64,
        caffeine_mg_l: f64,
    ) -> Result<f64, EngineError> {
        if !caffeine_mg_l.is_finite() || caffeine_mg_l < 0.0 {
            return Err(EngineError::InvalidArgument);
        }
        let mask = Self::G_MAX * caffeine_mg_l / (caffeine_mg_l + Self::IC50_MG_L);
        Ok((base_alertness_value + (1.0 - base_alertness_value) * mask).clamp(0.0, 1.0))
    }
}
