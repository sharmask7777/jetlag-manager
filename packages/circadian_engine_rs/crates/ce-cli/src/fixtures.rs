//! Embedded golden fixtures matching `packages/circadian_engine/test/golden_fixtures.dart`.

use std::collections::BTreeMap;

use ce_types::{
    AirportLocation, Chronotype, FlightLegUtc, ProfileSnapshot, ProfileSnapshotInput,
    QuickTurnaroundOverride, Sex, SolverInput, SolverTargetMode, SolverWeights,
};

/// A named golden fixture.
#[allow(clippy::redundant_pub_crate)]
pub(crate) struct GoldenFixture {
    /// Fixture identifier matching `test/fixtures/<name>.json`.
    pub name: &'static str,
    /// Human-readable description.
    pub description: &'static str,
    /// Built solver input.
    pub input: SolverInput,
}

/// Returns the shared golden profile snapshot.
fn golden_profile() -> Result<ProfileSnapshot, ce_types::EngineError> {
    ProfileSnapshot::new(ProfileSnapshotInput {
        sleep_start_min: 1380,
        sleep_end_min: 420,
        chronotype: Chronotype::Intermediate,
        age_years: 35,
        sex: Sex::Female,
        use_melatonin: true,
        ..ProfileSnapshotInput::default()
    })
}

/// Returns the shared golden airport locations.
fn golden_locations() -> BTreeMap<String, AirportLocation> {
    let mut map = BTreeMap::new();
    map.insert(
        "BLR".to_owned(),
        AirportLocation {
            lat: 13.1986,
            lon: 77.7066,
            elevation_m: Some(915.0),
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
        "LHR".to_owned(),
        AirportLocation {
            lat: 51.4706,
            lon: -0.4619,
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
    map
}

/// Helper to build a [`FlightLegUtc`] with `tzdata_version = "2026a"`.
fn golden_leg(
    origin: &str,
    dest: &str,
    dep_utc_ms: i64,
    arr_utc_ms: i64,
    dep_tz_offset_min: i32,
    arr_tz_offset_min: i32,
) -> FlightLegUtc {
    FlightLegUtc {
        origin_iata: origin.to_owned(),
        dest_iata: dest.to_owned(),
        dep_utc_ms,
        arr_utc_ms,
        dep_tz_offset_min,
        arr_tz_offset_min,
        tzdata_version: "2026a".to_owned(),
    }
}

/// Helper to build a [`SolverInput`] with golden defaults.
fn golden_input(
    legs: Vec<FlightLegUtc>,
    now_utc_ms: i64,
) -> Result<SolverInput, ce_types::EngineError> {
    Ok(SolverInput {
        profile: golden_profile()?,
        legs,
        now_utc_ms,
        replan_from_now: false,
        prior_plan: None,
        quick_turnaround_override: QuickTurnaroundOverride::Auto,
        airport_locations: golden_locations(),
        weights: SolverWeights::default(),
        target_mode: SolverTargetMode::FinalDestination,
        compliance_confirmed: false,
        pre_travel_days: 3,
    })
}

/// Converts a UTC `(year, month, day, hour, minute)` to Unix epoch milliseconds.
///
/// Uses Howard Hinnant's civil-from-days inverse algorithm.
const fn utc_ms(year: i64, month: i64, day: i64, hour: i64, minute: i64) -> i64 {
    let y = if month <= 2 {
        year.saturating_sub(1)
    } else {
        year
    };
    let era = if y >= 0 { y } else { y.saturating_sub(399) } / 400;
    let yoe = y.saturating_sub(era.saturating_mul(400));
    let m_adj = if month > 2 {
        month.saturating_sub(3)
    } else {
        month.saturating_add(9)
    };
    let doy = ((153_i64.saturating_mul(m_adj).saturating_add(2)) / 5)
        .saturating_add(day.saturating_sub(1));
    let doe = yoe
        .saturating_mul(365)
        .saturating_add(yoe / 4)
        .saturating_sub(yoe / 100)
        .saturating_add(doy);
    let days = era
        .saturating_mul(146_097)
        .saturating_add(doe)
        .saturating_sub(719_468);
    days.saturating_mul(86_400)
        .saturating_add(hour.saturating_mul(3_600))
        .saturating_add(minute.saturating_mul(60))
        .saturating_mul(1000)
}

/// Returns all 5 embedded golden fixtures.
///
/// # Errors
///
/// Returns [`ce_types::EngineError`] if fixture profile construction fails.
#[allow(clippy::too_many_lines, clippy::redundant_pub_crate)]
pub(crate) fn all_golden_fixtures() -> Result<Vec<GoldenFixture>, ce_types::EngineError> {
    Ok(vec![
        GoldenFixture {
            name: "blr_sfo_advance",
            description: "BLR->SFO eastward advance (shortest path -10.5 h), flagship Task 4 trip.",
            input: golden_input(
                vec![golden_leg(
                    "BLR",
                    "SFO",
                    utc_ms(2026, 12, 20, 9, 30),
                    utc_ms(2026, 12, 21, 1, 30),
                    330,
                    -480,
                )],
                utc_ms(2026, 12, 17, 9, 30),
            )?,
        },
        GoldenFixture {
            name: "lhr_jfk_delay",
            description: "LHR->JFK westward delay (+5 h), one-way.",
            input: golden_input(
                vec![golden_leg(
                    "LHR",
                    "JFK",
                    utc_ms(2026, 12, 20, 8, 0),
                    utc_ms(2026, 12, 20, 16, 0),
                    0,
                    -300,
                )],
                utc_ms(2026, 12, 17, 8, 0),
            )?,
        },
        GoldenFixture {
            name: "lhr_jfk_dst_spring_forward",
            description: "LHR->JFK across the US spring-forward instant (2026-03-08 07:00 UTC).",
            input: golden_input(
                vec![golden_leg(
                    "LHR",
                    "JFK",
                    utc_ms(2026, 3, 8, 1, 0),
                    utc_ms(2026, 3, 8, 9, 0),
                    0,
                    -240,
                )],
                utc_ms(2026, 3, 5, 1, 0),
            )?,
        },
        GoldenFixture {
            name: "blr_lhr_jfk_multi_leg",
            description: "BLR->LHR->JFK two-leg itinerary with a 3 h layover (single segment).",
            input: golden_input(
                vec![
                    golden_leg(
                        "BLR",
                        "LHR",
                        utc_ms(2026, 12, 20, 4, 0),
                        utc_ms(2026, 12, 20, 9, 30),
                        330,
                        0,
                    ),
                    golden_leg(
                        "LHR",
                        "JFK",
                        utc_ms(2026, 12, 20, 12, 30),
                        utc_ms(2026, 12, 20, 20, 30),
                        0,
                        -300,
                    ),
                ],
                utc_ms(2026, 12, 17, 4, 0),
            )?,
        },
        GoldenFixture {
            name: "lhr_sfo_quick_turnaround_anchor",
            description: "LHR->SFO 48 h round trip (11 h out, 26 h stay, 11 h back).",
            input: golden_input(
                vec![
                    golden_leg(
                        "LHR",
                        "SFO",
                        utc_ms(2026, 12, 20, 8, 0),
                        utc_ms(2026, 12, 20, 19, 0),
                        0,
                        -480,
                    ),
                    golden_leg(
                        "SFO",
                        "LHR",
                        utc_ms(2026, 12, 21, 21, 0),
                        utc_ms(2026, 12, 22, 8, 0),
                        -480,
                        0,
                    ),
                ],
                utc_ms(2026, 12, 17, 8, 0),
            )?,
        },
    ])
}
