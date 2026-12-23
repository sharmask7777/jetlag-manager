//! Unit tests for `ce-verify` (`CertifiedPlan`, `validate_plan_result`, rolling caffeine cap, and warning parity).

#![allow(
    clippy::expect_used,
    clippy::indexing_slicing,
    clippy::arithmetic_side_effects,
    clippy::redundant_clone
)]

use std::collections::BTreeMap;

use ce_core::context_mask::ContextMask;
use ce_types::{
    ActionBlock, ActionType, AirportLocation, CaffeineMetabolism, Chronotype, ClinicalScreen,
    ContextEnv, EngineState, FlightLegUtc, NapTier, PlanResult, ProfileSnapshot,
    ProfileSnapshotInput, Sex, SolverInput, SolverWeights, StateCheckpoint, Strategy,
};
use ce_verify::{
    CaffeineCapPolicy, caffeine_dose_within_cap, caffeine_rolling_cap_exceeded,
    current_profile_clinical_warning_codes, validate_amplitude_floor, validate_plan_result,
};

const SLOT_MS: i64 = 15 * 60 * 1000;
const DAY_MS: i64 = 24 * 60 * 60 * 1000;

fn base_profile() -> ProfileSnapshot {
    ProfileSnapshot::new(ProfileSnapshotInput {
        chronotype: Chronotype::Intermediate,
        sleep_start_min: 23 * 60,
        sleep_end_min: 7 * 60,
        work_sleep_start_min: None,
        work_sleep_end_min: None,
        free_sleep_start_min: None,
        free_sleep_end_min: None,
        meq_score: None,
        age_years: 35,
        sex: Sex::Male,
        body_weight_kg: 70.0,
        caffeine_metabolism: CaffeineMetabolism::Normal,
        habitual_caffeine_mg: 100.0,
        clinical_screen: ClinicalScreen::default(),
        use_melatonin: true,
        use_caffeine: true,
        use_naps: true,
        use_pre_travel: false,
    })
    .expect("valid profile")
}

fn base_input(profile: ProfileSnapshot) -> SolverInput {
    let dep_ms = 1_700_000_100_000;
    let arr_ms = dep_ms + 8 * 3_600_000;
    let legs = vec![
        FlightLegUtc::new(
            "JFK".to_owned(),
            "LHR".to_owned(),
            dep_ms,
            arr_ms,
            -300,
            0,
            "2024b".to_owned(),
        )
        .expect("valid leg"),
    ];
    let mut airports = BTreeMap::new();
    airports.insert(
        "JFK".to_owned(),
        AirportLocation::new(40.6413, -73.7781, Some(4.0)).expect("valid jfk"),
    );
    airports.insert(
        "LHR".to_owned(),
        AirportLocation::new(51.4700, -0.4543, Some(25.0)).expect("valid lhr"),
    );
    SolverInput::new(
        profile,
        legs,
        dep_ms - DAY_MS,
        false,
        airports,
        SolverWeights::default(),
    )
    .expect("valid solver input")
}

fn valid_primary_blocks(input: &SolverInput) -> Vec<ActionBlock> {
    let first_leg = &input.legs[0];
    let last_leg = &input.legs[input.legs.len() - 1];
    let start = first_leg.dep_utc_ms - (first_leg.dep_utc_ms.rem_euclid(SLOT_MS));
    let raw_end = last_leg.arr_utc_ms + 5 * DAY_MS;
    let rem = raw_end.rem_euclid(SLOT_MS);
    let end = if rem == 0 {
        raw_end
    } else {
        raw_end + (SLOT_MS - rem)
    };

    let mut blocks = Vec::new();
    let mut t = start;
    while t < end {
        let mut iata = first_leg.origin_iata.as_str();
        for leg in &input.legs {
            if t >= leg.arr_utc_ms {
                iata = leg.dest_iata.as_str();
            }
        }
        let loc = &input.airport_locations[iata];
        let env = ContextMask::for_slot(t, &input.legs, loc.lat, loc.lon).expect("env");
        let mut block = ActionBlock::new(
            t,
            t + SLOT_MS,
            ActionType::Neutral,
            env,
            "neutral".to_owned(),
        )
        .expect("valid block");
        block.priority = 1;
        block.target_lux_min = Some(0);
        block.target_lux_max = Some(250);
        blocks.push(block);
        t += SLOT_MS;
    }
    blocks
}

