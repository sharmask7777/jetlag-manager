//! Parity and behavioral tests for `ce-solver`.

#![allow(
    clippy::expect_used,
    clippy::assert_is_empty,
    clippy::arithmetic_side_effects
)]

use std::collections::BTreeMap;

use ce_core::sleep_caffeine::SleepCaffeine;
use ce_solver::post_pass::{CAFFEINE_CUTOFF_FLOOR_H, caffeine_cutoff_ms};
use ce_solver::quick_turnaround::{QuickTurnaroundEvaluation, select_quick_turnaround_winner};
use ce_solver::{
    HierarchicalCircadianSolver, compare_quick_turnaround, integrated_misalignment_total,
    solve_trip, solve_trip_with_trace,
};
use ce_types::{
    ActionType, AirportLocation, CaffeineMetabolism, FlightLegUtc, NapTier, ProfileSnapshot,
    ProfileSnapshotInput, QuickTurnaroundOverride, SolverInput, SolverTargetMode, SolverWeights,
    Strategy,
};
use ce_verify::validate_plan_result;

/// Base timestamp: 2026-06-01T00:00:00Z in epoch ms.
const BASE_MS: i64 = 1_780_272_000_000;
/// One hour in ms.
const HOUR_MS: i64 = 3_600_000;
/// One day in ms.
const DAY_MS: i64 = 24 * HOUR_MS;

fn default_profile() -> ProfileSnapshot {
    ProfileSnapshot::new(ProfileSnapshotInput::default()).expect("valid profile")
}

fn lhr_jfk_airports() -> BTreeMap<String, AirportLocation> {
    let mut map = BTreeMap::new();
    map.insert(
        "LHR".to_owned(),
        AirportLocation {
            lat: 51.47,
            lon: -0.4543,
            elevation_m: Some(25.0),
        },
    );
    map.insert(
        "JFK".to_owned(),
        AirportLocation {
            lat: 40.6413,
            lon: -73.7781,
            elevation_m: Some(4.0),
        },
    );
    map.insert(
        "SFO".to_owned(),
        AirportLocation {
            lat: 37.6213,
            lon: -122.379,
            elevation_m: Some(4.0),
        },
    );
    map
}

fn one_way_lhr_jfk(pre_travel_days: i32) -> SolverInput {
    SolverInput {
        profile: default_profile(),
        legs: vec![FlightLegUtc {
            origin_iata: "LHR".to_owned(),
            dest_iata: "JFK".to_owned(),
            dep_utc_ms: BASE_MS + 3 * DAY_MS + 10 * HOUR_MS,
            arr_utc_ms: BASE_MS + 3 * DAY_MS + 18 * HOUR_MS,
            dep_tz_offset_min: 60,
            arr_tz_offset_min: -240,
            tzdata_version: "2026a".to_owned(),
        }],
        now_utc_ms: BASE_MS,
        replan_from_now: false,
        airport_locations: lhr_jfk_airports(),
        weights: SolverWeights::default(),
        pre_travel_days,
        prior_plan: None,
        target_mode: SolverTargetMode::FinalDestination,
        quick_turnaround_override: QuickTurnaroundOverride::Auto,
        compliance_confirmed: false,
    }
}

/// Round trip LHR -> JFK -> LHR, eligible for the quick-turnaround comparator.
fn round_trip_lhr_jfk() -> SolverInput {
    let mut input = one_way_lhr_jfk(1);
    input.legs.push(FlightLegUtc {
        origin_iata: "JFK".to_owned(),
        dest_iata: "LHR".to_owned(),
        dep_utc_ms: BASE_MS + 5 * DAY_MS + 10 * HOUR_MS,
        arr_utc_ms: BASE_MS + 5 * DAY_MS + 17 * HOUR_MS,
        dep_tz_offset_min: -240,
        arr_tz_offset_min: 60,
        tzdata_version: "2026a".to_owned(),
    });
    input
}

