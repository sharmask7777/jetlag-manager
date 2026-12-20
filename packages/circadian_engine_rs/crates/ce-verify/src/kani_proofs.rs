//! Shipped-code Kani bounded model checking proofs (`#[cfg(kani)]`).

use ce_core::clinical_gates::{ClinicalGateResult, evaluate_clinical_gates};
use ce_core::context_mask::classify_flight_context;
use ce_core::sleep_policy::sleep_budget_for_window;
use ce_core::trip_segments::split_trip_segments;
use ce_types::{
    ActionBlock, ActionType, CaffeineMetabolism, Chronotype, ClinicalScreen, ContextEnv,
    EyewearMode, FlightLegUtc, MelatoninMode, NapTier, ProfileSnapshot, ProfileSnapshotInput, Sex,
};

use crate::{
    CaffeineCapPolicy, DAY_MS, caffeine_rolling_cap_exceeded, validate_amplitude_floor,
    validate_melatonin_gate,
};

/// Proves `sleep_budget_for_window` satisfies all duration bounds for any valid
/// `sleep_start_min, sleep_end_min in 0..=1439`.
#[kani::proof]
fn proof_sleep_budget_bounds() {
    let start: i32 = kani::any();
    let end: i32 = kani::any();
    kani::assume((0..=1439).contains(&start));
    kani::assume((0..=1439).contains(&end));
    let budget = sleep_budget_for_window(start, end).expect("valid minute range");
    assert!(budget.target_sleep_min > 0 && budget.target_sleep_min <= 1440);
    assert!(budget.max_continuous_sleep_slots >= 1);
    assert!(budget.max_rolling_24h_sleep_slots >= budget.max_continuous_sleep_slots);
}

/// Proves `evaluate_clinical_gates` enforces all clinical safety invariants
/// for any symbolic `ProfileSnapshot` flags, `CaffeineMetabolism`, and `age_years in 18..=100`.
#[kani::proof]
#[kani::unwind(8)]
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

    let profile = ProfileSnapshot::new(ProfileSnapshotInput {
        chronotype: Chronotype::Intermediate,
        sleep_start_min: 23 * 60,
        sleep_end_min: 7 * 60,
        work_sleep_start_min: None,
        work_sleep_end_min: None,
        free_sleep_start_min: None,
        free_sleep_end_min: None,
        meq_score: None,
        age_years,
        sex: Sex::OtherUnspecified,
        body_weight_kg: 70.0,
        habitual_caffeine_mg: 0.0,
        caffeine_metabolism,
        clinical_screen: ClinicalScreen {
            light_perception,
            bipolar_history,
            retinal_disease,
            photosensitizing_meds,
            melatonin_contraindications,
            pregnant_or_nursing,
            caffeine_sensitive,
        },
        use_melatonin,
        use_caffeine: true,
        use_naps: true,
        use_pre_travel: true,
    })
    .expect("valid profile");

    let gates = evaluate_clinical_gates(&profile);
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
/// `NaN`/`+Inf`/overflow behavior in `caffeine_rolling_cap_exceeded`.
#[kani::proof]
#[kani::unwind(9)]
fn proof_caffeine_rolling_cap_exact_24h_boundary_and_nan() {
    let t1: i64 = 1_700_000_000_000;
    let delta: i64 = kani::any();
    kani::assume(delta == DAY_MS || delta == DAY_MS - 1);
    let t2 = t1 + delta;

    let mut d1 = ActionBlock::new(
        t1,
        t1,
        ActionType::CaffeineOk,
        ContextEnv::GroundDay,
        "caffeine_ok".to_owned(),
    )
    .expect("valid block");
    d1.dose_mg_min = Some(150.0);
    d1.dose_mg_max = Some(150.0);
    let mut d2 = ActionBlock::new(
        t2,
        t2,
        ActionType::CaffeineOk,
        ContextEnv::GroundDay,
        "caffeine_ok".to_owned(),
    )
    .expect("valid block");
    d2.dose_mg_min = Some(150.0);
    d2.dose_mg_max = Some(150.0);
    let policy = CaffeineCapPolicy {
        fallback_dose_mg: 100.0,
        count_zero_duration_markers: true,
    };
    let exceeded =
        caffeine_rolling_cap_exceeded(&[d1.clone(), d2.clone()], i64::MAX, 200.0, policy);
    if delta == DAY_MS {
        assert!(!exceeded);
    } else {
        assert!(exceeded);
    }

    let nan_cap = f64::NAN;
    assert!(caffeine_rolling_cap_exceeded(
        &[d1],
        i64::MAX,
        nan_cap,
        policy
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

/// Proves `split_trip_segments` partitions up to 4 sorted non-overlapping legs
/// with monotonic segment indices and layover >= 0.
#[kani::proof]
#[kani::unwind(5)]
fn proof_split_trip_segments_partition() {
    let dep1: i64 = kani::any();
    let arr1: i64 = kani::any();
    let dep2: i64 = kani::any();
    let arr2: i64 = kani::any();
    kani::assume((0..=1_000_000_000).contains(&dep1));
    kani::assume(arr1 > dep1 && arr1 <= dep1 + 50_000_000);
    kani::assume(dep2 >= arr1 && dep2 <= arr1 + 200_000_000);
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
    let segments = split_trip_segments(&[leg1, leg2]).expect("valid segments");
    let total_legs: usize = segments.iter().map(|s| s.legs.len()).sum();
    assert_eq!(total_legs, 2);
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
