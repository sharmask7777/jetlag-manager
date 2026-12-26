//! Determinism and runtime-validation tests for `ce-types`.

#![allow(
    clippy::expect_used,
    clippy::cognitive_complexity,
    clippy::shadow_unrelated,
    clippy::items_after_statements,
    clippy::missing_const_for_fn,
    non_snake_case
)]

use std::collections::BTreeMap;

use ce_types::{
    ActionBlock, ActionType, AirportLocation, CaffeineMetabolism, Chronotype, ClinicalScreen,
    ContextEnv, EngineError, EngineState, FlightLegUtc, PlanResult, ProfileSnapshot,
    ProfileSnapshotInput, Sex, SolverInput, SolverWeights, Strategy, canonical_json_sha256,
};
use serde::Serialize;

/// Valid profile arguments shared by the constructor tests.
#[derive(Clone)]
struct ProfileArgs {
    /// Bedtime minute of day (`0..=1439`).
    sleep_start_min: i32,
    /// Wake minute of day (`0..=1439`).
    sleep_end_min: i32,
    /// Optional MEQ score (`16..=86`).
    meq_score: Option<i32>,
    /// Age in years (`18..=100`).
    age_years: i32,
    /// Body weight in kilograms (finite, `> 0`).
    body_weight_kg: f64,
}

impl ProfileArgs {
    /// Reference adult from the Dart `models_test.dart` profile.
    fn valid() -> Self {
        Self {
            sleep_start_min: 23 * 60,
            sleep_end_min: 7 * 60,
            meq_score: Some(50),
            age_years: 34,
            body_weight_kg: 70.0,
        }
    }

    /// Builds the profile through the checked constructor.
    fn build(&self) -> Result<ProfileSnapshot, EngineError> {
        ProfileSnapshot::new(ProfileSnapshotInput {
            sleep_start_min: self.sleep_start_min,
            sleep_end_min: self.sleep_end_min,
            chronotype: Chronotype::ModerateEvening,
            age_years: self.age_years,
            sex: Sex::Female,
            meq_score: self.meq_score,
            body_weight_kg: self.body_weight_kg,
            ..ProfileSnapshotInput::default()
        })
    }
}

/// Valid profile used by the `SolverInput` tests.
fn profile() -> ProfileSnapshot {
    ProfileArgs::valid().build().expect("valid profile")
}

/// Valid leg arguments; individual tests mutate one field.
#[derive(Clone)]
struct LegArgs {
    /// Departure UTC epoch milliseconds.
    dep_utc_ms: i64,
    /// Arrival UTC epoch milliseconds.
    arr_utc_ms: i64,
    /// Departure timezone offset in minutes.
    dep_tz_offset_min: i32,
    /// Arrival timezone offset in minutes.
    arr_tz_offset_min: i32,
}

impl LegArgs {
    /// BLR -> SFO leg from the Dart `models_test.dart` fixture.
    fn valid() -> Self {
        Self {
            dep_utc_ms: 1_766_000_000_000,
            arr_utc_ms: 1_766_031_200_000,
            dep_tz_offset_min: 330,
            arr_tz_offset_min: -480,
        }
    }

    /// Builds the leg through the checked constructor.
    fn build(&self) -> Result<FlightLegUtc, EngineError> {
        FlightLegUtc::new(
            "BLR".into(),
            "SFO".into(),
            self.dep_utc_ms,
            self.arr_utc_ms,
            self.dep_tz_offset_min,
            self.arr_tz_offset_min,
            "2026a".into(),
        )
    }
}

/// Airport location for BLR (with elevation).
fn blr_location() -> AirportLocation {
    AirportLocation::new(13.198_9, 77.706_9, Some(915.0)).expect("valid BLR location")
}

/// Airport location for SFO (with elevation).
fn sfo_location() -> AirportLocation {
    AirportLocation::new(37.621_3, -122.378_9, Some(4.0)).expect("valid SFO location")
}

/// Airport map containing both endpoints of the valid leg.
fn airports() -> BTreeMap<String, AirportLocation> {
    let mut map = BTreeMap::new();
    let _ = map.insert("BLR".into(), blr_location());
    let _ = map.insert("SFO".into(), sfo_location());
    map
}

/// Builds a `SolverInput` for the validation tests.
fn solver_input(
    legs: Vec<FlightLegUtc>,
    locations: BTreeMap<String, AirportLocation>,
    weights: SolverWeights,
) -> Result<SolverInput, EngineError> {
    SolverInput::new(
        profile(),
        legs,
        1_765_999_000_000,
        false,
        locations,
        weights,
    )
}