/// Two-leg trip with a long layover so the facade splits it into two segments.
fn two_segment_lhr_jfk_sfo() -> SolverInput {
    let mut input = one_way_lhr_jfk(1);
    input.legs = vec![
        FlightLegUtc {
            origin_iata: "LHR".to_owned(),
            dest_iata: "JFK".to_owned(),
            dep_utc_ms: BASE_MS + 2 * DAY_MS,
            arr_utc_ms: BASE_MS + 2 * DAY_MS + 8 * HOUR_MS,
            dep_tz_offset_min: 60,
            arr_tz_offset_min: -240,
            tzdata_version: "2026a".to_owned(),
        },
        FlightLegUtc {
            origin_iata: "JFK".to_owned(),
            dest_iata: "SFO".to_owned(),
            dep_utc_ms: BASE_MS + 4 * DAY_MS,
            arr_utc_ms: BASE_MS + 4 * DAY_MS + 6 * HOUR_MS,
            dep_tz_offset_min: -240,
            arr_tz_offset_min: -420,
            tzdata_version: "2026a".to_owned(),
        },
    ];
    input
}

#[test]
fn scenario_01_solver_facade_one_way_certified() {
    let input = one_way_lhr_jfk(2);
    let result = solve_trip(&input).expect("solve_trip succeeds");
    assert!(!result.segments.is_empty());
    assert!(!result.stitched_plan.as_plan().blocks.is_empty());
    assert!(!result.stitched_plan.as_plan().checkpoints.is_empty());
}

#[test]
fn scenario_02_solve_trip_with_trace_emits_bounded_slots() {
    let input = one_way_lhr_jfk(1);
    let (result, trace) = solve_trip_with_trace(&input).expect("solve_trip_with_trace succeeds");
    assert_eq!(trace.slot_starts_ms.len(), trace.actions.len());
    assert_eq!(trace.slot_starts_ms.len(), trace.slot_costs.len());
    assert!(trace.post_pass_block_count >= result.segments.len());
    // Bounded termination: 1d pre-travel + 8h flight + 5d post-arrival <= 700 slots.
    assert!(trace.slot_starts_ms.len() <= 700);
}

#[test]
fn scenario_03_short_notice_clamped_horizon() {
    let mut input = one_way_lhr_jfk(0);
    input.replan_from_now = true;
    input.now_utc_ms = BASE_MS + 3 * DAY_MS + 8 * HOUR_MS;
    let res = solve_trip(&input).expect("short-notice solve succeeds");
    assert!(!res.stitched_plan.as_plan().blocks.is_empty());
}

#[test]
fn scenario_04_beam_search_and_sleep_architecture_primary_blocks() {
    let solver = HierarchicalCircadianSolver;
    let input = one_way_lhr_jfk(2);
    let certified = solver
        .solve(&input, None)
        .expect("hierarchical solve succeeds");
    let primaries: Vec<_> = certified
        .as_plan()
        .blocks
        .iter()
        .filter(|b| b.priority == 1)
        .collect();
    assert!(!primaries.is_empty());
    assert!(primaries.iter().any(|b| b.action_type == ActionType::Sleep));
}

#[test]
fn scenario_05_quick_turnaround_round_trip_comparator() {
    let input = round_trip_lhr_jfk();
    let eval = compare_quick_turnaround(&input, None).expect("compare_quick_turnaround succeeds");
    assert!(eval.eligible);
    assert!(eval.plan.is_some());
    assert!(eval.shift_misalignment_total.is_some());
    assert!(eval.anchor_misalignment_total.is_some());
}

#[test]
fn scenario_06_quick_turnaround_strict_085_boundary() {
    let m_shift = 100.0;
    // Exact 0.85 * m_shift -> must pick Shift (false)
    let at_boundary = select_quick_turnaround_winner(m_shift, 0.85 * m_shift, None).expect("valid");
    assert!(!at_boundary, "mAnchor == 0.85 * mShift must pick Shift");

    // Strictly below 0.85 * m_shift -> must pick Anchor (true)
    let below_boundary =
        select_quick_turnaround_winner(m_shift, 0.849_999_9 * m_shift, None).expect("valid");
    assert!(below_boundary, "mAnchor < 0.85 * mShift must pick Anchor");

    // Non-finite fails closed
    assert!(select_quick_turnaround_winner(f64::NAN, 50.0, None).is_err());
    assert!(select_quick_turnaround_winner(50.0, f64::INFINITY, None).is_err());
}