fn valid_plan(input: &SolverInput) -> PlanResult {
    let blocks = valid_primary_blocks(input);
    let start = blocks[0].start_utc_ms;
    let cp = StateCheckpoint {
        timestamp_utc_ms: start,
        predicted_cbtmin_ms: start,
        state: EngineState {
            x: 0.8,
            xc: 0.0,
            n: 0.5,
            s: 0.0,
            caffeine_mg_l: 0.0,
            melatonin_h1: 0.0,
            melatonin_h2: 0.0,
            melatonin_h3: 0.0,
            sleep_inertia_w: 0.0,
            phase_sigma_h: 0.5,
        },
    };
    let expected_delta = ce_core::trip_segments::shortest_shift_delta_phi(
        input.legs[0].dep_tz_offset_min,
        input.legs[input.legs.len() - 1].arr_tz_offset_min,
    );
    PlanResult::new(
        blocks,
        vec![cp],
        Strategy::ShiftAdvance,
        Some(expected_delta),
        Vec::new(),
    )
    .expect("valid plan")
}

fn make_caffeine_marker(ms: i64, mg: f64) -> ActionBlock {
    let mut b = ActionBlock::new(
        ms,
        ms,
        ActionType::CaffeineOk,
        ContextEnv::GroundDay,
        "caffeine".to_owned(),
    )
    .expect("caffeine block");
    b.priority = 2;
    b.dose_mg_min = Some(mg);
    b.dose_mg_max = Some(mg);
    b
}

#[test]
fn rolling_caffeine_exact_24h_boundary_and_zero_duration_markers() {
    let t1 = 1_700_000_000_000;
    let d1 = make_caffeine_marker(t1, 150.0);
    let d2_expired = make_caffeine_marker(t1 + DAY_MS, 150.0);
    let d2_active = make_caffeine_marker(t1 + DAY_MS - 1, 150.0);

    let count_markers = CaffeineCapPolicy {
        fallback_dose_mg: 100.0,
        count_zero_duration_markers: true,
    };
    let ignore_markers = CaffeineCapPolicy {
        fallback_dose_mg: 100.0,
        count_zero_duration_markers: false,
    };

    assert!(!caffeine_rolling_cap_exceeded(
        &[d1.clone(), d2_expired],
        i64::MAX,
        200.0,
        count_markers,
    ));
    assert!(caffeine_rolling_cap_exceeded(
        &[d1.clone(), d2_active.clone()],
        i64::MAX,
        200.0,
        count_markers,
    ));
    assert!(!caffeine_rolling_cap_exceeded(
        &[d1, d2_active],
        i64::MAX,
        200.0,
        ignore_markers,
    ));
}

#[test]
fn fail_closed_nan_inf_and_overflow_guards() {
    assert!(validate_amplitude_floor(f64::NAN, 0.5).is_err());
    assert!(validate_amplitude_floor(f64::INFINITY, 0.0).is_err());
    assert!(validate_amplitude_floor(1e200, 1e200).is_err());
    assert!(validate_amplitude_floor(0.44, 0.0).is_err());
    assert!(validate_amplitude_floor(0.45, 0.0).is_ok());

    let policy = CaffeineCapPolicy {
        fallback_dose_mg: 100.0,
        count_zero_duration_markers: true,
    };
    assert!(caffeine_rolling_cap_exceeded(
        &[],
        i64::MAX,
        f64::NAN,
        policy
    ));
    assert!(caffeine_rolling_cap_exceeded(
        &[],
        i64::MAX,
        f64::INFINITY,
        policy
    ));

    let bad_policy = CaffeineCapPolicy {
        fallback_dose_mg: f64::NAN,
        count_zero_duration_markers: true,
    };
    assert!(caffeine_rolling_cap_exceeded(
        &[],
        i64::MAX,
        400.0,
        bad_policy
    ));
}

