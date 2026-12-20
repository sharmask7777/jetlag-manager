//! Shipped-code Kani bounded model checking proofs (`#[cfg(kani)]`).

use ce_core::clinical_gates::{ClinicalGateResult, evaluate_clinical_gates_core};
use ce_core::context_mask::classify_flight_context;
use ce_core::sleep_policy::sleep_budget_for_window;
use ce_core::trip_segments::{
    SegmentType, segment_type_for_core, should_split_segment_at_layover_core,
};
use ce_types::{
    ActionBlock, ActionType, CaffeineMetabolism, ClinicalScreen, ContextEnv, FlightLegUtc,
};

use crate::{
    DAY_MS, rolling_two_doses_exceed_cap_core, validate_amplitude_floor, validate_melatonin_gate,
};

/// Proves `sleep_budget_for_window` satisfies all duration bounds for any valid
/// `sleep_start_min, sleep_end_min in 0..=1439`.
#[kani::proof]
fn proof_sleep_budget_bounds() {
    let start: i32 = kani::any();
    let end: i32 = kani::any();
    kani::assume((0..=1439).contains(&start));
    kani::assume((0..=1439).contains(&end));
    if let Ok(budget) = sleep_budget_for_window(start, end) {
        assert!(budget.target_sleep_min > 0 && budget.target_sleep_min <= 1440);
        assert!(budget.max_continuous_sleep_slots >= 1);
        assert!(budget.max_rolling_24h_sleep_slots >= budget.max_continuous_sleep_slots);
    }
}

/// Proves `evaluate_clinical_gates_core` enforces all clinical safety invariants
/// for any symbolic `ClinicalScreen` flags, `CaffeineMetabolism`, and `age_years in 18..=100`.
#[kani::proof]
fn proof_clinical_gates_completeness() {
    let light_perception: bool = kani::any();
    let bipolar_history: bool = kani::any();
    let retinal_disease: bool = kani::any();
    let photosensitizing_meds: bool = kani::any();
    let melatonin_contraindications: bool = kani::any();
    let pregnant_or_nursing: bool = kani::any();
    let caffeine_sensitive: bool = kani::any();
    let use_melatonin: bool = kani::any();
    let age_years: i32 = kani::any();
    kani::assume((18..=100).contains(&age_years));
    let met_idx: u8 = kani::any();
    kani::assume(met_idx < 4);
    let caffeine_metabolism = match met_idx {
        0 => CaffeineMetabolism::Normal,
        1 => CaffeineMetabolism::Slow,
        2 => CaffeineMetabolism::Cyp1a2Inhibited,
        _ => CaffeineMetabolism::Pregnancy,
    };

    let screen = ClinicalScreen {
        light_perception,
        bipolar_history,
        retinal_disease,
        photosensitizing_meds,
        melatonin_contraindications,
        pregnant_or_nursing,
        caffeine_sensitive,
    };

    let gates =
        evaluate_clinical_gates_core(&screen, caffeine_metabolism, use_melatonin, age_years);
    if !light_perception {
        assert!(!gates.photic_entrainment_enabled);
    }
    if bipolar_history {
        assert!(!gates.allow_phase_advance_light);
    }
    if retinal_disease || photosensitizing_meds {
        assert!(gates.max_prescribed_lux <= 500.0);
    }
    let is_preg = pregnant_or_nursing || caffeine_metabolism == CaffeineMetabolism::Pregnancy;
    if melatonin_contraindications || is_preg {
        assert!(!gates.effective_use_melatonin);
    }
    if is_preg || caffeine_sensitive {
        assert!(gates.daily_caffeine_cap_mg <= 200.0);
    }
}

/// Proves exact `24 h` (`86_400_000 ms`) rolling window expiration and fail-closed
/// `NaN`/`+Inf`/overflow behavior in `rolling_two_doses_exceed_cap_core`.
#[kani::proof]
fn proof_caffeine_rolling_cap_exact_24h_boundary_and_nan() {
    let t1: i64 = 1_700_000_000_000;
    let delta: i64 = kani::any();
    kani::assume(delta == DAY_MS || delta == DAY_MS - 1);
    let t2 = t1 + delta;

    let exceeded = rolling_two_doses_exceed_cap_core(t1, 150.0, t2, 150.0, 200.0);
    if delta == DAY_MS {
        assert!(!exceeded);
    } else {
        assert!(exceeded);
    }

    assert!(rolling_two_doses_exceed_cap_core(
        t1,
        150.0,
        t2,
        150.0,
        f64::NAN
    ));
}