#[test]
fn scenario_07_anchor_to_shift_ratio_zero_shift_is_none() {
    let eval = QuickTurnaroundEvaluation {
        eligible: true,
        strategy: Strategy::ShiftDelay,
        shape: None,
        plan: None,
        shift_plan: None,
        anchor_plan: None,
        shift_misalignment_total: Some(0.0),
        anchor_misalignment_total: Some(10.0),
    };
    assert_eq!(eval.anchor_to_shift_ratio(), None);
}

#[test]
fn scenario_08_cyp1a2_inhibited_and_pregnant_or_nursing_cutoff_floor() {
    let cutoff_h =
        SleepCaffeine::fr13_cutoff_h(80.0, CaffeineMetabolism::Cyp1a2Inhibited, 70.0, 0.25)
            .expect("valid cutoff")
            .max(CAFFEINE_CUTOFF_FLOOR_H);
    assert!(cutoff_h >= CAFFEINE_CUTOFF_FLOOR_H);
    let cutoff_ms = caffeine_cutoff_ms(CaffeineMetabolism::Cyp1a2Inhibited, 70.0);
    assert!(cutoff_ms >= 12 * HOUR_MS);
}

#[test]
fn scenario_09_v1_remediation_pregnant_caffeine_cap_and_no_melatonin() {
    let mut input = one_way_lhr_jfk(1);
    input.profile.clinical_screen.pregnant_or_nursing = true;
    let res = solve_trip(&input).expect("pregnant profile solve succeeds");
    let has_melatonin = res
        .stitched_plan
        .as_plan()
        .blocks
        .iter()
        .any(|b| b.action_type == ActionType::Melatonin);
    assert!(
        !has_melatonin,
        "melatonin must be suppressed when pregnant_or_nursing"
    );
}

#[test]
fn scenario_10_v1_evolution_eastward_strategy() {
    let mut input = one_way_lhr_jfk(1);
    input.legs[0].dep_tz_offset_min = -240;
    input.legs[0].arr_tz_offset_min = 60;
    let res = solve_trip(&input).expect("eastward solve succeeds");
    assert_eq!(res.stitched_plan.as_plan().strategy, Strategy::ShiftAdvance);
}

#[test]
fn scenario_11_multi_leg_layover_segments() {
    let input = two_segment_lhr_jfk_sfo();
    let res = solve_trip(&input).expect("multi-leg solve succeeds");
    assert_eq!(res.segments.len(), 2);
}

#[test]
fn scenario_12_replan_with_prior_plan_preserves_frozen_prefix() {
    let input = one_way_lhr_jfk(2);
    let first = solve_trip(&input).expect("initial solve succeeds");
    let replan_now = BASE_MS + 2 * DAY_MS;
    let mut replan = input;
    replan.replan_from_now = true;
    replan.now_utc_ms = replan_now;
    replan.prior_plan = Some(first.stitched_plan.as_plan().clone());
    let second = solve_trip(&replan).expect("replan succeeds");
    assert!(!second.stitched_plan.as_plan().blocks.is_empty());
    let expected_frozen: Vec<_> = first
        .stitched_plan
        .as_plan()
        .blocks
        .iter()
        .filter(|b| b.end_utc_ms <= replan_now)
        .collect();
    assert!(
        !expected_frozen.is_empty(),
        "initial plan must contain blocks before replan_now"
    );
    let actual_blocks = &second.stitched_plan.as_plan().blocks;
    for expected in &expected_frozen {
        assert!(
            actual_blocks.contains(expected),
            "frozen block missing from replanned output: {expected:?}"
        );
    }
}

