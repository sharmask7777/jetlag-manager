//! Shipped-code Kani bounded model checking proofs (`#[cfg(kani)]`).
//!
//! # Unwinding bounds
//!
//! Every harness that reaches a loop carries an explicit `#[kani::unwind(N)]`.
//! Harnesses calling loop-free shipped code (sleep budget, sleep-opportunity
//! membership, clinical gates, amplitude floor, melatonin gate, target-shift
//! trajectory, the `ce-types` constructors, delta-phi wrap) need no bound.
//!
//! | Harness | Bound | Loops covered |
//! | --- | --- | --- |
//! | `proof_context_mask_classification` | 4 | `classify_flight_context`: three `legs.iter().any(..)` scans over 1 leg |
//! | `proof_context_mask_precedence_order_independent` | 4 | `classify_flight_context`: three `legs.iter().any(..)` scans over 2 legs |
//! | `proof_context_mask_precedence_overlapping` | 4 | `classify_flight_context`: three `legs.iter().any(..)` scans over 2 legs |
//! | `proof_sleep_cap_violation_matches_spec` | 4 | independent spec over 3 symbolic actions |
//! | `proof_caffeine_dose_within_cap` | 2 | `caffeine_dose_within_cap`: one-prior scan |
//! | `proof_nap_tiers` | 3 | `validate_nap_tiers`: 2-block scan; `is_nap_duration`: 2-tier scan |
//! | `proof_checkpoint_amplitude` | 2 | `validate_checkpoints`: one-checkpoint scan |
//! | `proof_advance_zone_boundary` | 2 | `has_checkpoint_in_advance_zone`: one-checkpoint scan |
//!
//! `proof_target_delta_bounded` needs no bound. It proves the exact trajectory
//! bound, the flat pre-shift start and the exact post-ramp value for `+/-3 h`
//! shifts, monotonicity against concrete later anchors, and documents the
//! one-ulp `12/pi` round-trip defect at `0.1 rad` (pinned by a native test) -
//! a property relating two symbolic instants is not tractable under Kani 0.68.
//!
//! `proof_sleep_opportunity_membership` and its companion
//! `proof_sleep_opportunity_target_window` also need no bound; their rustdoc
//! records the dimensional split (each harness keeps two symbolic inputs) that
//! keeps them inside the proof budget, and the `ce-core` equivalence test
//! covers what the split drops.

use core::f64::consts::PI;

use ce_core::clinical_gates::{ClinicalGateResult, evaluate_clinical_gates_core};
use ce_core::context_mask::classify_flight_context;
use ce_core::sleep_policy::{
    SleepCapViolation, habitual_sleep_duration_min, is_in_sleep_opportunity, is_sleeping_action,
    is_valid_sleep_window, sleep_budget_for_window, sleep_cap_violation,
};
use ce_core::trip_segments::{
    SegmentType, segment_type_for_core, shortest_shift_delta_phi,
    should_split_segment_at_layover_core,
};
use ce_types::{
    ActionBlock, ActionType, CaffeineMetabolism, ClinicalScreen, ContextEnv, EngineState,
    FlightLegUtc, NapTier, SolverTargetMode, StateCheckpoint,
};