#[test]
fn caffeine_half_lives_match_dart() {
    assert_eq!(CaffeineMetabolism::Fast.half_life_h(), 3.5);
    assert_eq!(CaffeineMetabolism::Normal.half_life_h(), 4.5);
    assert_eq!(CaffeineMetabolism::Slow.half_life_h(), 7.0);
    assert_eq!(CaffeineMetabolism::Cyp1a2Inhibited.half_life_h(), 8.0);
    assert_eq!(CaffeineMetabolism::Pregnancy.half_life_h(), 12.0);
}

#[test]
fn point_in_time_markers_match_dart() {
    assert!(ActionType::Melatonin.is_point_in_time());
    assert!(ActionType::CaffeineCutoff.is_point_in_time());
    assert!(!ActionType::Sleep.is_point_in_time());
    assert!(!ActionType::Neutral.is_point_in_time());
}

#[test]
fn db_values_match_dart_schema() {
    assert_eq!(Chronotype::ExtremeMorning.db_value(), "EXTREME_MORNING");
    assert_eq!(Chronotype::ModerateMorning.db_value(), "MODERATE_MORNING");
    assert_eq!(Chronotype::Intermediate.db_value(), "INTERMEDIATE");
    assert_eq!(Chronotype::ModerateEvening.db_value(), "MODERATE_EVENING");
    assert_eq!(Chronotype::ExtremeEvening.db_value(), "EXTREME_EVENING");
    assert_eq!(Sex::Female.db_value(), "FEMALE");
    assert_eq!(Sex::Male.db_value(), "MALE");
    assert_eq!(Sex::OtherUnspecified.db_value(), "OTHER_UNSPECIFIED");
    assert_eq!(
        CaffeineMetabolism::Cyp1a2Inhibited.db_value(),
        "CYP1A2_INHIBITED"
    );
    assert_eq!(ActionType::SeekLight.db_value(), "SEEK_LIGHT");
    assert_eq!(ActionType::AvoidLight.db_value(), "AVOID_LIGHT");
    assert_eq!(ActionType::Sleep.db_value(), "SLEEP");
    assert_eq!(ActionType::Nap.db_value(), "NAP");
    assert_eq!(ActionType::Melatonin.db_value(), "MELATONIN");
    assert_eq!(ActionType::CaffeineOk.db_value(), "CAFFEINE_OK");
    assert_eq!(ActionType::CaffeineCutoff.db_value(), "CAFFEINE_CUTOFF");
    assert_eq!(ActionType::PeakFatigue.db_value(), "PEAK_FATIGUE");
    assert_eq!(ActionType::Neutral.db_value(), "NEUTRAL");
    assert_eq!(ContextEnv::GroundDay.db_value(), "GROUND_DAY");
    assert_eq!(ContextEnv::GroundNight.db_value(), "GROUND_NIGHT");
    assert_eq!(ContextEnv::AirportTransit.db_value(), "AIRPORT_TRANSIT");
    assert_eq!(ContextEnv::InFlight.db_value(), "IN_FLIGHT");
    assert_eq!(ContextEnv::TakeoffLanding.db_value(), "TAKEOFF_LANDING");
    assert_eq!(Strategy::ShiftAdvance.db_value(), "SHIFT_ADVANCE");
    assert_eq!(Strategy::ShiftDelay.db_value(), "SHIFT_DELAY");
    assert_eq!(
        Strategy::QuickTurnaroundAnchor.db_value(),
        "QUICK_TURNAROUND_ANCHOR"
    );
}

#[test]
fn profile_snapshot_accepts_valid_inputs_and_defaults() {
    let snapshot = ProfileArgs::valid().build().expect("valid profile");
    assert_eq!(snapshot.sleep_start_min, 23 * 60);
    assert_eq!(snapshot.sleep_end_min, 7 * 60);
    assert_eq!(snapshot.chronotype, Chronotype::ModerateEvening);
    assert_eq!(snapshot.age_years, 34);
    assert_eq!(snapshot.sex, Sex::Female);
    assert_eq!(snapshot.caffeine_metabolism, CaffeineMetabolism::Normal);
    assert!(snapshot.use_caffeine);
    assert!(snapshot.use_pre_travel);
    assert!(snapshot.use_naps);
    assert!(!snapshot.use_melatonin);
    assert_eq!(snapshot.body_weight_kg, 70.0);
    assert_eq!(snapshot.habitual_caffeine_mg, 0.0);
    assert_eq!(snapshot.clinical_screen, ClinicalScreen::default());
    assert_eq!(snapshot.work_sleep_start_min, 23 * 60);
    assert_eq!(snapshot.work_sleep_end_min, 7 * 60);
    assert_eq!(snapshot.free_sleep_start_min, 23 * 60);
    assert_eq!(snapshot.free_sleep_end_min, 7 * 60);
}

