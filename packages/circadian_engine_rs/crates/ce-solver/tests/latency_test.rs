//! Latency benchmark test for a 14-day / 4-leg multi-leg itinerary.

#![allow(clippy::expect_used)]

use std::collections::BTreeMap;
use std::time::Instant;

use ce_solver::solve_trip;
use ce_types::{
    AirportLocation, FlightLegUtc, ProfileSnapshot, ProfileSnapshotInput, QuickTurnaroundOverride,
    SolverInput, SolverTargetMode, SolverWeights,
};

/// Base timestamp: 2026-06-01T00:00:00Z in epoch ms.
const BASE_MS: i64 = 1_780_272_000_000;
/// One hour in ms.
const HOUR_MS: i64 = 3_600_000;
/// One day in ms.
const DAY_MS: i64 = 24 * HOUR_MS;

fn four_leg_airports() -> BTreeMap<String, AirportLocation> {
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
    map.insert(
        "HND".to_owned(),
        AirportLocation {
            lat: 35.5494,
            lon: 139.7798,
            elevation_m: Some(6.0),
        },
    );
    map
}

fn fourteen_day_four_leg_input() -> SolverInput {
    SolverInput {
        profile: ProfileSnapshot::new(ProfileSnapshotInput::default()).expect("valid profile"),
        legs: vec![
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
                dep_utc_ms: BASE_MS + 5 * DAY_MS,
                arr_utc_ms: BASE_MS + 5 * DAY_MS + 6 * HOUR_MS,
                dep_tz_offset_min: -240,
                arr_tz_offset_min: -420,
                tzdata_version: "2026a".to_owned(),
            },
            FlightLegUtc {
                origin_iata: "SFO".to_owned(),
                dest_iata: "HND".to_owned(),
                dep_utc_ms: BASE_MS + 8 * DAY_MS,
                arr_utc_ms: BASE_MS + 8 * DAY_MS + 11 * HOUR_MS,
                dep_tz_offset_min: -420,
                arr_tz_offset_min: 540,
                tzdata_version: "2026a".to_owned(),
            },
            FlightLegUtc {
                origin_iata: "HND".to_owned(),
                dest_iata: "LHR".to_owned(),
                dep_utc_ms: BASE_MS + 11 * DAY_MS,
                arr_utc_ms: BASE_MS + 11 * DAY_MS + 14 * HOUR_MS,
                dep_tz_offset_min: 540,
                arr_tz_offset_min: 60,
                tzdata_version: "2026a".to_owned(),
            },
        ],
        now_utc_ms: BASE_MS,
        replan_from_now: false,
        airport_locations: four_leg_airports(),
        weights: SolverWeights::default(),
        pre_travel_days: 2,
        prior_plan: None,
        target_mode: SolverTargetMode::FinalDestination,
        quick_turnaround_override: QuickTurnaroundOverride::Auto,
        compliance_confirmed: false,
    }
}

#[test]
fn latency_14_day_4_leg_trip_is_bounded() {
    let input = fourteen_day_four_leg_input();
    let start = Instant::now();
    let res = solve_trip(&input).expect("14-day/4-leg solve must succeed");
    let elapsed_ms = start.elapsed().as_secs_f64() * 1000.0;
    assert_eq!(res.segments.len(), 4);
    assert_ne!(res.stitched_plan.as_plan().blocks.len(), 0);
    // Generous debug-mode budget (release mode is typically < 50 ms).
    assert!(
        elapsed_ms < 5_000.0,
        "14-day/4-leg solve took {elapsed_ms:.1} ms (exceeded 5000 ms debug budget)"
    );
}