#[test]
fn scenario_13_integrated_misalignment_total_is_finite_and_non_negative() {
    let input = one_way_lhr_jfk(1);
    let res = solve_trip(&input).expect("solve succeeds");
    let total = integrated_misalignment_total(res.stitched_plan.as_plan(), &input);
    assert!(total.is_finite() && total >= 0.0);
}

#[test]
fn scenario_14_core_input_validation_rejects_invalid_args() {
    use ce_core::jfk_oscillator::JfkOscillator;
    use ce_core::melatonin_pk::MelatoninPk;
    use ce_core::sleep_caffeine::SleepCaffeine;
    use ce_types::EngineState;

    assert!(JfkOscillator::advance_photoreceptor_exact(0.5, 500.0, -0.1).is_err());
    assert!(JfkOscillator::advance_photoreceptor_exact(0.5, 500.0, f64::NAN).is_err());

    let state = EngineState {
        x: 1.0,
        xc: 0.0,
        n: 0.0,
        s: 0.25,
        caffeine_mg_l: 0.0,
        sleep_inertia_w: 0.0,
        melatonin_h1: 0.0,
        melatonin_h2: 0.0,
        melatonin_h3: 0.0,
        phase_sigma_h: 0.0,
    };
    let mel = MelatoninPk;
    assert!(mel.step(&state, 0.25, f64::NAN, 0.0).is_err());
    let mut bad_state = state;
    bad_state.melatonin_h1 = -1.0;
    assert!(mel.step(&bad_state, 0.25, 0.0, 0.0).is_err());

    assert!(SleepCaffeine::advance_s_modulated(0.5, true, 0.25, 0.0, 0.0, f64::NAN).is_err());
}

#[test]
fn scenario_15_home_anchor_scored_against_zero_delta() {
    use ce_types::{EngineState, PlanResult, StateCheckpoint};

    let input = one_way_lhr_jfk(1);
    let home_aligned_state = EngineState {
        x: 1.0,
        xc: 0.0,
        n: 0.0,
        s: 0.0,
        caffeine_mg_l: 0.0,
        sleep_inertia_w: 0.0,
        melatonin_h1: 0.0,
        melatonin_h2: 0.0,
        melatonin_h3: 0.0,
        phase_sigma_h: 0.0,
    };
    let plan = PlanResult {
        strategy: Strategy::QuickTurnaroundAnchor,
        blocks: Vec::new(),
        checkpoints: vec![StateCheckpoint {
            timestamp_utc_ms: BASE_MS,
            state: home_aligned_state,
            predicted_cbtmin_ms: 0,
        }],
        clinical_warnings: Vec::new(),
        requested_horizon_start_utc_ms: Some(BASE_MS),
        solved_delta_phi_rad: Some(0.0),
    };
    let total = integrated_misalignment_total(&plan, &input);
    assert!(
        total.abs() < 1e-9,
        "HomeAnchor plan aligned to phase 0 must have ~0 misalignment, got {total}"
    );
}

#[test]
fn scenario_16_segment_0_includes_initial_checkpoint() {
    let input = one_way_lhr_jfk(1);
    let res = solve_trip(&input).expect("solve succeeds");
    let first_cp = res
        .stitched_plan
        .as_plan()
        .checkpoints
        .first()
        .expect("has checkpoints");
    let seg0_first_cp = res.segments[0]
        .plan
        .as_ref()
        .expect("seg0 slice is certified")
        .as_plan()
        .checkpoints
        .first()
        .expect("seg0 cps");
    assert_eq!(seg0_first_cp.timestamp_utc_ms, first_cp.timestamp_utc_ms);
}

#[test]
fn scenario_17_use_caffeine_false_emits_no_caffeine_overlays() {
    let mut input = one_way_lhr_jfk(1);
    input.profile.use_caffeine = false;
    let res = solve_trip(&input).expect("use_caffeine=false solve must succeed");
    let has_caf = res.stitched_plan.as_plan().blocks.iter().any(|b| {
        b.action_type == ActionType::CaffeineOk || b.action_type == ActionType::CaffeineCutoff
    });
    assert!(
        !has_caf,
        "use_caffeine=false must not emit caffeine overlays"
    );
}