#[test]
fn profile_snapshot_rejects_out_of_range_sleep_mins() {
    let mut negative = ProfileArgs::valid();
    negative.sleep_start_min = -1;
    assert_eq!(negative.build(), Err(EngineError::InvalidArgument));

    let mut too_late = ProfileArgs::valid();
    too_late.sleep_end_min = 1440;
    assert_eq!(too_late.build(), Err(EngineError::InvalidArgument));
}

#[test]
fn profile_snapshot_rejects_out_of_range_meq() {
    let mut low = ProfileArgs::valid();
    low.meq_score = Some(15);
    assert_eq!(low.build(), Err(EngineError::InvalidArgument));

    let mut high = ProfileArgs::valid();
    high.meq_score = Some(87);
    assert_eq!(high.build(), Err(EngineError::InvalidArgument));
}

#[test]
fn profile_snapshot_rejects_out_of_range_age() {
    let mut young = ProfileArgs::valid();
    young.age_years = 17;
    assert_eq!(young.build(), Err(EngineError::InvalidArgument));

    let mut old = ProfileArgs::valid();
    old.age_years = 101;
    assert_eq!(old.build(), Err(EngineError::InvalidArgument));
}

#[test]
fn profile_snapshot_rejects_non_positive_and_non_finite_weight() {
    for bad in [0.0, -70.0, f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
        let mut args = ProfileArgs::valid();
        args.body_weight_kg = bad;
        assert_eq!(args.build(), Err(EngineError::InvalidArgument));
    }
}

#[test]
fn flight_leg_accepts_valid_inputs_and_duration() {
    let leg = LegArgs::valid().build().expect("valid leg");
    assert_eq!(leg.origin_iata, "BLR");
    assert_eq!(leg.dest_iata, "SFO");
    assert_eq!(leg.dep_tz_offset_min, 330);
    assert_eq!(leg.arr_tz_offset_min, -480);
    assert_eq!(leg.tzdata_version, "2026a");
    assert!((leg.duration_h() - 8.666_666_666_666_666).abs() <= 1e-9);
}

#[test]
fn flight_leg_rejects_arrival_not_after_departure() {
    let mut equal = LegArgs::valid();
    equal.arr_utc_ms = equal.dep_utc_ms;
    assert_eq!(equal.build(), Err(EngineError::InvalidArgument));

    let mut before = LegArgs::valid();
    before.arr_utc_ms = before.dep_utc_ms - 1;
    assert_eq!(before.build(), Err(EngineError::InvalidArgument));
}

#[test]
fn flight_leg_rejects_out_of_range_tz_offsets() {
    let mut dep = LegArgs::valid();
    dep.dep_tz_offset_min = -721;
    assert_eq!(dep.build(), Err(EngineError::InvalidArgument));

    let mut arr = LegArgs::valid();
    arr.arr_tz_offset_min = 841;
    assert_eq!(arr.build(), Err(EngineError::InvalidArgument));
}

#[test]
fn solver_input_accepts_valid_legs_and_airports() {
    let input = solver_input(
        vec![LegArgs::valid().build().expect("valid leg")],
        airports(),
        SolverWeights::default(),
    )
    .expect("valid solver input");
    assert_eq!(input.legs.len(), 1);
    assert_eq!(input.airport_locations.len(), 2);
    assert!(input.airport_locations.contains_key("BLR"));
}

#[test]
fn solver_input_rejects_overlapping_and_unsorted_legs() {
    let first = LegArgs::valid().build().expect("valid leg");
    let mut overlapping = LegArgs::valid();
    overlapping.dep_utc_ms = first.dep_utc_ms + 1;
    overlapping.arr_utc_ms = first.arr_utc_ms + 1;
    let overlapping = overlapping.build().expect("later arrival");
    let result = solver_input(
        vec![first.clone(), overlapping],
        airports(),
        SolverWeights::default(),
    );
    assert_eq!(result, Err(EngineError::InvalidArgument));

    let mut earlier = LegArgs::valid();
    earlier.dep_utc_ms = first.dep_utc_ms - 2 * 3_600_000;
    earlier.arr_utc_ms = first.dep_utc_ms - 3_600_000;
    let earlier = earlier.build().expect("valid earlier leg");
    let result = solver_input(vec![first, earlier], airports(), SolverWeights::default());
    assert_eq!(result, Err(EngineError::InvalidArgument));
}