use crate::{
    CaffeineCapPolicy, DAY_MS, SLOT_MS, TargetSpec, caffeine_dose_within_cap,
    caffeine_rolling_cap_exceeded, has_checkpoint_in_advance_zone,
    rolling_two_doses_exceed_cap_core, target_delta_at, validate_amplitude_floor,
    validate_checkpoints, validate_melatonin_gate, validate_nap_tiers,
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

/// Pins [`segment_type_for_core`] to the documented mapping for every segment
/// count: `Outbound` at index 0 (or a single segment), `Homebound` at the last
/// index, `Stopover` in between.
///
/// `count` is fully symbolic (`usize`, assumed `>= 1`, no upper cap): the
/// function is branch-only, so the unbounded count needs no unwinding. The
/// implementation uses `count.saturating_sub(1)` where the independent spec
/// uses `count - 1`; under `count >= 1` the two agree.
#[kani::proof]
fn proof_segment_type_mapping() {
    let index: usize = kani::any();
    let count: usize = kani::any();
    kani::assume(count >= 1 && index < count);
    let expected = if count == 1 || index == 0 {
        SegmentType::Outbound
    } else if index == count - 1 {
        SegmentType::Homebound
    } else {
        SegmentType::Stopover
    };
    assert_eq!(segment_type_for_core(index, count), expected);
    kani::cover!(count == 1);
    kani::cover!(count > 1 && index == 0);
    kani::cover!(count > 1 && index == count - 1);
    kani::cover!(count > 2 && index > 0 && index < count - 1);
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
/// implementation). The same symbolic actions then isolate each dimension with
/// a generous opposite cap, proving the continuous-run and rolling-window
/// contracts separately.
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

    // The predicate itself is exactly SLEEP|NAP: each symbolic index spans
    // all nine variants, so three of them cover the whole enum.
    for action in actions {
        assert_eq!(
            is_sleeping_action(action),
            matches!(action, ActionType::Sleep | ActionType::Nap)
        );
    }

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

    // Continuous dimension alone: a generous rolling cap isolates the core
    // `SLEEP` run rule (the contract of the former `validate_continuous_sleep_cap`).
    let continuous_only = sleep_cap_violation(&actions, max_continuous, i32::MAX);
    let mut expected_continuous: Option<SleepCapViolation> = None;
    let mut isolated_run = 0_i32;
    for (at_index, action) in actions.iter().enumerate() {
        if matches!(action, ActionType::Sleep) {
            isolated_run += 1;
        } else {
            isolated_run = 0;
        }
        if isolated_run > max_continuous {
            expected_continuous = Some(SleepCapViolation::Continuous {
                at_index,
                run_slots: isolated_run,
            });
            break;
        }
    }
    assert_eq!(continuous_only, expected_continuous);

    // Rolling dimension alone: a generous continuous cap isolates the 24 h
    // window rule (the contract of the former `validate_rolling_sleep_cap`).
    let rolling_only = sleep_cap_violation(&actions, i32::MAX, max_rolling);
    let mut expected_rolling: Option<SleepCapViolation> = None;
    let mut isolated_window = 0_i32;
    for (at_index, action) in actions.iter().enumerate() {
        if matches!(action, ActionType::Sleep | ActionType::Nap) {
            isolated_window += 1;
        }
        if isolated_window > max_rolling {
            expected_rolling = Some(SleepCapViolation::Rolling24h {
                at_index,
                window_slots: isolated_window,
            });
            break;
        }
    }
    assert_eq!(rolling_only, expected_rolling);
}

/// Pins [`is_in_sleep_opportunity`] to an independent exact `i128` spec:
/// membership is 24 h periodic, the shifted window is
/// `[sleep_start, sleep_start + target_sleep)` mod 24 h, and its first instant
/// outside is exactly `target_sleep` minutes after the shifted local window
/// start.
///
/// `target_delta_h` is symbolic on the dyadic `1/256 h` grid in
/// `[-12 h, 12 h]`: the shift is then an exact half-millisecond multiple
/// (`k * 14_062.5 ms`) and every f64 step is exact (all magnitudes stay below
/// `2^53`), so the `i128` spec runs in half-milliseconds and is the
/// real-arithmetic answer. Odd `k` reaches both fractional branches of the
/// wrap. A finer grid makes `target_delta_h * 3_600_000` inexact in f64 and
/// the shipped rounding part of the semantics; Kani 0.68 also mis-models f64
/// `%`, which neither side uses here.
///
/// REDUCTION: `slot_mid_ms` (2 days) and `target_delta_h` (dyadic grid) stay
/// symbolic, but `sleep_start_min`, `target_sleep_min` and `home_offset_min`
/// are pinned to one representative window (a window wrapping past midnight,
/// an 8 h target, a negative home offset). Every additional symbolic operand
/// multiplied the proof cost by roughly an order of magnitude - the three
/// symbolic-dimension shape did not finish in 28 min, and with the dyadic grid
/// two dimensions verify in about a minute - so the dimensions are split
/// across this harness and [`proof_sleep_opportunity_target_window`] instead.
/// The pinned dimensions still enter the arithmetic (the window is 8 h long,
/// wraps past midnight, and is on a negative-offset clock), and the `ce-core`
/// equivalence test covers them natively.
#[kani::proof]
fn proof_sleep_opportunity_membership() {
    let slot_mid_ms: i64 = kani::any();
    kani::assume((0..=2 * DAY_MS).contains(&slot_mid_ms));
    let k: i16 = kani::any();
    kani::assume((-3072..=3072).contains(&k));
    check_sleep_opportunity(slot_mid_ms, -480, 1380, 480, k);
    // Half-millisecond instants, where the fractional part decides.
    kani::cover!(k % 2 != 0);
}

/// Pins the `target_sleep_min` dimension of [`is_in_sleep_opportunity`] over
/// `240..=720` with the shift on the whole-hour grid.
///
/// Companion to [`proof_sleep_opportunity_membership`] (same exact spec, same
/// pinned window/clock) - the dimensions are split because each additional
/// symbolic operand multiplies the proof cost.
#[kani::proof]
fn proof_sleep_opportunity_target_window() {
    let slot_mid_ms: i64 = kani::any();
    kani::assume((0..=2 * DAY_MS).contains(&slot_mid_ms));
    let target_sleep_min: i32 = kani::any();
    kani::assume((240..=720).contains(&target_sleep_min));
    let delta_h: i8 = kani::any();
    kani::assume((-12..=12).contains(&delta_h));
    check_sleep_opportunity(
        slot_mid_ms,
        -480,
        1380,
        target_sleep_min,
        i16::from(delta_h) * 64,
    );
}

/// Asserts the exact membership spec for `k / 256 h` shifts, including both
/// boundary instants and 24 h periodicity; every other input is passed in.
fn check_sleep_opportunity(
    slot_mid_ms: i64,
    home_offset_min: i32,
    sleep_start_min: i32,
    target_sleep_min: i32,
    k: i16,
) {
    let target_delta_h = f64::from(k) / 256.0;

    let member = is_in_sleep_opportunity(
        slot_mid_ms,
        home_offset_min,
        sleep_start_min,
        target_sleep_min,
        target_delta_h,
    );

    // Independent spec in exact i128 half-milliseconds: every quantity is
    // doubled, so the `k / 256 h` shift is the integer `k * 28_125` and no
    // value needs a fractional type.
    let half_minute = i128::from(2 * 60_000);
    let two_days = 2 * i128::from(DAY_MS);
    let start2 = i128::from(sleep_start_min) * half_minute;
    let target2 = i128::from(target_sleep_min) * half_minute;
    let shifted2 = i128::from(slot_mid_ms) * 2 + i128::from(home_offset_min) * half_minute
        - start2
        - i128::from(k) * 28_125;
    let elapsed2 = shifted2.rem_euclid(two_days);

    // Membership is exactly `elapsed < target` (both doubled).
    assert_eq!(member, elapsed2 < target2);

    // The same iff as the shifted window `[start, start + target)` mod 24 h:
    // rebase `elapsed` at the absolute local midnight without another wrap.
    let mut local_of_day2 = elapsed2 + start2;
    if local_of_day2 >= two_days {
        local_of_day2 -= two_days;
    }
    let window_end2 = start2 + target2;
    let in_window = if window_end2 <= two_days {
        (start2..window_end2).contains(&local_of_day2)
    } else {
        local_of_day2 >= start2 || local_of_day2 < window_end2 - two_days
    };
    assert_eq!(member, in_window);

    // Exact boundary at half-millisecond resolution: the last instant inside
    // and the first instant outside.
    if elapsed2 == target2 - 1 {
        assert!(member);
    }
    if elapsed2 == target2 {
        assert!(!member);
    }

    // 24 h periodicity (`slot_mid_ms + DAY_MS` stays in i64: at most 3 days).
    assert_eq!(
        member,
        is_in_sleep_opportunity(
            slot_mid_ms + DAY_MS,
            home_offset_min,
            sleep_start_min,
            target_sleep_min,
            target_delta_h,
        )
    );

    kani::cover!(member);
    kani::cover!(!member);
    kani::cover!(elapsed2 == 0);
    kani::cover!(window_end2 > two_days);
}

/// Builds a checkpoint at `timestamp_utc_ms` with oscillator state `(x, xc)` and
/// otherwise default fields.
fn checkpoint_at(timestamp_utc_ms: i64, x: f64, xc: f64) -> StateCheckpoint {
    StateCheckpoint {
        timestamp_utc_ms,
        state: EngineState {
            x,
            xc,
            ..EngineState::default()
        },
        predicted_cbtmin_ms: 0,
    }
}

/// Pins nap tiers to the single duration source: a nap block is accepted iff its
/// duration is exactly 2 or 6 slots (the [`NapTier::duration_slots`] values), and
/// back-to-back naps are rejected.
#[kani::proof]
#[kani::unwind(3)]
fn proof_nap_tiers() {
    let slots: i64 = kani::any();
    kani::assume((0..=8).contains(&slots));
    let dur_ms = slots * SLOT_MS;
    let nap = ActionBlock::new(
        0,
        dur_ms,
        ActionType::Nap,
        ContextEnv::GroundDay,
        "nap".to_owned(),
    )
    .expect("end >= start");
    // Independent spec: the only nap durations are the 30 and 90 minute tiers.
    let expected_ok = matches!(slots, 2 | 6);
    assert_eq!(validate_nap_tiers(&[&nap]).is_ok(), expected_ok);
    // The tier table itself is authoritative.
    assert_eq!(NapTier::Power15Min.duration_slots(), 2);
    assert_eq!(NapTier::Recovery75Min.duration_slots(), 6);
    // Two adjacent naps are rejected even when both durations are valid.
    let second = ActionBlock::new(
        dur_ms,
        dur_ms.saturating_mul(2),
        ActionType::Nap,
        ContextEnv::GroundDay,
        "nap".to_owned(),
    )
    .expect("end >= start");
    if expected_ok {
        assert!(validate_nap_tiers(&[&nap, &second]).is_err());
    }
    kani::cover!(expected_ok);
    kani::cover!(!expected_ok);
}

/// Proves `validate_checkpoints` accepts exactly the finite oscillator states at
/// or above the `0.45` amplitude floor, and rejects the empty checkpoint list.
///
/// The exact predicate is the documented one: both components finite, their
/// squared amplitude finite (overflow fails closed), and `x² + xc² >= 0.45²`.
#[kani::proof]
#[kani::unwind(2)]
fn proof_checkpoint_amplitude() {
    let x: f64 = kani::any();
    let xc: f64 = kani::any();
    let sq = x * x + xc * xc;
    let expected = x.is_finite() && xc.is_finite() && sq.is_finite() && sq >= 0.45 * 0.45;
    assert_eq!(
        validate_checkpoints(&[checkpoint_at(0, x, xc)]).is_ok(),
        expected
    );
    assert!(validate_checkpoints(&[]).is_err());
    kani::cover!(expected);
    kani::cover!(!expected);
}

/// Pins `has_checkpoint_in_advance_zone` to the exact bipolar advance-zone
/// boundary and span: only checkpoints inside `[block.start, block.end]` count,
/// and for those the zone is exactly `[18 h, 24 h)` before `CBTmin`, i.e. phase
/// in `[pi/2, pi)`, i.e. `x <= 0` and `xc > 0`.
#[kani::proof]
#[kani::unwind(2)]
fn proof_advance_zone_boundary() {
    let x: f64 = kani::any();
    let xc: f64 = kani::any();
    kani::assume((-1.0..=1.0).contains(&x) && (-1.0..=1.0).contains(&xc));
    // Keep each axis either exactly zero or at least 1e-9 away from it, so the
    // phase cannot round across a boundary ray (`atan2` has ~1e-16 resolution).
    kani::assume((x == 0.0 || x.abs() >= 1e-9) && (xc == 0.0 || xc.abs() >= 1e-9));
    let offset: i64 = kani::any();
    kani::assume((-1..=1).contains(&offset));
    let block = ActionBlock::new(
        0,
        0,
        ActionType::SeekLight,
        ContextEnv::GroundDay,
        "advance".to_owned(),
    )
    .expect("point-in-time block");
    let expected = offset == 0 && x <= 0.0 && xc > 0.0;
    assert_eq!(
        has_checkpoint_in_advance_zone(&block, &[checkpoint_at(offset, x, xc)]),
        expected
    );
    // Exact boundary: `atan2(1, 0) == pi/2` makes `h_until_cbt` exactly 18.0, so
    // the inclusive `>=` accepts it; a hair below rejects, a hair above accepts.
    assert!(has_checkpoint_in_advance_zone(
        &block,
        &[checkpoint_at(0, 0.0, 1.0)]
    ));
    assert!(!has_checkpoint_in_advance_zone(
        &block,
        &[checkpoint_at(0, 1e-9, 1.0)]
    ));
    assert!(has_checkpoint_in_advance_zone(
        &block,
        &[checkpoint_at(0, -1e-9, 1.0)]
    ));
    kani::cover!(expected);
    kani::cover!(!expected);
}

/// Proves the target-shift trajectory is bounded by the solved shift, flat
/// before the ramp starts, exact at and after ramp completion, and monotone
/// while the ramp is still growing.
///
/// Each property relates one symbolic instant to at most one concrete instant:
/// a property relating two symbolic instants ran for hours without a verdict,
/// so monotonicity is checked against concrete later anchors instead. The
/// timeline is concrete (two pre-travel days, one travel day, then the
/// five-day ramp), the instant spans a window around it, and the solved shift
/// takes one representative value per sign plus the `0.1` rad case where the
/// `12/pi` round trip is documented to overshoot by one ulp; the rate
/// arithmetic is piecewise in `t - start` and `t - departure`, so the window
/// still exercises every regime.
#[kani::proof]
fn proof_target_delta_bounded() {
    // The exact bound holds at both of these shifts.
    check_target_trajectory(3.0, 0.0);
    check_target_trajectory(-3.0, 0.0);
    // KNOWN DEFECT: at `delta_phi = 0.1` the `12/pi` round trip returns one ulp
    // above the shift just before ramp completion (`0.10000000000000002`), so
    // the exact bound is false there. The documented tolerance keeps this case
    // covered, and the native
    // `target_delta_overshoots_by_one_ulp_at_tenth_radian` test pins the
    // concrete violation (see task-7 report, Concern 2).
    check_target_trajectory(0.1, 1e-12);
}

/// Asserts the target trajectory contracts for one solved shift `delta_phi`
/// at a symbolic instant over the concrete timeline used by
/// [`proof_target_delta_bounded`]; `tolerance` is zero except for the
/// documented one-ulp defect at `delta_phi = 0.1`.
fn check_target_trajectory(delta_phi: f64, tolerance: f64) {
    let t: i64 = kani::any();
    kani::assume((-DAY_MS..=7 * DAY_MS).contains(&t));
    let target = TargetSpec {
        shift_start_ms: 0,
        departure_ms: DAY_MS,
        ramp_end_ms: 6 * DAY_MS,
        delta_phi,
        mode: SolverTargetMode::FinalDestination,
        turnaround: None,
    };
    let at = target_delta_at(&target, t);
    // Bound: the trajectory never overshoots the solved shift (exactly, for a
    // zero tolerance).
    assert!(at.abs() <= delta_phi.abs() + tolerance);
    // Exact at and after ramp completion.
    assert!(t < target.ramp_end_ms || at == delta_phi);
    // Flat before the ramp starts.
    assert!(t > target.shift_start_ms || at == 0.0);
    // Monotone: every instant before an anchor is ordered against the
    // anchor's value, including anchors at and past ramp completion.
    check_anchor(&target, t, at, 0, tolerance);
    check_anchor(&target, t, at, DAY_MS / 2, tolerance);
    check_anchor(&target, t, at, DAY_MS, tolerance);
    check_anchor(&target, t, at, 2 * DAY_MS, tolerance);
    check_anchor(&target, t, at, 4 * DAY_MS, tolerance);
    check_anchor(&target, t, at, 5 * DAY_MS, tolerance);
    check_anchor(&target, t, at, 6 * DAY_MS, tolerance);
    check_anchor(&target, t, at, 7 * DAY_MS, tolerance);
    kani::cover!(at == delta_phi);
    kani::cover!(at == 0.0);
    kani::cover!(at != 0.0 && at.abs() < delta_phi.abs());
}

/// Asserts the monotone contract at one concrete `anchor`: when `t <= anchor`,
/// the trajectory at `t` is at most (for a positive shift) or at least (for a
/// negative shift) the trajectory at the anchor, within `tolerance`.
fn check_anchor(target: &TargetSpec, t: i64, at: f64, anchor: i64, tolerance: f64) {
    if t <= anchor {
        let at_anchor = target_delta_at(target, anchor);
        if target.delta_phi > 0.0 {
            assert!(at <= at_anchor + tolerance);
        } else {
            assert!(at >= at_anchor - tolerance);
        }
    }
}

/// Pins `ActionBlock::new` to its documented contract: `Ok` iff
/// `end_utc_ms >= start_utc_ms`, and on success the block preserves both
/// instants and fills the default overlay fields (`priority == 1`, all optional
/// overlays `None`).
///
/// The guidance string is passed empty and checked with `is_empty`: comparing
/// `String` contents pulls an unbounded `memcmp` into the harness.
#[kani::proof]
fn proof_action_block_new() {
    let start: i64 = kani::any();
    let end: i64 = kani::any();
    let valid = end >= start;
    let block = ActionBlock::new(
        start,
        end,
        ActionType::Sleep,
        ContextEnv::GroundNight,
        String::new(),
    );
    assert_eq!(block.is_ok(), valid);
    if valid {
        let block = block.expect("end >= start is valid");
        assert_eq!(block.start_utc_ms, start);
        assert_eq!(block.end_utc_ms, end);
        assert_eq!(block.action_type, ActionType::Sleep);
        assert_eq!(block.context_env, ContextEnv::GroundNight);
        assert!(block.guidance_code.is_empty());
        assert_eq!(block.priority, 1);
        assert!(block.target_lux_min.is_none());
        assert!(block.target_lux_max.is_none());
        assert!(block.dose_mg_min.is_none());
        assert!(block.dose_mg_max.is_none());
        assert!(block.eyewear_mode.is_none());
        assert!(block.melatonin_mode.is_none());
        assert!(block.nap_tier.is_none());
    }
    kani::cover!(valid);
    kani::cover!(!valid);
}

/// Pins `FlightLegUtc::new` to its documented contract: `Ok` iff the arrival is
/// strictly after the departure and both timezone offsets are in the valid
/// `[-720, 840]` minute range, and on success the numeric fields are preserved.
///
/// The string fields are passed empty and checked with `is_empty`: comparing
/// `String` contents pulls an unbounded `memcmp` into the harness.
#[kani::proof]
fn proof_flight_leg_new() {
    let dep: i64 = kani::any();
    let arr: i64 = kani::any();
    let dep_offset: i32 = kani::any();
    let arr_offset: i32 = kani::any();
    let valid =
        arr > dep && (-720..=840).contains(&dep_offset) && (-720..=840).contains(&arr_offset);
    let leg = FlightLegUtc::new(
        String::new(),
        String::new(),
        dep,
        arr,
        dep_offset,
        arr_offset,
        String::new(),
    );
    assert_eq!(leg.is_ok(), valid);
    if valid {
        let leg = leg.expect("valid leg");
        assert_eq!(leg.dep_utc_ms, dep);
        assert_eq!(leg.arr_utc_ms, arr);
        assert_eq!(leg.dep_tz_offset_min, dep_offset);
        assert_eq!(leg.arr_tz_offset_min, arr_offset);
        assert!(leg.origin_iata.is_empty());
        assert!(leg.dest_iata.is_empty());
        assert!(leg.tzdata_version.is_empty());
    }
    kani::cover!(valid);
    kani::cover!(!valid);
}

/// Pins the `shortest_shift_delta_phi` wrap for offsets in the valid
/// `[-720, 840]` minute range.
///
/// The exact independent spec is the mathematical shortest signed shift in
/// `i64` (no saturation is reachable in the valid range, so the `i32`
/// saturating arithmetic of the implementation cannot differ): the
/// representative lies in `[-720, 719]` and the angle is its exact rational
/// image `2*pi*s/1440` (the `f64` map itself is shared with the implementation;
/// the wrap is the property under test). Independently of that formula:
/// - the angle lies in the shipped half-open range `[-pi, pi)` (the `(-pi, pi]`
///   convention is the same angle set, but `-pi` is what `-720` maps to, exactly);
/// - it is zero exactly at a zero shift, and keeps the representative's sign;
/// - swapping the offsets negates it modulo `2*pi`: the swapped angle is the
///   exact negation, except at the `-pi` boundary where both directions return
///   `-pi` (the two then differ by exactly `2*pi`).
#[kani::proof]
fn proof_shortest_shift_delta_phi_wrap() {
    let home: i32 = kani::any();
    let dest: i32 = kani::any();
    kani::assume((-720..=840).contains(&home) && (-720..=840).contains(&dest));

    let raw = i64::from(home) - i64::from(dest);
    let shift64 = (raw + 720).rem_euclid(1440) - 720;
    assert!((-720..=719).contains(&shift64));
    let shift: i32 = i32::try_from(shift64).expect("shortest shift fits i32");

    let delta = shortest_shift_delta_phi(home, dest);
    assert_eq!(delta, 2.0 * PI * f64::from(shift) / 1440.0);
    assert!(delta >= -PI && delta < PI);
    assert_eq!(delta == 0.0, shift == 0);
    assert_eq!(delta > 0.0, shift > 0);
    assert_eq!(delta < 0.0, shift < 0);

    let swapped = shortest_shift_delta_phi(dest, home);
    assert!(delta == -swapped || (delta == -PI && swapped == -PI));
    assert_eq!(shortest_shift_delta_phi(home, home), 0.0);

    kani::cover!(delta > 0.0);
    kani::cover!(delta < 0.0);
    kani::cover!(delta == 0.0);
    kani::cover!(delta == -PI);
    kani::cover!(delta == -swapped);
    kani::cover!(delta == -PI && swapped == -PI);
}