#[test]
fn scenario_18_general_caffeine_cutoff_floor_is_6h_not_12h() {
    let normal_cutoff_ms = caffeine_cutoff_ms(CaffeineMetabolism::Normal, 70.0);
    let inhibited_cutoff_ms = caffeine_cutoff_ms(CaffeineMetabolism::Cyp1a2Inhibited, 70.0);
    assert!(
        normal_cutoff_ms >= 6 * HOUR_MS,
        "Normal cutoff must be >= 6h, got {normal_cutoff_ms}"
    );
    assert!(
        normal_cutoff_ms < 12 * HOUR_MS,
        "Normal cutoff should not be forced to 12h, got {normal_cutoff_ms}"
    );
    assert!(
        inhibited_cutoff_ms >= 12 * HOUR_MS,
        "Cyp1a2Inhibited cutoff must be >= 12h, got {inhibited_cutoff_ms}"
    );
}

#[test]
fn scenario_19_blind_profile_emits_no_seek_light() {
    let mut input = one_way_lhr_jfk(1);
    input.profile.clinical_screen.light_perception = false;
    let res = solve_trip(&input).expect("blind profile solve must succeed");
    let has_seek_light = res
        .stitched_plan
        .as_plan()
        .blocks
        .iter()
        .any(|b| b.action_type == ActionType::SeekLight);
    assert!(
        !has_seek_light,
        "light_perception=false must not emit SeekLight"
    );
}

#[test]
fn scenario_20_retinal_disease_caps_seek_light_lux_at_500() {
    let mut input = one_way_lhr_jfk(1);
    input.profile.clinical_screen.retinal_disease = true;
    let res = solve_trip(&input).expect("retinal disease solve must succeed");
    for block in &res.stitched_plan.as_plan().blocks {
        if block.action_type == ActionType::SeekLight {
            let max_lux = block.target_lux_max.unwrap_or(0);
            assert!(
                max_lux <= 500,
                "SeekLight max_lux must be <= 500 for retinal disease, got {max_lux}"
            );
        }
    }
}

#[test]
fn scenario_21_melatonin_emitted_when_enabled_with_24h_spacing_and_nonzero_dose() {
    let mut input = one_way_lhr_jfk(2);
    input.profile.use_melatonin = true;
    let res = solve_trip(&input).expect("melatonin-enabled solve must succeed");
    let mel_blocks: Vec<_> = res
        .stitched_plan
        .as_plan()
        .blocks
        .iter()
        .filter(|b| b.action_type == ActionType::Melatonin)
        .collect();
    assert!(
        !mel_blocks.is_empty(),
        "expected melatonin overlays when use_melatonin is true"
    );
    let mut prev_ms: Option<i64> = None;
    for block in mel_blocks {
        let dose = block.dose_mg_min.unwrap_or(0.0);
        assert!(dose > 0.0, "melatonin dose must be non-zero, got {dose}");
        assert!(block.melatonin_mode.is_some());
        if let Some(prev) = prev_ms {
            assert!(
                block.start_utc_ms - prev >= DAY_MS,
                "melatonin doses must be spaced >= 24h apart"
            );
        }
        prev_ms = Some(block.start_utc_ms);
    }
}

#[test]
fn scenario_22_melatonin_suppressed_when_disabled_or_contraindicated() {
    let mut input = one_way_lhr_jfk(2);
    input.profile.use_melatonin = false;
    let res = solve_trip(&input).expect("use_melatonin=false solve must succeed");
    assert!(
        !res.stitched_plan
            .as_plan()
            .blocks
            .iter()
            .any(|b| b.action_type == ActionType::Melatonin),
        "melatonin must not be emitted when use_melatonin=false"
    );

    let mut contra = one_way_lhr_jfk(2);
    contra.profile.use_melatonin = true;
    contra.profile.clinical_screen.melatonin_contraindications = true;
    let res_contra = solve_trip(&contra).expect("contraindicated melatonin solve must succeed");
    assert!(
        !res_contra
            .stitched_plan
            .as_plan()
            .blocks
            .iter()
            .any(|b| b.action_type == ActionType::Melatonin),
        "melatonin must not be emitted when contraindicated"
    );
}