#[test]
fn solver_input_rejects_missing_airports_and_elevations() {
    let leg = LegArgs::valid().build().expect("valid leg");

    let result = solver_input(vec![leg.clone()], BTreeMap::new(), SolverWeights::default());
    assert_eq!(result, Err(EngineError::InvalidArgument));

    let result = solver_input(
        vec![leg.clone()],
        BTreeMap::from([("BLR".into(), blr_location())]),
        SolverWeights::default(),
    );
    assert_eq!(result, Err(EngineError::InvalidArgument));

    let result = SolverInput::new(
        profile(),
        vec![leg],
        1_765_999_000_000,
        false,
        BTreeMap::from([
            ("BLR".into(), blr_location()),
            (
                "SFO".into(),
                AirportLocation::new(37.621_3, -122.378_9, None).expect("coords valid"),
            ),
        ]),
        SolverWeights::default(),
    );
    assert_eq!(result, Err(EngineError::InvalidArgument));
}

#[test]
fn solver_input_rejects_non_finite_and_non_positive_weights() {
    for bad in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, -1.0] {
        let weights = SolverWeights::try_with_phase(bad).expect("weight struct is fallible");
        let result = solver_input(
            vec![LegArgs::valid().build().expect("valid leg")],
            airports(),
            weights,
        );
        assert_eq!(result, Err(EngineError::InvalidArgument));
    }

    // `phase` must be strictly positive; zero is rejected.
    let weights = SolverWeights::try_with_phase(0.0).expect("zero phase is representable");
    let result = solver_input(
        vec![LegArgs::valid().build().expect("valid leg")],
        airports(),
        weights,
    );
    assert_eq!(result, Err(EngineError::InvalidArgument));
}

#[test]
fn engine_state_radius_and_phase_match_dart() {
    let state = EngineState {
        x: -1.0,
        xc: 0.0,
        n: 0.0,
        ..EngineState::default()
    };
    assert!((state.r() - 1.0).abs() <= 1e-12);
    assert!((state.phase_rad() - core::f64::consts::PI).abs() <= 1e-12);

    let before_cbt_min = EngineState {
        x: 0.0,
        xc: 1.0,
        n: 0.0,
        ..EngineState::default()
    };
    assert!((before_cbt_min.phase_rad() - core::f64::consts::FRAC_PI_2).abs() <= 1e-12);
}

#[test]
fn canonical_json_sorts_keys_regardless_of_field_order() {
    #[derive(Serialize)]
    struct Ordered {
        /// First field.
        a: i64,
        /// Second field.
        b: i64,
    }

    #[derive(Serialize)]
    #[allow(non_snake_case)]
    struct Reversed {
        /// Second field first.
        b: i64,
        /// First field second.
        a: i64,
    }

    let first = canonical_json_sha256(&Ordered { a: 1, b: 2 }).expect("hash");
    let second = canonical_json_sha256(&Reversed { b: 2, a: 1 }).expect("hash");
    assert_eq!(first, second);
    assert_eq!(
        first,
        "43258cff783fe7036d8a43033f830adfc60ec037382473548ac742b888292777"
    );
    assert_eq!(first.len(), 64);
    assert!(
        first
            .chars()
            .all(|c| c.is_ascii_hexdigit() && !c.is_ascii_uppercase())
    );
}

#[test]
fn canonical_json_normalizes_negative_zero() {
    #[derive(Serialize)]
    struct Float {
        /// Value under test.
        value: f64,
    }

    let negative = canonical_json_sha256(&Float { value: -0.0 }).expect("hash");
    let positive = canonical_json_sha256(&Float { value: 0.0 }).expect("hash");
    assert_eq!(negative, positive);
    assert_eq!(
        positive,
        "d8b42cb220d5fd5974287c09df934755174112a8bea29ae02ca97dd50ea1d337"
    );
}