#[test]
fn caffeine_dose_within_cap_matches_window() {
    // 100 mg nine hours before a 100 mg dose is 200 mg in the 24 h window.
    assert!(caffeine_dose_within_cap(
        10.0,
        &[(1.0, 100.0)],
        100.0,
        200.0
    ));
    // One milligram under the window total is a cap breach.
    assert!(!caffeine_dose_within_cap(
        10.0,
        &[(1.0, 100.0)],
        100.0,
        199.0
    ));
    // The cap tolerance is `CAFFEINE_CAP_EPSILON_MG` (1e-6).
    assert!(caffeine_dose_within_cap(10.0, &[], 200.0 + 1e-7, 200.0));
    assert!(!caffeine_dose_within_cap(10.0, &[], 200.0 + 1e-5, 200.0));
}

#[test]
fn caffeine_dose_within_cap_accumulates_in_window_priors() {
    // Multiple in-window doses accumulate (pairwise checks alone would pass).
    assert!(!caffeine_dose_within_cap(
        10.0,
        &[(1.0, 100.0), (5.0, 100.0)],
        100.0,
        200.0
    ));
    // A prior dose 25 h older is excluded from the window...
    assert!(caffeine_dose_within_cap(
        30.0,
        &[(5.0, 150.0)],
        100.0,
        200.0
    ));
    // ...and so is one exactly 24 h older (the window is strictly under 24 h).
    assert!(caffeine_dose_within_cap(
        30.0,
        &[(6.0, 150.0)],
        100.0,
        200.0
    ));
}

#[test]
fn caffeine_dose_within_cap_fails_closed() {
    assert!(!caffeine_dose_within_cap(f64::NAN, &[], 100.0, 200.0));
    assert!(!caffeine_dose_within_cap(10.0, &[], -1.0, 200.0));
    assert!(!caffeine_dose_within_cap(10.0, &[], 100.0, f64::INFINITY));
    assert!(!caffeine_dose_within_cap(
        10.0,
        &[(-1.0, 100.0)],
        100.0,
        200.0
    ));
    assert!(!caffeine_dose_within_cap(
        10.0,
        &[(1.0, f64::NAN)],
        100.0,
        200.0
    ));
    assert!(!caffeine_dose_within_cap(
        10.0,
        &[(1.0, 100.0)],
        100.0,
        f64::NAN
    ));
}

#[test]
fn validate_plan_result_accepts_valid_and_rejects_violations() {
    let input = base_input(base_profile());
    let plan = valid_plan(&input);
    let certified = validate_plan_result(plan.clone(), &input, None).expect("valid plan");
    assert_eq!(certified.as_plan().strategy, Strategy::ShiftAdvance);
    let relabeled = certified.relabel_strategy(Strategy::QuickTurnaroundAnchor);
    assert_eq!(
        relabeled.as_plan().strategy,
        Strategy::QuickTurnaroundAnchor
    );

    // Tiling gap
    let mut gap_plan = plan.clone();
    gap_plan.blocks.remove(0);
    assert!(validate_plan_result(gap_plan, &input, None).is_err());

    // Amplitude below 0.45
    let mut low_amp_plan = plan.clone();
    low_amp_plan.checkpoints[0].state.x = 0.2;
    low_amp_plan.checkpoints[0].state.xc = 0.2;
    assert!(validate_plan_result(low_amp_plan, &input, None).is_err());

    // Contraindicated melatonin
    let mut preg_profile = base_profile();
    preg_profile.clinical_screen.pregnant_or_nursing = true;
    let preg_input = base_input(preg_profile);
    let mut mel_plan = valid_plan(&preg_input);
    let start = mel_plan.blocks[0].start_utc_ms;
    let env = mel_plan.blocks[0].context_env;
    let mut mel = ActionBlock::new(
        start,
        start,
        ActionType::Melatonin,
        env,
        "melatonin".to_owned(),
    )
    .expect("mel");
    mel.priority = 2;
    mel.dose_mg_min = Some(3.0);
    mel.dose_mg_max = Some(3.0);
    mel_plan.blocks.push(mel);
    assert!(validate_plan_result(mel_plan, &preg_input, None).is_err());
}