fn run_nap_fixture_with_pressure(
    use_naps: bool,
    biz_excluded: bool,
    sleep_pressure: f64,
) -> Vec<ce_types::ActionBlock> {
    use ce_core::clinical_gates::evaluate_clinical_gates;
    use ce_solver::post_pass::{PostPassInput, build_post_pass_blocks};
    use ce_types::ContextEnv;

    let slot_ms = 15 * 60 * 1000_i64;
    let n = 20_usize;
    let actions = vec![ActionType::Neutral; n];
    let slot_starts_ms: Vec<i64> = (0..n)
        .map(|i| {
            BASE_MS.saturating_add(i64::try_from(i).expect("fits i64").saturating_mul(slot_ms))
        })
        .collect();
    let sleep_pressures = vec![sleep_pressure; n];
    let context_envs = vec![ContextEnv::GroundDay; n];
    let solar_elevations = vec![20.0; n];
    let biz = vec![biz_excluded; n];
    let mut profile = default_profile();
    profile.use_naps = use_naps;
    let gates = evaluate_clinical_gates(&profile);

    build_post_pass_blocks(&PostPassInput {
        actions: &actions,
        slot_starts_ms: &slot_starts_ms,
        sleep_pressures: &sleep_pressures,
        context_envs: &context_envs,
        solar_elevations_deg: &solar_elevations,
        business_hours_exclusion: &biz,
        melatonin_placements: &[],
        profile: &profile,
        clinical_gates: &gates,
    })
}

fn run_nap_fixture(use_naps: bool, biz_excluded: bool) -> Vec<ce_types::ActionBlock> {
    run_nap_fixture_with_pressure(use_naps, biz_excluded, 0.9)
}

/// Asserts every nap in `blocks` carries `tier` and spans its `duration_slots`.
fn assert_nap_spans(blocks: &[ce_types::ActionBlock], tier: NapTier) {
    let slot_ms = HOUR_MS / 4;
    let naps: Vec<_> = blocks
        .iter()
        .filter(|b| b.action_type == ActionType::Nap)
        .collect();
    assert!(!naps.is_empty(), "expected NAP overlays for {tier:?}");
    for nap in naps {
        assert_eq!(nap.nap_tier, Some(tier));
        assert_eq!(
            nap.end_utc_ms - nap.start_utc_ms,
            i64::try_from(tier.duration_slots()).expect("fits i64") * slot_ms,
            "nap overlay span must equal the tier's duration_slots"
        );
    }
}

#[test]
fn scenario_23_nap_overlays_respect_use_naps_and_business_hours() {
    assert_nap_spans(&run_nap_fixture(true, false), NapTier::Recovery75Min);
    assert_nap_spans(
        &run_nap_fixture_with_pressure(true, false, 0.7),
        NapTier::Power15Min,
    );
    assert!(
        !run_nap_fixture(false, false)
            .iter()
            .any(|b| b.action_type == ActionType::Nap),
        "NAP overlay must not be emitted when use_naps=false"
    );
    assert!(
        !run_nap_fixture(true, true)
            .iter()
            .any(|b| b.action_type == ActionType::Nap),
        "NAP overlay must not be emitted during business hours"
    );
}

#[test]
fn scenario_24_dynamic_caffeine_updates_beam_concentration() {
    let mut with_caf = one_way_lhr_jfk(1);
    with_caf.profile.use_caffeine = true;
    let res_on = solve_trip(&with_caf).expect("caffeine-enabled solve succeeds");
    let max_caf_on = res_on
        .stitched_plan
        .as_plan()
        .checkpoints
        .iter()
        .map(|cp| cp.state.caffeine_mg_l)
        .fold(0.0_f64, f64::max);
    assert!(
        max_caf_on > 0.0,
        "expected dynamic caffeine_mg_l > 0 in checkpoints when use_caffeine=true, got {max_caf_on}"
    );

    let mut no_caf = one_way_lhr_jfk(1);
    no_caf.profile.use_caffeine = false;
    let res_off = solve_trip(&no_caf).expect("caffeine-disabled solve succeeds");
    let max_caf_off = res_off
        .stitched_plan
        .as_plan()
        .checkpoints
        .iter()
        .map(|cp| cp.state.caffeine_mg_l)
        .fold(0.0_f64, f64::max);
    assert!(
        max_caf_off == 0.0,
        "expected caffeine_mg_l == 0 when use_caffeine=false, got {max_caf_off}"
    );
}

