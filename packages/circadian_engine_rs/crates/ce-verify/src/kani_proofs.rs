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
//! | `proof_context_mask_classification` | 4 | `classify_flight_context`: three `legs.iter().any(..)` scans over 1 leg |
//! | `proof_context_mask_precedence_order_independent` | 4 | `classify_flight_context`: three `legs.iter().any(..)` scans over 2 legs |
//! | `proof_context_mask_precedence_overlapping` | 4 | `classify_flight_context`: three `legs.iter().any(..)` scans over 2 legs |
//! | `proof_sleep_cap_violation_matches_spec` | 4 | independent spec over 3 symbolic actions |
//! | `proof_caffeine_dose_within_cap` | 2 | `caffeine_dose_within_cap`: one-prior scan |

use ce_core::clinical_gates::{ClinicalGateResult, evaluate_clinical_gates_core};
use ce_core::context_mask::classify_flight_context;
use ce_core::sleep_policy::{
    SleepCapViolation, habitual_sleep_duration_min, is_valid_sleep_window, sleep_budget_for_window,
    sleep_cap_violation,
};
use ce_core::trip_segments::{
    SegmentType, segment_type_for_core, should_split_segment_at_layover_core,
};
use ce_types::{
    ActionBlock, ActionType, CaffeineMetabolism, ClinicalScreen, ContextEnv, FlightLegUtc,
};

use crate::{
    CaffeineCapPolicy, DAY_MS, caffeine_dose_within_cap, caffeine_rolling_cap_exceeded,
    rolling_two_doses_exceed_cap_core, validate_amplitude_floor, validate_melatonin_gate,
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
    kani::cover!(age_years == 60);
    kani::cover!(met_idx == 0);
}

/// Proves exact `24 h` (`86_400_000 ms`) rolling window expiration on
/// `rolling_two_doses_exceed_cap_core` and that empty input never exceeds the
/// cap in the shipped `caffeine_rolling_cap_exceeded` validator.
#[kani::proof]
fn proof_caffeine_rolling_cap_exact_24h_boundary_and_nan() {
    let t1: i64 = kani::any();
    kani::assume((DAY_MS..=i64::MAX - DAY_MS).contains(&t1));
    let delta: i64 = kani::any();
    kani::assume(delta == DAY_MS || delta == DAY_MS - 1);
    let t2 = t1 + delta;

    let exceeded = rolling_two_doses_exceed_cap_core(t1, 150.0, t2, 150.0, 200.0);
    kani::cover!(delta == DAY_MS);
    kani::cover!(delta == DAY_MS - 1);
    if delta == DAY_MS {
        assert!(!exceeded);
    } else {
        assert!(exceeded);
    }

    // Empty input never exceeds the cap.
    assert!(!caffeine_rolling_cap_exceeded(
        &[],
        i64::MAX,
        200.0,
        CaffeineCapPolicy {
            fallback_dose_mg: 0.0,
            count_zero_duration_markers: true
        }
    ));
}

/// Proves `rolling_two_doses_exceed_cap_core` fails closed on `NaN`, infinite,
/// and negative doses/caps.
#[kani::proof]
fn proof_caffeine_rolling_nan_fails_closed() {
    let t1: i64 = kani::any();
    kani::assume((DAY_MS..=i64::MAX - DAY_MS).contains(&t1));
    let delta: i64 = kani::any();
    kani::assume(delta == DAY_MS || delta == DAY_MS - 1);
    let t2 = t1 + delta;

    let bad_val: f64 = kani::any();
    kani::assume(!bad_val.is_finite() || bad_val < 0.0);
    assert!(rolling_two_doses_exceed_cap_core(
        t1, bad_val, t2, 50.0, 200.0
    ));
    assert!(rolling_two_doses_exceed_cap_core(
        t1, 50.0, t2, 50.0, bad_val
    ));
}

/// Argument order must not change the 2-dose rolling cap verdict.
#[kani::proof]
fn proof_caffeine_rolling_argument_symmetry() {
    let t1: i64 = kani::any();
    let t2: i64 = kani::any();
    assert_eq!(
        rolling_two_doses_exceed_cap_core(t1, 150.0, t2, 150.0, 200.0),
        rolling_two_doses_exceed_cap_core(t2, 150.0, t1, 150.0, 200.0)
    );
}

/// Pins the 2-dose rolling window against an independent mathematical spec:
/// both doses count iff their separation is strictly under `24 h`.
#[kani::proof]
fn proof_caffeine_rolling_window_spec() {
    let t1: i64 = kani::any();
    kani::assume((DAY_MS..=i64::MAX - DAY_MS).contains(&t1));
    let delta: i64 = kani::any();
    kani::assume((0..=DAY_MS).contains(&delta));
    let t2 = t1 + delta;

    let exceeded = rolling_two_doses_exceed_cap_core(t1, 150.0, t2, 150.0, 200.0);
    let window_total = if delta < DAY_MS { 300.0 } else { 150.0 };
    assert_eq!(exceeded, window_total > 200.0 + 1e-9);
}