#[test]
fn warning_codes_parity_matches_clinical_gates_and_guard() {
    let mut profile = base_profile();
    profile.use_melatonin = false;
    profile.clinical_screen.melatonin_contraindications = true;
    profile.clinical_screen.bipolar_history = true;
    profile.age_years = 65;

    let gates_codes = current_profile_clinical_warning_codes(&profile, false);
    assert_eq!(
        gates_codes,
        vec!["BIPOLAR_PHASE_ADVANCE_CAUTION", "AGE_60_PLUS_CAUTION"]
    );

    let guard_codes = current_profile_clinical_warning_codes(&profile, true);
    assert_eq!(
        guard_codes,
        vec![
            "BIPOLAR_PHASE_ADVANCE_CAUTION",
            "MELATONIN_CONTRAINDICATED",
            "AGE_60_PLUS_CAUTION",
        ]
    );
}

#[test]
fn validator_rejects_empty_checkpoints_and_non_finite_state() {
    let input = base_input(base_profile());
    let mut empty_cp_plan = valid_plan(&input);
    empty_cp_plan.checkpoints.clear();
    assert!(
        validate_plan_result(empty_cp_plan, &input, None).is_err(),
        "empty checkpoints must be rejected for non-empty horizon"
    );

    let mut nan_n_plan = valid_plan(&input);
    nan_n_plan.checkpoints[0].state.n = f64::NAN;
    assert!(
        validate_plan_result(nan_n_plan, &input, None).is_err(),
        "non-finite checkpoint state.n must be rejected"
    );
}

#[test]
fn validator_rejects_forged_solved_delta_phi_rad() {
    let input = base_input(base_profile());
    let mut forged = valid_plan(&input);
    forged.solved_delta_phi_rad = Some(99.0);
    assert!(
        validate_plan_result(forged, &input, None).is_err(),
        "forged solved_delta_phi_rad must be rejected"
    );
}

#[test]
fn validator_rejects_melatonin_in_forbidden_context() {
    let input = base_input(base_profile());
    let mut plan = valid_plan(&input);
    let transit_block = plan
        .blocks
        .iter()
        .find(|b| {
            b.context_env == ContextEnv::AirportTransit
                || b.context_env == ContextEnv::TakeoffLanding
        })
        .cloned()
        .expect("plan has transit/takeoff-landing slot");
    let mut mel = ActionBlock::new(
        transit_block.start_utc_ms,
        transit_block.start_utc_ms,
        ActionType::Melatonin,
        transit_block.context_env,
        "melatonin".to_owned(),
    )
    .expect("mel block");
    mel.priority = 2;
    mel.dose_mg_min = Some(3.0);
    mel.dose_mg_max = Some(3.0);
    plan.blocks.push(mel);
    assert!(
        validate_plan_result(plan, &input, None).is_err(),
        "melatonin in forbidden context must be rejected"
    );
}

#[test]
fn validator_rejects_unaligned_overlay_end() {
    let input = base_input(base_profile());
    let mut plan = valid_plan(&input);
    let start = plan.blocks[0].start_utc_ms;
    let env = plan.blocks[0].context_env;
    let mut caf = ActionBlock::new(
        start,
        start + 123_456,
        ActionType::CaffeineOk,
        env,
        "caffeine_ok".to_owned(),
    )
    .expect("caf block");
    caf.priority = 2;
    caf.dose_mg_min = Some(50.0);
    caf.dose_mg_max = Some(50.0);
    plan.blocks.push(caf);
    assert!(
        validate_plan_result(plan, &input, None).is_err(),
        "overlay with non-slot-aligned end_utc_ms must be rejected"
    );
}