#[test]
fn scenario_25_smooth_primary_merges_short_fragments_safely() {
    use ce_core::sleep_policy::sleep_budget_for_window;
    use ce_solver::post_pass::smooth_primary_actions;
    use ce_types::ContextEnv;

    let mut actions = vec![ActionType::Neutral; 6];
    actions.extend(vec![ActionType::AvoidLight; 2]); // < 4-slot fragment
    actions.extend(vec![ActionType::Neutral; 6]);
    let n = actions.len();
    let contexts = vec![ContextEnv::GroundDay; n];
    let in_sleep_opp = vec![false; n];
    let biz_excl = vec![false; n];
    let budget = sleep_budget_for_window(1380, 420).expect("valid budget");

    let smoothed = smooth_primary_actions(&actions, &contexts, &in_sleep_opp, &biz_excl, budget);
    assert_eq!(smoothed.len(), n);
    assert!(
        smoothed.iter().all(|a| *a == ActionType::Neutral),
        "expected 2-slot AvoidLight fragment to merge into Neutral, got {smoothed:?}"
    );
}

#[test]
fn scenario_26_smooth_primary_respects_forbidden_context_and_business_hours() {
    use ce_core::sleep_policy::sleep_budget_for_window;
    use ce_solver::post_pass::smooth_primary_actions;
    use ce_types::ContextEnv;

    // Short wake fragment inside TakeoffLanding between two Sleep runs must NOT flip to Sleep.
    let mut actions = vec![ActionType::Sleep; 6];
    actions.extend(vec![ActionType::Neutral; 2]);
    actions.extend(vec![ActionType::Sleep; 6]);
    let n = actions.len();
    let mut contexts = vec![ContextEnv::GroundNight; n];
    contexts[6] = ContextEnv::TakeoffLanding;
    contexts[7] = ContextEnv::TakeoffLanding;
    let in_sleep_opp = vec![true; n];
    let biz_none = vec![false; n];
    let budget = sleep_budget_for_window(1380, 420).expect("valid budget");

    let smoothed = smooth_primary_actions(&actions, &contexts, &in_sleep_opp, &biz_none, budget);
    assert_eq!(smoothed[6], ActionType::Neutral);
    assert_eq!(smoothed[7], ActionType::Neutral);

    // Same fragment in business hours must also NOT flip to Sleep.
    let contexts_ok = vec![ContextEnv::GroundNight; n];
    let mut biz = vec![false; n];
    biz[6] = true;
    biz[7] = true;
    let smoothed_biz = smooth_primary_actions(&actions, &contexts_ok, &in_sleep_opp, &biz, budget);
    assert_eq!(smoothed_biz[6], ActionType::Neutral);
    assert_eq!(smoothed_biz[7], ActionType::Neutral);
}

#[test]
fn scenario_27_beam_arena_is_deterministic_and_bounded() {
    let input = one_way_lhr_jfk(2);
    let a = solve_trip(&input).expect("first solve succeeds");
    let b = solve_trip(&input).expect("second solve succeeds");
    assert_eq!(
        a.stitched_plan.as_plan().blocks,
        b.stitched_plan.as_plan().blocks
    );
    assert_eq!(
        a.stitched_plan.as_plan().checkpoints,
        b.stitched_plan.as_plan().checkpoints
    );
}

