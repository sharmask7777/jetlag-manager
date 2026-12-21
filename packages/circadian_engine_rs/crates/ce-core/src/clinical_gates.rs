//! Clinical safety & contraindication guardrails (Module 7).

use ce_types::{CaffeineMetabolism, ClinicalScreen, ProfileSnapshot};

/// Stack-only clinical safety gate outputs (zero heap allocations).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ClinicalGatesCore {
    /// Whether photic entrainment is enabled.
    pub photic_entrainment_enabled: bool,
    /// Whether phase-advance light is permitted.
    pub allow_phase_advance_light: bool,
    /// Whether melatonin is effectively enabled after contraindication checks.
    pub effective_use_melatonin: bool,
    /// Maximum prescribed illuminance in lux.
    pub max_prescribed_lux: f64,
    /// Daily caffeine cap in milligrams.
    pub daily_caffeine_cap_mg: f64,
    /// Photic duration multiplier (1.35 for age >= 60).
    pub photic_duration_multiplier: f64,
}

/// Evaluates mandatory clinical safety & contraindication guardrails without heap allocations.
#[must_use]
pub const fn evaluate_clinical_gates_core(
    screen: &ClinicalScreen,
    caffeine_metabolism: CaffeineMetabolism,
    use_melatonin: bool,
    age_years: i32,
) -> ClinicalGatesCore {
    let photic_entrainment_enabled = screen.light_perception;
    let allow_phase_advance_light = !screen.bipolar_history;
    let max_prescribed_lux = if screen.retinal_disease || screen.photosensitizing_meds {
        500.0
    } else {
        10_000.0
    };
    let pregnant_or_nursing =
        screen.pregnant_or_nursing || matches!(caffeine_metabolism, CaffeineMetabolism::Pregnancy);
    let effective_use_melatonin =
        use_melatonin && !(screen.melatonin_contraindications || pregnant_or_nursing);
    let daily_caffeine_cap_mg = if pregnant_or_nursing || screen.caffeine_sensitive {
        200.0
    } else {
        400.0
    };
    let photic_duration_multiplier = if age_years >= 60 { 1.35 } else { 1.0 };

    ClinicalGatesCore {
        photic_entrainment_enabled,
        allow_phase_advance_light,
        effective_use_melatonin,
        max_prescribed_lux,
        daily_caffeine_cap_mg,
        photic_duration_multiplier,
    }
}

/// Safety gate evaluation for a user's [`ProfileSnapshot`] (Module 7).
#[derive(Debug, Clone, PartialEq)]
pub struct ClinicalGateResult {
    /// Whether photic entrainment is enabled.
    pub photic_entrainment_enabled: bool,
    /// Whether phase-advance light is permitted.
    pub allow_phase_advance_light: bool,
    /// Whether melatonin is effectively enabled after contraindication checks.
    pub effective_use_melatonin: bool,
    /// Maximum prescribed illuminance in lux.
    pub max_prescribed_lux: f64,
    /// Daily caffeine cap in milligrams.
    pub daily_caffeine_cap_mg: f64,
    /// Photic duration multiplier (1.35 for age >= 60).
    pub photic_duration_multiplier: f64,
    /// Clinical warning codes emitted for this profile.
    pub warnings: Vec<String>,
}

/// Evaluates mandatory clinical safety & contraindication guardrails (Module 7).
#[must_use]
pub fn evaluate_clinical_gates(profile: &ProfileSnapshot) -> ClinicalGateResult {
    let core = evaluate_clinical_gates_core(
        &profile.clinical_screen,
        profile.caffeine_metabolism,
        profile.use_melatonin,
        profile.age_years,
    );
    let mut warnings = Vec::with_capacity(5);
    let screen = &profile.clinical_screen;
    if !screen.light_perception {
        warnings.push("NON_24_SPECIALIST_REFERRAL".to_owned());
    }
    if screen.bipolar_history {
        warnings.push("BIPOLAR_PHASE_ADVANCE_CAUTION".to_owned());
    }
    if screen.retinal_disease || screen.photosensitizing_meds {
        warnings.push("OCULAR_PHOTOSENSITIVITY_LUX_CAP".to_owned());
    }
    let pregnant_or_nursing =
        screen.pregnant_or_nursing || profile.caffeine_metabolism == CaffeineMetabolism::Pregnancy;
    if (screen.melatonin_contraindications || pregnant_or_nursing) && profile.use_melatonin {
        warnings.push("MELATONIN_CONTRAINDICATED".to_owned());
    }
    if profile.age_years >= 60 {
        warnings.push("AGE_60_PLUS_CAUTION".to_owned());
    }

    ClinicalGateResult {
        photic_entrainment_enabled: core.photic_entrainment_enabled,
        allow_phase_advance_light: core.allow_phase_advance_light,
        effective_use_melatonin: core.effective_use_melatonin,
        max_prescribed_lux: core.max_prescribed_lux,
        daily_caffeine_cap_mg: core.daily_caffeine_cap_mg,
        photic_duration_multiplier: core.photic_duration_multiplier,
        warnings,
    }
}