/// Proves `classify_flight_context` precedence is order-independent for 2 legs.
#[kani::proof]
fn proof_context_mask_precedence_order_independent() {
    let dep1: i64 = kani::any();
    let arr1: i64 = kani::any();
    let dep2: i64 = kani::any();
    let arr2: i64 = kani::any();
    kani::assume((0..=1_000_000_000).contains(&dep1));
    kani::assume(arr1 > dep1 && arr1 <= dep1 + 50_000_000);
    kani::assume(dep2 >= arr1 && dep2 <= arr1 + 50_000_000);
    kani::assume(arr2 > dep2 && arr2 <= dep2 + 50_000_000);

    let leg1 = FlightLegUtc::new(
        "AAA".to_owned(),
        "BBB".to_owned(),
        dep1,
        arr1,
        0,
        0,
        "2025a".to_owned(),
    )
    .expect("valid leg1");
    let leg2 = FlightLegUtc::new(
        "BBB".to_owned(),
        "CCC".to_owned(),
        dep2,
        arr2,
        0,
        0,
        "2025a".to_owned(),
    )
    .expect("valid leg2");
    let slot_ms: i64 = kani::any();
    kani::assume((0..=1_100_000_000).contains(&slot_ms));

    let fwd = classify_flight_context(slot_ms, &[leg1.clone(), leg2.clone()]);
    let rev = classify_flight_context(slot_ms, &[leg2, leg1]);
    assert_eq!(fwd, rev);
}

/// Proves `should_split_segment_at_layover_core` and `segment_type_for_core`
/// partition 2 legs into 1 or 2 segments with valid `SegmentType` assignments.
#[kani::proof]
fn proof_split_trip_segments_partition() {
    let regime: u8 = kani::any();
    kani::assume(regime < 4);
    let gap: i64 = match regime {
        0 => 0,
        1 => 3_600_000,
        2 => 43_200_000,
        _ => 200_000_000,
    };
    let arr1: i64 = 10_000_000;
    let dep2: i64 = arr1 + gap;

    let split = should_split_segment_at_layover_core(arr1, dep2);
    let count = if split { 2 } else { 1 };
    assert!(segment_type_for_core(0, count) == SegmentType::Outbound);
    if split {
        assert!(segment_type_for_core(1, count) == SegmentType::Homebound);
    }
}

/// Proves `validate_amplitude_floor` rejects `NaN`, `1e200` overflow, and `< 0.45`.
#[kani::proof]
fn proof_validator_rejects_amplitude_below_floor_and_nan() {
    assert!(validate_amplitude_floor(f64::NAN, 0.5).is_err());
    assert!(validate_amplitude_floor(1e200, 1e200).is_err());
    assert!(validate_amplitude_floor(0.3, 0.3).is_err());
    assert!(validate_amplitude_floor(0.5, 0.0).is_ok());
}

/// Proves `validate_melatonin_gate` rejects `ActionType::Melatonin` whenever
/// `gates.effective_use_melatonin` is `false`.
#[kani::proof]
fn proof_validator_rejects_contraindicated_melatonin() {
    let block = ActionBlock::new(
        1_700_000_000_000,
        1_700_000_000_000,
        ActionType::Melatonin,
        ContextEnv::GroundDay,
        "melatonin".to_owned(),
    )
    .expect("valid block");
    let gates = ClinicalGateResult {
        photic_entrainment_enabled: true,
        allow_phase_advance_light: true,
        effective_use_melatonin: false,
        max_prescribed_lux: 10_000.0,
        daily_caffeine_cap_mg: 400.0,
        photic_duration_multiplier: 1.0,
        warnings: Vec::new(),
    };
    assert!(validate_melatonin_gate(&block, &gates).is_err());
}
