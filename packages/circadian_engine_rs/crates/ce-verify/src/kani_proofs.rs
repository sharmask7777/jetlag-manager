//! Shipped-code Kani bounded model checking proofs (`#[cfg(kani)]`).
//!
//! # Unwinding bounds
//!
//! Every harness that reaches a loop carries an explicit `#[kani::unwind(N)]`.
//! Harnesses calling loop-free shipped code (sleep budget, clinical gates,
//! amplitude floor, melatonin gate) need no bound.
//!
//! | Harness | Bound | Loops covered |
//! | --- | --- | --- |
//! | `proof_caffeine_rolling_cap_exact_24h_boundary_and_nan` | 4 | `caffeine_rolling_cap_exceeded`: block scan over 2 blocks, dose expansion, 2-dose insertion sort, rolling-window scan with `retain` |
//! | `proof_context_mask_precedence_order_independent` | 4 | `classify_flight_context`: three `legs.iter().any(..)` scans over 2 legs |
//! | `proof_split_trip_segments_boundary` | 6 | `split_trip_segments`: `legs.windows(2)` over 2 legs plus run collection/segment mapping over at most 2 runs; harness segment scan over at most 2 segments |

use ce_core::clinical_gates::{ClinicalGateResult, evaluate_clinical_gates_core};
use ce_core::context_mask::classify_flight_context;
use ce_core::sleep_policy::{
    habitual_sleep_duration_min, is_valid_sleep_window, sleep_budget_for_window,
};
use ce_core::trip_segments::{SegmentType, split_trip_segments};
use ce_types::{
    ActionBlock, ActionType, CaffeineMetabolism, ClinicalScreen, ContextEnv, FlightLegUtc,
};

use crate::{
    CaffeineCapPolicy, DAY_MS, caffeine_rolling_cap_exceeded, rolling_two_doses_exceed_cap_core,
    validate_amplitude_floor, validate_melatonin_gate,
};

/// Pins the exact sleep-budget derivation and validity contract:
/// `Ok` iff the window is valid, `target == habitual.clamp(360, 570)`,
/// `max_continuous == min(600, target + 90) / 15`,
/// `max_rolling == min(660, target + 120) / 15`.
#[kani::proof]
fn proof_sleep_budget_exact() {
    let start: i32 = kani::any();
    let end: i32 = kani::any();
    kani::assume((0..=1439).contains(&start));
    kani::assume((0..=1439).contains(&end));
    let duration = habitual_sleep_duration_min(start, end);
    let expected_valid = (240..=720).contains(&duration);
    assert_eq!(is_valid_sleep_window(start, end), expected_valid);
    if expected_valid {
        let budget = sleep_budget_for_window(start, end).expect("valid window builds a budget");
        let target = duration.clamp(360, 570);
        assert_eq!(budget.target_sleep_min, target);
        assert_eq!(budget.max_continuous_sleep_slots, 600.min(target + 90) / 15);
        assert_eq!(
            budget.max_rolling_24h_sleep_slots,
            660.min(target + 120) / 15
        );
    } else {
        assert!(sleep_budget_for_window(start, end).is_err());
    }
}

/// Proves `evaluate_clinical_gates_core` enforces all clinical safety invariants
/// across all 5 `CaffeineMetabolism` variants (including `Fast`), any symbolic
/// `ClinicalScreen` flags, and `age_years in 18..=100`.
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
    kani::assume(met_idx < 5);
    let caffeine_metabolism = match met_idx {
        0 => CaffeineMetabolism::Fast,
        1 => CaffeineMetabolism::Normal,
        2 => CaffeineMetabolism::Slow,
        3 => CaffeineMetabolism::Cyp1a2Inhibited,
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
    } else {
        assert!(gates.photic_entrainment_enabled);
    }
    if bipolar_history {
        assert!(!gates.allow_phase_advance_light);
    } else {
        assert!(gates.allow_phase_advance_light);
    }
    if retinal_disease || photosensitizing_meds {
        assert!(gates.max_prescribed_lux <= 500.0);
    } else {
        assert!(gates.max_prescribed_lux == 10_000.0);
    }
    let is_preg = pregnant_or_nursing || caffeine_metabolism == CaffeineMetabolism::Pregnancy;
    if melatonin_contraindications || is_preg {
        assert!(!gates.effective_use_melatonin);
    } else {
        assert!(gates.effective_use_melatonin == use_melatonin);
    }
    if is_preg || caffeine_sensitive {
        assert!(gates.daily_caffeine_cap_mg <= 200.0);
    } else {
        assert!(gates.daily_caffeine_cap_mg == 400.0);
    }
    if age_years >= 60 {
        assert!(gates.photic_duration_multiplier == 1.35);
    } else {
        assert!(gates.photic_duration_multiplier == 1.0);
    }
}