#[test]
fn validator_rejects_use_caffeine_false_with_caffeine_block() {
    let mut profile = base_profile();
    profile.use_caffeine = false;
    let input = base_input(profile);
    let mut plan = valid_plan(&input);
    let start = plan.blocks[0].start_utc_ms;
    let env = plan.blocks[0].context_env;
    let mut caf = ActionBlock::new(
        start,
        start + SLOT_MS,
        ActionType::CaffeineOk,
        env,
        "caffeine_ok".to_owned(),
    )
    .expect("caf block");
    caf.priority = 2;
    caf.dose_mg_min = Some(50.0);
    caf.dose_mg_max = Some(50.0);
    plan.blocks.push(caf);
    assert!(
        validate_plan_result(plan, &input, None).is_err(),
        "CaffeineOk must be rejected when use_caffeine=false"
    );
}

#[test]
fn validator_rejects_seek_light_exceeding_ocular_lux_cap() {
    let mut profile = base_profile();
    profile.clinical_screen.retinal_disease = true;
    let input = base_input(profile);
    let mut plan = valid_plan(&input);
    plan.blocks[0].action_type = ActionType::SeekLight;
    plan.blocks[0].target_lux_min = Some(100);
    plan.blocks[0].target_lux_max = Some(2500);
    assert!(
        validate_plan_result(plan, &input, None).is_err(),
        "SeekLight > 500 lux must be rejected for retinal disease"
    );
}

/// Builds a `NAP` block of `slots` 15-minute slots anchored at `anchor`'s start.
fn nap_block(anchor: &ActionBlock, tier: NapTier, slots: usize, priority: i32) -> ActionBlock {
    let dur_ms = i64::try_from(slots).expect("slots fit i64") * SLOT_MS;
    let mut block = ActionBlock::new(
        anchor.start_utc_ms,
        anchor.start_utc_ms + dur_ms,
        ActionType::Nap,
        anchor.context_env,
        "nap".to_owned(),
    )
    .expect("nap block");
    block.priority = priority;
    block.nap_tier = Some(tier);
    block
}

#[test]
fn nap_overlay_durations_come_from_nap_tier() {
    let input = base_input(base_profile());
    let plan = valid_plan(&input);
    let anchor = plan
        .blocks
        .iter()
        .find(|b| !ContextMask::sleep_forbidden(b.context_env))
        .cloned()
        .expect("plan has a non-forbidden slot");
    for tier in [NapTier::Power15Min, NapTier::Recovery75Min] {
        let slots = tier.duration_slots();
        let mut ok_plan = plan.clone();
        ok_plan.blocks.push(nap_block(&anchor, tier, slots, 2));
        assert!(
            validate_plan_result(ok_plan, &input, None).is_ok(),
            "{tier:?} at {slots} slots must validate"
        );
        for bad in [slots - 1, slots + 1] {
            let mut bad_plan = plan.clone();
            bad_plan.blocks.push(nap_block(&anchor, tier, bad, 2));
            assert!(
                validate_plan_result(bad_plan, &input, None).is_err(),
                "{tier:?} at {bad} slots must be rejected"
            );
        }
    }
}

#[test]
fn nap_primary_durations_come_from_nap_tier() {
    let input = base_input(base_profile());
    let plan = valid_plan(&input);
    let max_slots = NapTier::Recovery75Min.duration_slots();
    let start = plan
        .blocks
        .windows(max_slots)
        .position(|w| {
            w.iter().all(|b| {
                b.context_env == w[0].context_env
                    && b.action_type == ActionType::Neutral
                    && !ContextMask::sleep_forbidden(b.context_env)
            })
        })
        .expect("plan has six uniform primary slots");
    for (tier, slots, accepted) in [
        (
            NapTier::Power15Min,
            NapTier::Power15Min.duration_slots(),
            true,
        ),
        (
            NapTier::Power15Min,
            NapTier::Power15Min.duration_slots() + 1,
            false,
        ),
        (
            NapTier::Recovery75Min,
            NapTier::Recovery75Min.duration_slots(),
            true,
        ),
    ] {
        let mut plan = plan.clone();
        let merged = nap_block(&plan.blocks[start], tier, slots, 1);
        plan.blocks.splice(start..start + slots, [merged]);
        assert_eq!(
            validate_plan_result(plan, &input, None).is_ok(),
            accepted,
            "primary nap of {slots} slots ({tier:?})"
        );
    }
}