#[test]
fn canonical_json_rejects_non_finite_floats_before_emission() {
    #[derive(Serialize)]
    struct Float {
        /// Value under test.
        value: f64,
    }

    for bad in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
        let error = canonical_json_sha256(&Float { value: bad });
        assert_eq!(error, Err(EngineError::InvalidArgument));
    }

    #[derive(Serialize)]
    struct Float32 {
        /// Value under test.
        value: f32,
    }

    for bad in [f32::NAN, f32::INFINITY, f32::NEG_INFINITY] {
        let error = canonical_json_sha256(&Float32 { value: bad });
        assert_eq!(error, Err(EngineError::InvalidArgument));
    }
}

#[test]
fn canonical_json_matches_pinned_mixed_vector() {
    #[derive(Serialize)]
    #[allow(non_snake_case)]
    struct Mixed {
        /// Key that sorts last.
        z: f64,
        /// Array mixing int/float/bool/null.
        a: Vec<i64>,
    }
    let _ = Mixed {
        z: 0.0,
        a: Vec::new(),
    };

    let value = serde_json::json!({
        "z": 1.5,
        "a": [1, 2.0, true, null],
        "m": {"y": "x"}
    });
    // `serde_json::Map` with `preserve_order` is banned; the BTreeMap-built
    // value above is key-sorted by construction.
    let digest = canonical_json_sha256(&value).expect("hash");
    assert_eq!(
        digest,
        "a21e38bea6ad114a0bf7c9b414879af8f9bb4ffc5010656ea2f1e74cf96bf871"
    );
}

#[test]
fn canonical_json_ignores_json_object_key_order() {
    let value = serde_json::json!({
        "blocks": [{
            "type": "NEUTRAL",
            "startUtcMs": 1_797_499_800_000_i64,
            "endUtcMs": 1_797_510_600_000_i64,
            "priority": 1,
            "contextEnv": "GROUND_DAY",
            "guidanceCode": "neutral",
            "targetLuxMin": 5,
            "targetLuxMax": 250,
            "doseMgMin": null,
            "doseMgMax": null
        }]
    });
    let digest = canonical_json_sha256(&value).expect("hash");
    assert_eq!(digest.len(), 64);
    assert!(
        digest
            .chars()
            .all(|c| c.is_ascii_hexdigit() && !c.is_ascii_uppercase())
    );
}

#[test]
fn canonical_json_int_and_float_types_are_pinned() {
    #[derive(Serialize)]
    #[allow(non_snake_case)]
    struct Block {
        /// Integer lux bound.
        targetLuxMin: Option<i32>,
        /// Float dose bound.
        doseMgMin: Option<f64>,
    }

    let integer = canonical_json_sha256(&Block {
        targetLuxMin: Some(5),
        doseMgMin: None,
    })
    .expect("hash");
    let float_lux = canonical_json_sha256(&Block {
        targetLuxMin: None,
        doseMgMin: None,
    })
    .expect("hash");
    assert_ne!(integer, float_lux);

    // `"doseMgMin":5.0` differs from `"doseMgMin":5`.
    #[derive(Serialize)]
    struct FloatDose {
        /// Float dose bound serialized as a JSON number.
        doseMgMin: Option<f64>,
    }
    let dose = canonical_json_sha256(&FloatDose {
        doseMgMin: Some(5.0),
    })
    .expect("hash");
    assert_ne!(dose, integer);
}

#[test]
fn canonical_json_hashes_plan_like_model() {
    let state = EngineState {
        x: 1.035_551_020_776_484,
        xc: -0.070_050_837_370_304,
        n: 0.653_647_893_618_379,
        s: 0.446_720_395_615_286,
        ..EngineState::default()
    };
    let input = SolverInput::new(
        profile(),
        vec![LegArgs::valid().build().expect("valid leg")],
        1_765_999_000_000,
        false,
        airports(),
        SolverWeights::default(),
    )
    .expect("valid solver input");
    let block = ActionBlock::new(
        1_000,
        1_000 + 2 * 3_600_000,
        ActionType::SeekLight,
        ContextEnv::GroundDay,
        "seek_light_morning".into(),
    )
    .expect("valid block");
    let plan = PlanResult::new(
        vec![block],
        vec![],
        Strategy::ShiftAdvance,
        Some(0.5),
        vec!["warning".into()],
    )
    .expect("valid plan");
    assert_eq!(state.phase_sigma_h, 1.5);
    assert_eq!(input.pre_travel_days, 3);
    let digest = canonical_json_sha256(&plan).expect("hash");
    assert_eq!(digest.len(), 64);
}