/// Proves exact `24 h` (`86_400_000 ms`) rolling window expiration and fail-closed
/// `NaN`/`+Inf`/negative behavior on both `rolling_two_doses_exceed_cap_core` and
/// the shipped `caffeine_rolling_cap_exceeded` validator function.
#[kani::proof]
#[kani::unwind(4)]
fn proof_caffeine_rolling_cap_exact_24h_boundary_and_nan() {
    let t1: i64 = kani::any();
    kani::assume((DAY_MS..=i64::MAX - DAY_MS).contains(&t1));
    let delta: i64 = kani::any();
    kani::assume(delta == DAY_MS || delta == DAY_MS - 1);
    let t2 = t1 + delta;

    let exceeded = rolling_two_doses_exceed_cap_core(t1, 150.0, t2, 150.0, 200.0);
    if delta == DAY_MS {
        assert!(!exceeded);
    } else {
        assert!(exceeded);
    }

    // Fail-closed on NaN, negative, and infinite doses/caps.
    let bad_val: f64 = kani::any();
    kani::assume(!bad_val.is_finite() || bad_val < 0.0);
    assert!(rolling_two_doses_exceed_cap_core(
        t1, bad_val, t2, 50.0, 200.0
    ));
    assert!(rolling_two_doses_exceed_cap_core(
        t1, 50.0, t2, 50.0, bad_val
    ));

    // Exercise the shipped validator function directly with 2 zero-duration markers.
    let b1 = ActionBlock::new(
        t1,
        t1,
        ActionType::CaffeineOk,
        ContextEnv::GroundDay,
        "caffeine_ok".to_owned(),
    );
    let b2 = ActionBlock::new(
        t2,
        t2,
        ActionType::CaffeineOk,
        ContextEnv::GroundDay,
        "caffeine_ok".to_owned(),
    );
    if let (Ok(mut b1), Ok(mut b2)) = (b1, b2) {
        b1.priority = 2;
        b1.dose_mg_min = Some(150.0);
        b1.dose_mg_max = Some(150.0);
        b2.priority = 2;
        b2.dose_mg_min = Some(150.0);
        b2.dose_mg_max = Some(150.0);
        let policy = CaffeineCapPolicy {
            fallback_dose_mg: 0.0,
            count_zero_duration_markers: true,
        };
        let shipped = caffeine_rolling_cap_exceeded(&[b1, b2], i64::MAX, 200.0, policy);
        if delta == DAY_MS {
            assert!(!shipped);
        } else {
            assert!(shipped);
        }
    }
}

/// Proves `classify_flight_context` precedence is order-independent for 2 non-overlapping legs.
#[kani::proof]
#[kani::unwind(4)]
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

/// Pins the FR-05 boundary: exactly 36 h does not split, 36 h + 1 ms does;
/// segment types and leg coverage are exact.
#[kani::proof]
#[kani::unwind(6)]
fn proof_split_trip_segments_boundary() {
    let gap: i64 = kani::any();
    kani::assume((0..=300_000_000).contains(&gap));
    let arr1: i64 = 10_000_000_000;
    let leg1 = FlightLegUtc::new(
        "AAA".to_owned(),
        "BBB".to_owned(),
        arr1 - 21_600_000,
        arr1,
        0,
        0,
        "2025a".to_owned(),
    )
    .expect("valid leg1");
    let leg2 = FlightLegUtc::new(
        "BBB".to_owned(),
        "CCC".to_owned(),
        arr1 + gap,
        arr1 + gap + 21_600_000,
        0,
        0,
        "2025a".to_owned(),
    )
    .expect("valid leg2");
    let segs = split_trip_segments(&[leg1, leg2]).expect("non-empty legs");
    if gap > 36 * 3_600_000 {
        assert_eq!(segs.len(), 2);
        assert_eq!(segs[0].segment_type, SegmentType::Outbound);
        assert_eq!(segs[1].segment_type, SegmentType::Homebound);
    } else {
        assert_eq!(segs.len(), 1);
        assert_eq!(segs[0].segment_type, SegmentType::Outbound);
    }
    assert_eq!(segs.iter().map(|s| s.legs.len()).sum::<usize>(), 2);
    assert!(split_trip_segments(&[]).is_err());
}

/// Symbolically proves `validate_amplitude_floor` rejects non-finite inputs,
/// squared overflow, and any amplitude strictly below `0.45`.
#[kani::proof]
fn proof_validator_rejects_amplitude_below_floor_and_nan() {
    let x: f64 = kani::any();
    let xc: f64 = kani::any();
    let res = validate_amplitude_floor(x, xc);
    if !x.is_finite() || !xc.is_finite() {
        assert!(res.is_err());
    } else {
        let sq = x * x + xc * xc;
        if !sq.is_finite() || sq < 0.45 * 0.45 {
            assert!(res.is_err());
        } else {
            assert!(res.is_ok());
        }
    }
}

/// Symbolically proves `validate_melatonin_gate` rejects `ActionType::Melatonin`
/// iff `gates.effective_use_melatonin` is `false`.
#[kani::proof]
fn proof_validator_rejects_contraindicated_melatonin() {
    let effective_use_melatonin: bool = kani::any();
    let is_mel: bool = kani::any();
    let action_type = if is_mel {
        ActionType::Melatonin
    } else {
        ActionType::Neutral
    };
    let block = ActionBlock::new(
        1_700_000_000_000,
        1_700_000_000_000,
        action_type,
        ContextEnv::GroundDay,
        "test".to_owned(),
    )
    .expect("valid block");
    let gates = ClinicalGateResult {
        photic_entrainment_enabled: true,
        allow_phase_advance_light: true,
        effective_use_melatonin,
        max_prescribed_lux: 10_000.0,
        daily_caffeine_cap_mg: 400.0,
        photic_duration_multiplier: 1.0,
        warnings: Vec::new(),
    };
    let res = validate_melatonin_gate(&block, &gates);
    if is_mel && !effective_use_melatonin {
        assert!(res.is_err());
    } else {
        assert!(res.is_ok());
    }
}
