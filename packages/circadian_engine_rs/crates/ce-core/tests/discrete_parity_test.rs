//! Layer 1 differential parity tests against Dart reference vectors.
#![allow(
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::indexing_slicing,
    clippy::float_cmp,
    clippy::cast_precision_loss,
    clippy::too_many_lines,
    clippy::struct_excessive_bools,
    clippy::struct_field_names,
    clippy::cognitive_complexity,
    missing_docs,
    clippy::missing_docs_in_private_items
)]

use ce_core::{
    clinical_gates::evaluate_clinical_gates,
    context_mask::{ContextMask, classify_flight_context},
    phase_estimator::{compute_mctq, estimate_baseline_phase, estimate_eta_age, estimate_tau_c},
    sleep_policy::{
        habitual_sleep_duration_min, is_in_sleep_opportunity, is_valid_sleep_window,
        sleep_budget_for_window,
    },
    solar_ephemeris::solar_elevation_deg,
    trip_segments::{
        cumulative_allowed_shift_h, describe_turnaround, is_quick_turnaround_candidate,
        shift_strategy_for_delta_phi, shortest_shift_delta_phi, split_trip_segments,
    },
};
use ce_types::{
    CaffeineMetabolism, Chronotype, ClinicalScreen, ContextEnv, FlightLegUtc, ProfileSnapshot, Sex,
    Strategy,
};
use serde::Deserialize;

const VECTORS_JSON: &str = include_str!("../../../../../tools/diff_harness/vectors/discrete.json");
const TOL: f64 = 1e-12;

fn assert_close(actual: f64, expected: f64, ctx: &str) {
    let diff = (actual - expected).abs();
    assert!(
        diff <= TOL,
        "{ctx}: expected {expected}, got {actual} (diff {diff} > {TOL})"
    );
}