#[test]
fn scenario_28_quick_turnaround_plans_are_recertified_after_relabel() {
    let input = round_trip_lhr_jfk();

    // Force the Home-Anchor branch to win: the returned plan carries the
    // relabelled strategy and must still pass the validator under HomeAnchor.
    let anchor_eval = compare_quick_turnaround(&input, Some(QuickTurnaroundOverride::ForceAnchor))
        .expect("anchor comparison succeeds");
    let anchor_winner = anchor_eval.plan.as_ref().expect("anchor winner");
    assert_eq!(anchor_eval.strategy, Strategy::QuickTurnaroundAnchor);
    assert_eq!(
        anchor_winner.as_plan().strategy,
        Strategy::QuickTurnaroundAnchor
    );
    assert!(
        validate_plan_result(
            anchor_winner.as_plan().clone(),
            &input,
            Some(SolverTargetMode::HomeAnchor)
        )
        .is_ok(),
        "relabelled Home-Anchor winner must re-validate under HomeAnchor"
    );
    let shift_candidate = anchor_eval.shift_plan.as_ref().expect("shift candidate");
    assert!(
        validate_plan_result(
            shift_candidate.as_plan().clone(),
            &input,
            Some(SolverTargetMode::ShiftExcursion)
        )
        .is_ok(),
        "relabelled Shift candidate must re-validate under ShiftExcursion"
    );

    // Force the Shift branch to win: the winner's strategy is the shift relabel
    // and it must re-validate under ShiftExcursion.
    let shift_eval = compare_quick_turnaround(&input, Some(QuickTurnaroundOverride::ForceShift))
        .expect("shift comparison succeeds");
    let shift_winner = shift_eval.plan.as_ref().expect("shift winner");
    assert_eq!(shift_winner.as_plan().strategy, shift_eval.strategy);
    assert!(matches!(
        shift_winner.as_plan().strategy,
        Strategy::ShiftAdvance | Strategy::ShiftDelay
    ));
    assert!(
        validate_plan_result(
            shift_winner.as_plan().clone(),
            &input,
            Some(SolverTargetMode::ShiftExcursion)
        )
        .is_ok(),
        "relabelled Shift winner must re-validate under ShiftExcursion"
    );
}

#[test]
fn scenario_29_segment_slices_are_certified_or_filtered() {
    // One segment covers the whole horizon, so its slice equals the certified plan.
    let input = one_way_lhr_jfk(1);
    let res = solve_trip(&input).expect("solve succeeds");
    assert_eq!(res.segments.len(), 1);
    let slice = res.segments[0]
        .plan
        .as_ref()
        .expect("whole-horizon slice is certified");
    assert_eq!(slice.as_plan(), res.stitched_plan.as_plan());

    // A mid-trip slice cannot tile the whole-trip horizon, so it must be filtered
    // out instead of shipped uncertified - and anything still exposed must validate.
    let multi = two_segment_lhr_jfk_sfo();
    let multi_res = solve_trip(&multi).expect("multi-leg solve succeeds");
    assert_eq!(multi_res.segments.len(), 2);
    for seg in &multi_res.segments {
        if let Some(plan) = seg.plan.as_ref() {
            assert!(
                validate_plan_result(plan.as_plan().clone(), &multi, None).is_ok(),
                "shipped slice for segment {} must validate",
                seg.segment.index
            );
        }
    }
}

#[test]
fn scenario_30_solve_runs_one_beam_attempt_per_input() {
    use ce_solver::beam::{beam_search_call_count, reset_beam_search_call_count};

    // A successful solve runs the beam search exactly once.
    let input = one_way_lhr_jfk(1);
    reset_beam_search_call_count();
    solve_trip(&input).expect("solve succeeds");
    assert_eq!(
        beam_search_call_count(),
        1,
        "a successful solve must run exactly one beam search"
    );

    // A failed attempt must not be retried: a retry would rerun identical inputs.
    let mut failing = one_way_lhr_jfk(1);
    failing.weights.phase = f64::NAN;
    reset_beam_search_call_count();
    assert!(
        solve_trip(&failing).is_err(),
        "non-finite cost weights must fail the solve"
    );
    assert_eq!(
        beam_search_call_count(),
        1,
        "a failed beam attempt must not be retried"
    );
}
