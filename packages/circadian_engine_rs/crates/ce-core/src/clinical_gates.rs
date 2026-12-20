//! Clinical safety & contraindication guardrails (Module 7).

use ce_types::{CaffeineMetabolism, ProfileSnapshot};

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
    let mut warnings = Vec::with_capacity(5);
    let (photic_enabled, allow_advance_light, max_lux) =
        evaluate_photic_gates(profile, &mut warnings);
    let (effective_melatonin, caffeine_cap) = evaluate_substance_gates(profile, &mut warnings);
    let photic_duration_mult = if profile.age_years >= 60 {
        warnings.push("AGE_60_PLUS_CAUTION".to_owned());
        1.35
    } else {
        1.0
    };

    ClinicalGateResult {
        photic_entrainment_enabled: photic_enabled,
        allow_phase_advance_light: allow_advance_light,
        effective_use_melatonin: effective_melatonin,
        max_prescribed_lux: max_lux,
        daily_caffeine_cap_mg: caffeine_cap,
        photic_duration_multiplier: photic_duration_mult,
        warnings,
    }
}

/// Evaluates photic-related clinical gates and appends any warnings.
fn evaluate_photic_gates(
    profile: &ProfileSnapshot,
    warnings: &mut Vec<String>,
) -> (bool, bool, f64) {
    let screen = &profile.clinical_screen;
    let mut photic_enabled = true;
    let mut allow_advance_light = true;
    let mut max_lux = 10_000.0;

    if !screen.light_perception {
        photic_enabled = false;
        warnings.push("NON_24_SPECIALIST_REFERRAL".to_owned());
    }
    if screen.bipolar_history {
        allow_advance_light = false;
        warnings.push("BIPOLAR_PHASE_ADVANCE_CAUTION".to_owned());
    }
    if screen.retinal_disease || screen.photosensitizing_meds {
        max_lux = 500.0;
        warnings.push("OCULAR_PHOTOSENSITIVITY_LUX_CAP".to_owned());
    }

    (photic_enabled, allow_advance_light, max_lux)
}

/// Evaluates melatonin and caffeine clinical gates and appends any warnings.
fn evaluate_substance_gates(profile: &ProfileSnapshot, warnings: &mut Vec<String>) -> (bool, f64) {
    let screen = &profile.clinical_screen;
    let pregnant_or_nursing =
        screen.pregnant_or_nursing || profile.caffeine_metabolism == CaffeineMetabolism::Pregnancy;
    let mut effective_melatonin = profile.use_melatonin;
    let mut caffeine_cap = 400.0;

    if screen.melatonin_contraindications || pregnant_or_nursing {
        effective_melatonin = false;
        if profile.use_melatonin {
            warnings.push("MELATONIN_CONTRAINDICATED".to_owned());
        }
    }
    if pregnant_or_nursing || screen.caffeine_sensitive {
        caffeine_cap = 200.0;
    }

    (effective_melatonin, caffeine_cap)
}