#[derive(Deserialize)]
struct DiscreteVectors {
    clinical_gates: Vec<ClinicalGateCase>,
    sleep_policy: SleepPolicyVectors,
    trip_segments: TripSegmentVectors,
    solar_ephemeris: Vec<SolarCase>,
    context_mask: Vec<ContextMaskCase>,
    phase_estimator: Vec<PhaseEstimatorCase>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ClinicalGateCase {
    mask: u32,
    age_years: i32,
    use_melatonin: bool,
    photic_entrainment_enabled: bool,
    allow_phase_advance_light: bool,
    effective_use_melatonin: bool,
    max_prescribed_lux: f64,
    daily_caffeine_cap_mg: f64,
    photic_duration_multiplier: f64,
    warnings: Vec<String>,
}

#[derive(Deserialize)]
struct SleepPolicyVectors {
    windows: Vec<SleepWindowCase>,
    opportunities: Vec<SleepOppCase>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct SleepWindowCase {
    sleep_start_min: i32,
    sleep_end_min: i32,
    is_valid: bool,
    duration_min: Option<i32>,
    budget: Option<SleepBudgetJson>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct SleepBudgetJson {
    target_sleep_min: i32,
    max_continuous_sleep_slots: i32,
    max_rolling24h_sleep_slots: i32,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct SleepOppCase {
    slot_mid_ms: i64,
    home_offset_min: i32,
    sleep_start_min: i32,
    target_sleep_min: i32,
    target_delta_h: f64,
    in_opportunity: bool,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct TripSegmentVectors {
    trips: Vec<TripCase>,
    delta_phi: Vec<DeltaPhiCase>,
    #[serde(rename = "cumulativeAllowedShiftH")]
    cumulative_allowed_shift_h: Vec<ShiftCase>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct TripCase {
    name: String,
    legs: Vec<LegJson>,
    segments: Vec<SegmentJson>,
    turnaround: Option<TurnaroundJson>,
    is_quick_turnaround_candidate: bool,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct LegJson {
    dep_utc_ms: i64,
    arr_utc_ms: i64,
    dep_tz_offset_min: i32,
    arr_tz_offset_min: i32,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct SegmentJson {
    index: usize,
    #[serde(rename = "type")]
    seg_type: String,
    leg_count: usize,
    first_departure_ms: i64,
    last_arrival_ms: i64,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct TurnaroundJson {
    home_offset_min: i32,
    destination_offset_min: i32,
    destination_delta_phi: f64,
    outbound_arrival_ms: i64,
    return_departure_ms: i64,
    final_arrival_ms: i64,
    stay_ms: i64,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct DeltaPhiCase {
    home_offset_min: i32,
    dest_offset_min: i32,
    delta_phi: f64,
    strategy: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ShiftCase {
    t_ms: i64,
    start_ms: i64,
    departure_ms: i64,
    allowed_shift_h: f64,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct SolarCase {
    lat_deg: f64,
    lon_deg: f64,
    utc_ms: i64,
    elevation_deg: f64,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ContextMaskCase {
    slot_ms: i64,
    lat: f64,
    lon: f64,
    elevation_deg: f64,
    env: String,
    lux_min: f64,
    lux_max: f64,
    sleep_forbidden: bool,
    melatonin_forbidden: bool,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct PhaseEstimatorCase {
    age_years: i32,
    chronotype: String,
    sex: String,
    sleep_start_min: i32,
    sleep_end_min: i32,
    mctq: MctqJson,
    tau_c: f64,
    eta_age: f64,
    baseline: BaselineJson,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct MctqJson {
    msf_h: f64,
    msw_h: f64,
    sd_work_h: f64,
    sd_free_h: f64,
    sd_week_h: f64,
    msf_sc_h: f64,
    social_jetlag_h: f64,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct BaselineJson {
    dlmo0_h: f64,
    cbt_min0_h: f64,
    sigma_phi0_h: f64,
    #[serde(rename = "tauCH")]
    tau_c_h: f64,
    eta_age: f64,
}

fn default_profile(age_years: i32, chronotype: Chronotype, sex: Sex) -> ProfileSnapshot {
    ProfileSnapshot {
        sleep_start_min: 23 * 60,
        sleep_end_min: 7 * 60,
        chronotype,
        age_years,
        sex,
        work_sleep_start_min: 23 * 60,
        work_sleep_end_min: 7 * 60,
        free_sleep_start_min: 23 * 60,
        free_sleep_end_min: 7 * 60,
        meq_score: None,
        caffeine_metabolism: CaffeineMetabolism::Normal,
        use_melatonin: false,
        use_caffeine: true,
        use_pre_travel: true,
        use_naps: true,
        body_weight_kg: 70.0,
        habitual_caffeine_mg: 0.0,
        clinical_screen: ClinicalScreen::default(),
    }
}

#[test]
fn parity_clinical_gates() {
    let v: DiscreteVectors = serde_json::from_str(VECTORS_JSON).unwrap();
    for c in &v.clinical_gates {
        let mut p = default_profile(c.age_years, Chronotype::Intermediate, Sex::Male);
        p.use_melatonin = c.use_melatonin;
        p.clinical_screen = ClinicalScreen {
            light_perception: (c.mask & 1) != 0,
            bipolar_history: (c.mask & 2) != 0,
            retinal_disease: (c.mask & 4) != 0,
            photosensitizing_meds: (c.mask & 8) != 0,
            melatonin_contraindications: (c.mask & 16) != 0,
            pregnant_or_nursing: (c.mask & 32) != 0,
            caffeine_sensitive: (c.mask & 64) != 0,
        };
        let res = evaluate_clinical_gates(&p);
        assert_eq!(res.photic_entrainment_enabled, c.photic_entrainment_enabled);
        assert_eq!(res.allow_phase_advance_light, c.allow_phase_advance_light);
        assert_eq!(res.effective_use_melatonin, c.effective_use_melatonin);
        assert_close(
            res.max_prescribed_lux,
            c.max_prescribed_lux,
            "max_prescribed_lux",
        );
        assert_close(
            res.daily_caffeine_cap_mg,
            c.daily_caffeine_cap_mg,
            "daily_caffeine_cap_mg",
        );
        assert_close(
            res.photic_duration_multiplier,
            c.photic_duration_multiplier,
            "photic_duration_multiplier",
        );
        assert_eq!(res.warnings, c.warnings);
    }
}

#[test]
fn parity_sleep_policy() {
    let v: DiscreteVectors = serde_json::from_str(VECTORS_JSON).unwrap();
    for w in &v.sleep_policy.windows {
        let valid = is_valid_sleep_window(w.sleep_start_min, w.sleep_end_min);
        assert_eq!(valid, w.is_valid);
        if let Some(expected_dur) = w.duration_min {
            assert_eq!(
                habitual_sleep_duration_min(w.sleep_start_min, w.sleep_end_min),
                expected_dur
            );
        }
        if let Some(ref b) = w.budget {
            let actual = sleep_budget_for_window(w.sleep_start_min, w.sleep_end_min).unwrap();
            assert_eq!(actual.target_sleep_min, b.target_sleep_min);
            assert_eq!(
                actual.max_continuous_sleep_slots,
                b.max_continuous_sleep_slots
            );
            assert_eq!(
                actual.max_rolling_24h_sleep_slots,
                b.max_rolling24h_sleep_slots
            );
        }
    }
    for o in &v.sleep_policy.opportunities {
        let actual = is_in_sleep_opportunity(
            o.slot_mid_ms,
            o.home_offset_min,
            o.sleep_start_min,
            o.target_sleep_min,
            o.target_delta_h,
        );
        assert_eq!(actual, o.in_opportunity);
    }
}

#[test]
fn parity_trip_segments() {
    let v: DiscreteVectors = serde_json::from_str(VECTORS_JSON).unwrap();
    for t in &v.trip_segments.trips {
        let legs: Vec<FlightLegUtc> = t
            .legs
            .iter()
            .map(|l| FlightLegUtc {
                origin_iata: "AAA".to_owned(),
                dest_iata: "BBB".to_owned(),
                dep_utc_ms: l.dep_utc_ms,
                arr_utc_ms: l.arr_utc_ms,
                dep_tz_offset_min: l.dep_tz_offset_min,
                arr_tz_offset_min: l.arr_tz_offset_min,
                tzdata_version: "2026a".to_owned(),
            })
            .collect();
        let segs = split_trip_segments(&legs).unwrap();
        assert_eq!(segs.len(), t.segments.len(), "trip {}", t.name);
        for (actual, exp) in segs.iter().zip(&t.segments) {
            assert_eq!(actual.index, exp.index);
            assert_eq!(
                actual.segment_type.db_value().to_ascii_lowercase(),
                exp.seg_type
            );
            assert_eq!(actual.legs.len(), exp.leg_count);
            assert_eq!(actual.first_departure_ms(), exp.first_departure_ms);
            assert_eq!(actual.last_arrival_ms(), exp.last_arrival_ms);
        }
        let ta = describe_turnaround(&legs);
        match (ta, &t.turnaround) {
            (None, None) => {}
            (Some(a), Some(e)) => {
                assert_eq!(a.home_offset_min, e.home_offset_min);
                assert_eq!(a.destination_offset_min, e.destination_offset_min);
                assert_close(
                    a.destination_delta_phi,
                    e.destination_delta_phi,
                    "dest_delta_phi",
                );
                assert_eq!(a.outbound_arrival_ms, e.outbound_arrival_ms);
                assert_eq!(a.return_departure_ms, e.return_departure_ms);
                assert_eq!(a.final_arrival_ms, e.final_arrival_ms);
                assert_eq!(a.stay_ms, e.stay_ms);
            }
            _ => panic!("turnaround mismatch for {}", t.name),
        }
        assert_eq!(
            is_quick_turnaround_candidate(&legs),
            t.is_quick_turnaround_candidate
        );
    }
    for d in &v.trip_segments.delta_phi {
        let actual_d = shortest_shift_delta_phi(d.home_offset_min, d.dest_offset_min);
        assert_close(actual_d, d.delta_phi, "shortest_shift_delta_phi");
        let actual_s = shift_strategy_for_delta_phi(actual_d);
        let exp_s = match d.strategy.as_str() {
            "shiftAdvance" => Strategy::ShiftAdvance,
            "shiftDelay" => Strategy::ShiftDelay,
            _ => panic!("unknown strategy {}", d.strategy),
        };
        assert_eq!(actual_s, exp_s);
    }
    for s in &v.trip_segments.cumulative_allowed_shift_h {
        let actual = cumulative_allowed_shift_h(s.t_ms, s.start_ms, s.departure_ms);
        assert_close(actual, s.allowed_shift_h, "cumulative_allowed_shift_h");
    }
}

#[test]
fn parity_solar_ephemeris() {
    let v: DiscreteVectors = serde_json::from_str(VECTORS_JSON).unwrap();
    for s in &v.solar_ephemeris {
        let actual = solar_elevation_deg(s.lat_deg, s.lon_deg, s.utc_ms).unwrap();
        assert_close(actual, s.elevation_deg, "solar_elevation_deg");
    }
}

#[test]
fn parity_context_mask() {
    let v: DiscreteVectors = serde_json::from_str(VECTORS_JSON).unwrap();
    let t0 = v.context_mask[0].slot_ms + 120 * 60000;
    let h = 3_600_000;
    let legs = vec![
        FlightLegUtc {
            origin_iata: "JFK".to_owned(),
            dest_iata: "LHR".to_owned(),
            dep_utc_ms: t0,
            arr_utc_ms: t0 + 8 * h,
            dep_tz_offset_min: -300,
            arr_tz_offset_min: 60,
            tzdata_version: "2026a".to_owned(),
        },
        FlightLegUtc {
            origin_iata: "LHR".to_owned(),
            dest_iata: "CDG".to_owned(),
            dep_utc_ms: t0 + 12 * h,
            arr_utc_ms: t0 + 16 * h,
            dep_tz_offset_min: 60,
            arr_tz_offset_min: 120,
            tzdata_version: "2026a".to_owned(),
        },
    ];
    for c in &v.context_mask {
        let env = ContextMask::for_slot(c.slot_ms, &legs, c.lat, c.lon).unwrap();
        let exp_env = match c.env.as_str() {
            "groundDay" => ContextEnv::GroundDay,
            "groundNight" => ContextEnv::GroundNight,
            "inFlight" => ContextEnv::InFlight,
            "airportTransit" => ContextEnv::AirportTransit,
            "takeoffLanding" => ContextEnv::TakeoffLanding,
            _ => panic!("unknown env {}", c.env),
        };
        assert_eq!(env, exp_env);
        if matches!(
            env,
            ContextEnv::TakeoffLanding | ContextEnv::InFlight | ContextEnv::AirportTransit
        ) {
            assert_eq!(classify_flight_context(c.slot_ms, &legs), Some(env));
        } else {
            assert_eq!(classify_flight_context(c.slot_ms, &legs), None);
        }
        let bounds = ContextMask::lux_bounds(env, c.elevation_deg).unwrap();
        assert_close(bounds.min_lux, c.lux_min, "lux_min");
        assert_close(bounds.max_lux, c.lux_max, "lux_max");
        assert_eq!(ContextMask::sleep_forbidden(env), c.sleep_forbidden);
        assert_eq!(ContextMask::melatonin_forbidden(env), c.melatonin_forbidden);
    }
}

#[test]
fn parity_phase_estimator() {
    let v: DiscreteVectors = serde_json::from_str(VECTORS_JSON).unwrap();
    for c in &v.phase_estimator {
        let chrono = match c.chronotype.as_str() {
            "extremeMorning" => Chronotype::ExtremeMorning,
            "moderateMorning" => Chronotype::ModerateMorning,
            "intermediate" => Chronotype::Intermediate,
            "moderateEvening" => Chronotype::ModerateEvening,
            "extremeEvening" => Chronotype::ExtremeEvening,
            _ => panic!("unknown chronotype {}", c.chronotype),
        };
        let sex = match c.sex.as_str() {
            "male" => Sex::Male,
            "female" => Sex::Female,
            "otherUnspecified" => Sex::OtherUnspecified,
            _ => panic!("unknown sex {}", c.sex),
        };
        let mut p = default_profile(c.age_years, chrono, sex);
        p.sleep_start_min = c.sleep_start_min;
        p.sleep_end_min = c.sleep_end_min;
        p.work_sleep_start_min = c.sleep_start_min;
        p.work_sleep_end_min = c.sleep_end_min;
        p.free_sleep_start_min = c.sleep_start_min;
        p.free_sleep_end_min = c.sleep_end_min;

        let mctq = compute_mctq(&p);
        assert_close(mctq.msf_h, c.mctq.msf_h, "msf_h");
        assert_close(mctq.msw_h, c.mctq.msw_h, "msw_h");
        assert_close(mctq.sd_work_h, c.mctq.sd_work_h, "sd_work_h");
        assert_close(mctq.sd_free_h, c.mctq.sd_free_h, "sd_free_h");
        assert_close(mctq.sd_week_h, c.mctq.sd_week_h, "sd_week_h");
        assert_close(mctq.msf_sc_h, c.mctq.msf_sc_h, "msf_sc_h");
        assert_close(
            mctq.social_jetlag_h,
            c.mctq.social_jetlag_h,
            "social_jetlag_h",
        );

        assert_close(estimate_tau_c(&p), c.tau_c, "tau_c");
        assert_close(estimate_eta_age(c.age_years), c.eta_age, "eta_age");

        let base = estimate_baseline_phase(&p);
        assert_close(base.dlmo0_h, c.baseline.dlmo0_h, "dlmo0_h");
        assert_close(base.cbt_min0_h, c.baseline.cbt_min0_h, "cbt_min0_h");
        assert_close(base.sigma_phi0_h, c.baseline.sigma_phi0_h, "sigma_phi0_h");
        assert_close(base.tau_c_h, c.baseline.tau_c_h, "tau_c_h");
        assert_close(base.eta_age, c.baseline.eta_age, "eta_age");
    }
}