/// Fails closed when the `24 h` subtraction overflows at the `i64` extreme:
/// `later.checked_sub(DAY_MS)` overflows only when both timestamps are near `i64::MIN`.
#[kani::proof]
fn proof_caffeine_rolling_i64_overflow_fails_closed() {
    assert!(rolling_two_doses_exceed_cap_core(
        i64::MIN,
        10.0,
        i64::MIN + 1,
        10.0,
        100.0
    ));
}

/// Pins the exact `ContextEnv` at every window boundary for one leg.
#[kani::proof]
#[kani::unwind(4)]
fn proof_context_mask_classification() {
    let dep: i64 = kani::any();
    let dur: i64 = kani::any();
    kani::assume((0..=1_000_000_000).contains(&dep));
    kani::assume((7_200_000..=50_000_000).contains(&dur));
    let arr = dep + dur;
    let leg = FlightLegUtc::new(
        "AAA".to_owned(),
        "BBB".to_owned(),
        dep,
        arr,
        0,
        0,
        "2025a".to_owned(),
    )
    .expect("valid leg");
    let legs = [leg];
    let m = 60_000;
    assert_eq!(classify_flight_context(dep - 120 * m - 1, &legs), None);
    assert_eq!(
        classify_flight_context(dep - 120 * m, &legs),
        Some(ContextEnv::AirportTransit)
    );
    assert_eq!(
        classify_flight_context(dep - 1, &legs),
        Some(ContextEnv::AirportTransit)
    );
    assert_eq!(
        classify_flight_context(dep, &legs),
        Some(ContextEnv::TakeoffLanding)
    );
    assert_eq!(
        classify_flight_context(dep + 30 * m - 1, &legs),
        Some(ContextEnv::TakeoffLanding)
    );
    assert_eq!(
        classify_flight_context(dep + 30 * m, &legs),
        Some(ContextEnv::InFlight)
    );
    assert_eq!(
        classify_flight_context(arr - 30 * m - 1, &legs),
        Some(ContextEnv::InFlight)
    );
    assert_eq!(
        classify_flight_context(arr - 30 * m, &legs),
        Some(ContextEnv::TakeoffLanding)
    );
    assert_eq!(
        classify_flight_context(arr - 1, &legs),
        Some(ContextEnv::TakeoffLanding)
    );
    assert_eq!(
        classify_flight_context(arr, &legs),
        Some(ContextEnv::AirportTransit)
    );
    assert_eq!(
        classify_flight_context(arr + 60 * m - 1, &legs),
        Some(ContextEnv::AirportTransit)
    );
    assert_eq!(classify_flight_context(arr + 60 * m, &legs), None);
}

/// TakeoffLanding beats InFlight when two legs overlap, in either order.
#[kani::proof]
#[kani::unwind(4)]
fn proof_context_mask_precedence_overlapping() {
    let t: i64 = kani::any();
    kani::assume((0..30 * 60_000).contains(&t));
    let long = FlightLegUtc::new(
        "AAA".to_owned(),
        "BBB".to_owned(),
        0,
        36_000_000,
        0,
        0,
        "2025a".to_owned(),
    )
    .expect("valid long");
    let short = FlightLegUtc::new(
        "CCC".to_owned(),
        "DDD".to_owned(),
        18_000_000,
        27_000_000,
        0,
        0,
        "2025a".to_owned(),
    )
    .expect("valid short");
    let slot = 18_000_000 + t;
    assert_eq!(
        classify_flight_context(slot, &[long.clone(), short.clone()]),
        Some(ContextEnv::TakeoffLanding)
    );
    assert_eq!(
        classify_flight_context(slot, &[short, long]),
        Some(ContextEnv::TakeoffLanding)
    );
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

/// Pins the FR-05 layover split boundary against an independent `i128` spec over
/// the full `i64` range: exactly 36 h does not split, 36 h + 1 ms does, and a
/// saturating subtraction underflow never splits.
#[kani::proof]
fn proof_should_split_segment_boundary() {
    let prev_arr_ms: i64 = kani::any();
    let next_dep_ms: i64 = kani::any();
    let expected = (i128::from(next_dep_ms) - i128::from(prev_arr_ms)) > 129_600_000;
    assert_eq!(
        should_split_segment_at_layover_core(prev_arr_ms, next_dep_ms),
        expected
    );
}

/// Pins [`segment_type_for_core`] to the documented mapping for `1..=8`
/// segments: `Outbound` at index 0 (or a single segment), `Homebound` at the
/// last index, `Stopover` in between.
#[kani::proof]
fn proof_segment_type_mapping() {
    let index: usize = kani::any();
    let count: usize = kani::any();
    kani::assume((1..=8).contains(&count) && index < count);
    let expected = if count == 1 || index == 0 {
        SegmentType::Outbound
    } else if index == count - 1 {
        SegmentType::Homebound
    } else {
        SegmentType::Stopover
    };
    assert_eq!(segment_type_for_core(index, count), expected);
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

/// Maps an index in `0..9` to one of the nine [`ActionType`] variants.
fn any_action(index: u8) -> ActionType {
    match index {
        0 => ActionType::SeekLight,
        1 => ActionType::AvoidLight,
        2 => ActionType::Sleep,
        3 => ActionType::Nap,
        4 => ActionType::Melatonin,
        5 => ActionType::CaffeineOk,
        6 => ActionType::CaffeineCutoff,
        7 => ActionType::PeakFatigue,
        _ => ActionType::Neutral,
    }
}

/// Pins [`caffeine_dose_within_cap`] to an independent two-element window spec
/// and proves it is monotone in `cap_mg`.
///
/// The spec counts the prior dose iff it is strictly under 24 h old, and allows
/// the window total up to `cap + 1e-6` (the documented epsilon).
#[kani::proof]
#[kani::unwind(2)]
fn proof_caffeine_dose_within_cap() {
    let at_h: f64 = kani::any();
    let prior_h: f64 = kani::any();
    let dose_mg: f64 = kani::any();
    let prior_mg: f64 = kani::any();
    let cap_mg: f64 = kani::any();
    let cap_hi_mg: f64 = kani::any();
    kani::assume(at_h.is_finite() && at_h >= 0.0 && at_h <= 48.0);
    kani::assume(prior_h.is_finite() && prior_h >= 0.0 && prior_h <= 48.0);
    kani::assume(dose_mg.is_finite() && dose_mg >= 0.0 && dose_mg <= 400.0);
    kani::assume(prior_mg.is_finite() && prior_mg >= 0.0 && prior_mg <= 400.0);
    kani::assume(cap_mg.is_finite() && cap_mg >= 0.0 && cap_mg <= 600.0);
    kani::assume(cap_hi_mg.is_finite() && cap_hi_mg >= 0.0 && cap_hi_mg <= 600.0);

    let prior = [(prior_h, prior_mg)];
    let within = caffeine_dose_within_cap(at_h, &prior, dose_mg, cap_mg);
    let window_total = if at_h - prior_h < 24.0 {
        dose_mg + prior_mg
    } else {
        dose_mg
    };
    assert_eq!(within, window_total <= cap_mg + 1e-6);

    if cap_mg <= cap_hi_mg {
        assert!(!within || caffeine_dose_within_cap(at_h, &prior, dose_mg, cap_hi_mg));
    }
    kani::cover!(within);
    kani::cover!(!within);
}

/// Pins [`sleep_cap_violation`] to an independent window-sum spec over three
/// symbolic slots (each one of all nine `ActionType` variants) and caps `1..=3`.
///
/// Three slots never fill the 96-slot rolling window, so the trailing window at
/// each index is trivially the prefix ending there; the independent spec sums
/// that prefix of `SLEEP|NAP` slots and the current contiguous `SLEEP` run,
/// reporting the first breach in slot order (continuous cap first, matching the
/// implementation).
#[kani::proof]
#[kani::unwind(4)]
fn proof_sleep_cap_violation_matches_spec() {
    let max_continuous: i32 = kani::any();
    let max_rolling: i32 = kani::any();
    kani::assume((1..=3).contains(&max_continuous));
    kani::assume((1..=3).contains(&max_rolling));

    let i0: u8 = kani::any();
    let i1: u8 = kani::any();
    let i2: u8 = kani::any();
    kani::assume(i0 < 9 && i1 < 9 && i2 < 9);
    let actions = [any_action(i0), any_action(i1), any_action(i2)];

    // Independent spec: prefix sum of SLEEP|NAP for the rolling cap, current
    // core SLEEP run for the continuous cap, first breach wins.
    let mut expected: Option<SleepCapViolation> = None;
    let mut run = 0_i32;
    let mut prefix = 0_i32;
    for (at_index, action) in actions.iter().enumerate() {
        if matches!(action, ActionType::Sleep) {
            run = run.saturating_add(1);
        } else {
            run = 0;
        }
        if matches!(action, ActionType::Sleep | ActionType::Nap) {
            prefix = prefix.saturating_add(1);
        }
        if expected.is_none() {
            if run > max_continuous {
                expected = Some(SleepCapViolation::Continuous {
                    at_index,
                    run_slots: run,
                });
            } else if prefix > max_rolling {
                expected = Some(SleepCapViolation::Rolling24h {
                    at_index,
                    window_slots: prefix,
                });
            }
        }
    }

    let actual = sleep_cap_violation(&actions, max_continuous, max_rolling);
    // `None` iff every contiguous run is within the cap and every window is too.
    assert_eq!(actual.is_none(), expected.is_none());
    assert_eq!(actual, expected);
    kani::cover!(actual.is_none());
    kani::cover!(matches!(actual, Some(SleepCapViolation::Continuous { .. })));
    kani::cover!(matches!(actual, Some(SleepCapViolation::Rolling24h { .. })));
}
