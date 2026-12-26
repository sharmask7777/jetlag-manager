//! Stage 0 context preparation: horizon bounds, solar ephemeris, context masks,
//! target phase trajectory, and business-hours exclusion masks.

use ce_core::context_mask::ContextMask;
use ce_core::sleep_policy::{SleepBudget, is_in_sleep_opportunity, sleep_budget_for_window};
use ce_core::solar_ephemeris::solar_elevation_deg;
use ce_core::trip_segments::{
    TurnaroundShape, cumulative_allowed_shift_h, describe_turnaround, shortest_shift_delta_phi,
};
use ce_types::{ContextEnv, EngineError, SolverInput, SolverTargetMode};

/// Milliseconds in one 15-minute solver slot.
pub const SLOT_MS: i64 = 15 * 60 * 1000;

/// Milliseconds in one hour.
pub const HOUR_MS: i64 = 60 * 60 * 1000;

/// Milliseconds in one 24-hour day.
pub const DAY_MS: i64 = 24 * HOUR_MS;

/// Number of days after final arrival until the phase ramp completes.
pub const RAMP_COMPLETION_DAYS_AFTER_ARRIVAL: i64 = 5;

/// Business-hours start in local minutes (09:00).
const BUSINESS_START_MIN: i32 = 9 * 60;

/// Business-hours end in local minutes (18:00).
const BUSINESS_END_MIN: i32 = 18 * 60;

/// Precomputed Stage 0 per-slot context for a solver run.
#[derive(Debug, Clone)]
pub struct Stage0Context {
    /// Epoch-aligned start timestamp (UTC ms) of each 15-minute slot.
    pub slot_starts_ms: Vec<i64>,
    /// Hard-constraint context environment for each slot.
    pub masks: Vec<ContextEnv>,
    /// Effective solar elevation (degrees) at each slot's midpoint.
    pub solar_elevations_deg: Vec<f64>,
    /// Target circadian phase `phi_target` (radians) at each slot's start.
    pub target_phis: Vec<f64>,
    /// Whether each slot's midpoint falls in the sleep opportunity window.
    pub sleep_opportunities: Vec<bool>,
    /// Whether each slot falls in destination business hours (09:00–18:00 local)
    /// under `SolverTargetMode::HomeAnchor`.
    pub business_hours_exclusion: Vec<bool>,
    /// Sleep budget derived from the user's habitual sleep window.
    pub sleep_budget: SleepBudget,
    /// Effective horizon start (UTC ms).
    pub horizon_start_ms: i64,
    /// Effective horizon end (UTC ms).
    pub horizon_end_ms: i64,
    /// First flight departure (UTC ms).
    pub departure_ms: i64,
    /// Phase ramp completion timestamp (UTC ms).
    pub ramp_end_ms: i64,
    /// Total target phase shift in radians.
    pub delta_phi: f64,
    /// Optional turnaround geometry for round trips.
    pub turnaround: Option<TurnaroundShape>,
}

/// Horizon bounds computed from a [`SolverInput`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct HorizonBounds {
    /// Effective horizon start (UTC ms).
    pub horizon_start_ms: i64,
    /// Effective horizon end (UTC ms).
    pub horizon_end_ms: i64,
    /// First flight departure (UTC ms).
    pub departure_ms: i64,
    /// Phase ramp completion timestamp (UTC ms).
    pub ramp_end_ms: i64,
}

/// Converts an `i64` to `f64` for time-span ratios.
#[must_use]
#[allow(clippy::as_conversions, clippy::cast_precision_loss)]
const fn i64_to_f64(val: i64) -> f64 {
    val as f64
}

/// Floors `utc_ms` to the nearest 15-minute slot boundary.
#[must_use]
pub const fn floor_to_slot(utc_ms: i64) -> i64 {
    utc_ms.div_euclid(SLOT_MS).saturating_mul(SLOT_MS)
}

/// Ceils `utc_ms` up to the nearest 15-minute slot boundary.
#[must_use]
pub const fn ceil_to_slot(utc_ms: i64) -> i64 {
    let rem = utc_ms.rem_euclid(SLOT_MS);
    if rem == 0 {
        utc_ms
    } else {
        utc_ms.saturating_add(SLOT_MS.saturating_sub(rem))
    }
}

/// Computes [`HorizonBounds`] for `input`.
///
/// # Errors
///
/// Returns [`EngineError::InvalidArgument`] if `input.legs` is empty or timestamps overflow.
pub fn compute_horizon(input: &SolverInput) -> Result<HorizonBounds, EngineError> {
    let first_leg = input.legs.first().ok_or(EngineError::InvalidArgument)?;
    let last_leg = input.legs.last().ok_or(EngineError::InvalidArgument)?;

    let departure_ms = first_leg.dep_utc_ms;
    let arrival_ms = last_leg.arr_utc_ms;
    let pre_days = if input.profile.use_pre_travel {
        i64::from(input.pre_travel_days)
    } else {
        0
    };
    let pre_travel_ms = pre_days
        .checked_mul(DAY_MS)
        .ok_or(EngineError::InvalidArgument)?;
    let raw_start = floor_to_slot(departure_ms.saturating_sub(pre_travel_ms));
    let horizon_start_ms = if input.replan_from_now {
        raw_start.max(floor_to_slot(input.now_utc_ms))
    } else {
        raw_start
    };
    let ramp_end_ms = arrival_ms.saturating_add(RAMP_COMPLETION_DAYS_AFTER_ARRIVAL * DAY_MS);
    let horizon_end_ms = ceil_to_slot(ramp_end_ms);
    Ok(HorizonBounds {
        horizon_start_ms,
        horizon_end_ms,
        departure_ms,
        ramp_end_ms,
    })
}

/// Builds the full [`Stage0Context`] for `input` under `mode`.
///
/// # Errors
///
/// Returns [`EngineError::InvalidArgument`] if `input` has no legs, invalid sleep window,
/// or missing airport coordinates.
/// Computes the aligned phase-shift start timestamp respecting `use_pre_travel`.
fn compute_shift_start_ms(input: &SolverInput, departure_ms: i64) -> i64 {
    let pre_days = if input.profile.use_pre_travel {
        i64::from(input.pre_travel_days)
    } else {
        0
    };
    floor_to_slot(departure_ms.saturating_sub(pre_days.saturating_mul(DAY_MS)))
}

/// Computes the Stage 0 target phase shift `delta_phi` in radians.
fn compute_stage0_delta_phi(
    mode: SolverTargetMode,
    home_offset_min: i32,
    last_arr_offset_min: i32,
    turnaround: Option<&TurnaroundShape>,
) -> f64 {
    match mode {
        SolverTargetMode::HomeAnchor => 0.0,
        SolverTargetMode::FinalDestination => {
            shortest_shift_delta_phi(home_offset_min, last_arr_offset_min)
        }
        SolverTargetMode::ShiftExcursion => turnaround.map_or_else(
            || shortest_shift_delta_phi(home_offset_min, last_arr_offset_min),
            |s| s.destination_delta_phi,
        ),
    }
}

/// Builds the Stage 0 discretized horizon context for `input` and `mode`.
///
/// # Errors
///
/// Returns [`EngineError::InvalidArgument`] if `input` has no legs, invalid sleep window,
/// or out-of-range coordinates.
/// Per-slot arrays produced during Stage 0 horizon traversal.
struct SlotArrays {
    /// Epoch-aligned start timestamp (UTC ms) of each 15-minute slot.
    slot_starts_ms: Vec<i64>,
    /// Hard-constraint context environment for each slot.
    masks: Vec<ContextEnv>,
    /// Effective solar elevation (degrees) at each slot's midpoint.
    solar_elevations_deg: Vec<f64>,
    /// Target circadian phase `phi_target` (radians) at each slot's start.
    target_phis: Vec<f64>,
    /// Whether each slot's midpoint falls in the sleep opportunity window.
    sleep_opportunities: Vec<bool>,
    /// Business-hours exclusion flags.
    business_hours_exclusion: Vec<bool>,
}

/// Builds per-slot arrays across `[bounds.horizon_start_ms, bounds.horizon_end_ms)`.
fn build_slot_arrays(
    input: &SolverInput,
    mode: SolverTargetMode,
    bounds: HorizonBounds,
    delta_phi: f64,
    turnaround: Option<&TurnaroundShape>,
    target_sleep_min: i32,
) -> Result<SlotArrays, EngineError> {
    let mut out = SlotArrays {
        slot_starts_ms: Vec::new(),
        masks: Vec::new(),
        solar_elevations_deg: Vec::new(),
        target_phis: Vec::new(),
        sleep_opportunities: Vec::new(),
        business_hours_exclusion: Vec::new(),
    };
    let home_offset_min = input.legs.first().map_or(0, |l| l.dep_tz_offset_min);
    let shift_start_ms = compute_shift_start_ms(input, bounds.departure_ms);
    let mut cur_ms = bounds.horizon_start_ms;
    while cur_ms < bounds.horizon_end_ms {
        let mid_ms = cur_ms.saturating_add(SLOT_MS / 2);
        let (mlat, mlon) = active_lat_lon(input, cur_ms)?;
        let (lat, lon) = active_lat_lon(input, mid_ms)?;
        out.masks
            .push(ContextMask::for_slot(cur_ms, &input.legs, mlat, mlon)?);
        out.solar_elevations_deg
            .push(solar_elevation_deg(lat, lon, mid_ms)?);
        out.target_phis.push(target_phase_for_slot(
            cur_ms, bounds, delta_phi, mode, turnaround,
        ));
        let delta_h_verify = verify_delta_h_at(cur_ms, shift_start_ms, bounds, delta_phi, mode);
        out.sleep_opportunities.push(is_in_sleep_opportunity(
            mid_ms,
            home_offset_min,
            input.profile.sleep_start_min,
            target_sleep_min,
            delta_h_verify,
        ));
        out.business_hours_exclusion
            .push(is_business_hours_excluded(mid_ms, mode, turnaround));
        out.slot_starts_ms.push(cur_ms);
        cur_ms = cur_ms.saturating_add(SLOT_MS);
    }
    Ok(out)
}

/// Builds the Stage 0 discretized horizon context for `input` and `mode`.
///
/// # Errors
///
/// Returns [`EngineError::InvalidArgument`] if `input` has no legs, invalid sleep window,
/// or out-of-range coordinates.
pub fn build_stage0_context(
    input: &SolverInput,
    mode: SolverTargetMode,
) -> Result<Stage0Context, EngineError> {
    let bounds = compute_horizon(input)?;
    let sleep_budget =
        sleep_budget_for_window(input.profile.sleep_start_min, input.profile.sleep_end_min)?;

    let first_leg = input.legs.first().ok_or(EngineError::InvalidArgument)?;
    let last_leg = input.legs.last().ok_or(EngineError::InvalidArgument)?;
    let turnaround = describe_turnaround(&input.legs);
    let delta_phi = compute_stage0_delta_phi(
        mode,
        first_leg.dep_tz_offset_min,
        last_leg.arr_tz_offset_min,
        turnaround.as_ref(),
    );
    let slots = build_slot_arrays(
        input,
        mode,
        bounds,
        delta_phi,
        turnaround.as_ref(),
        sleep_budget.target_sleep_min,
    )?;

    Ok(Stage0Context {
        slot_starts_ms: slots.slot_starts_ms,
        masks: slots.masks,
        solar_elevations_deg: slots.solar_elevations_deg,
        target_phis: slots.target_phis,
        sleep_opportunities: slots.sleep_opportunities,
        business_hours_exclusion: slots.business_hours_exclusion,
        sleep_budget,
        horizon_start_ms: bounds.horizon_start_ms,
        horizon_end_ms: bounds.horizon_end_ms,
        departure_ms: bounds.departure_ms,
        ramp_end_ms: bounds.ramp_end_ms,
        delta_phi,
        turnaround,
    })
}

/// Computes target phase `phi_target` (radians) at `slot_ms`.
#[must_use]
fn target_phase_for_slot(
    slot_ms: i64,
    bounds: HorizonBounds,
    delta_phi: f64,
    mode: SolverTargetMode,
    turnaround: Option<&TurnaroundShape>,
) -> f64 {
    if mode == SolverTargetMode::HomeAnchor {
        return 0.0;
    }
    if mode == SolverTargetMode::ShiftExcursion
        && let Some(shape) = turnaround
    {
        if slot_ms >= shape.return_departure_ms {
            let return_span = bounds.ramp_end_ms.saturating_sub(shape.return_departure_ms);
            if return_span <= 0 {
                return 0.0;
            }
            let frac = i64_to_f64(slot_ms.saturating_sub(shape.return_departure_ms))
                / i64_to_f64(return_span);
            return shape.destination_delta_phi * (1.0 - frac.clamp(0.0, 1.0));
        }
        let out_span = shape
            .final_arrival_ms
            .saturating_sub(bounds.horizon_start_ms);
        if out_span <= 0 {
            return shape.destination_delta_phi;
        }
        let frac =
            i64_to_f64(slot_ms.saturating_sub(bounds.horizon_start_ms)) / i64_to_f64(out_span);
        return shape.destination_delta_phi * frac.clamp(0.0, 1.0);
    }

    let allowed_h =
        cumulative_allowed_shift_h(slot_ms, bounds.horizon_start_ms, bounds.departure_ms);
    let total_span_h = if bounds.ramp_end_ms > bounds.horizon_start_ms {
        i64_to_f64(bounds.ramp_end_ms.saturating_sub(bounds.horizon_start_ms)) / 3_600_000.0
    } else {
        1.0
    };
    let frac = (allowed_h / total_span_h).clamp(0.0, 1.0);
    delta_phi * frac
}

/// Computes the target phase shift in hours at `slot_ms` matching `ce-verify`.
fn verify_delta_h_at(
    slot_ms: i64,
    shift_start_ms: i64,
    bounds: HorizonBounds,
    delta_phi: f64,
    mode: SolverTargetMode,
) -> f64 {
    if mode == SolverTargetMode::HomeAnchor {
        return 0.0;
    }
    let delta_h = delta_phi * 12.0 / core::f64::consts::PI;
    if delta_h.abs() < 1e-9 {
        return 0.0;
    }
    if slot_ms >= bounds.ramp_end_ms {
        return delta_h;
    }
    let allowed_pre = cumulative_allowed_shift_h(slot_ms, shift_start_ms, bounds.departure_ms);
    let post_days = if slot_ms <= bounds.departure_ms {
        0.0
    } else {
        i64_to_f64(slot_ms.saturating_sub(bounds.departure_ms)) / 86_400_000.0
    };
    let total_allowed = allowed_pre + post_days * 1.5;
    if delta_h > 0.0 {
        delta_h.min(total_allowed)
    } else {
        delta_h.max(-total_allowed)
    }
}

/// Computes `(lat, lon)` at `mid_ms`.
///
/// # Errors
///
/// Returns [`EngineError::InvalidArgument`] if the flight endpoint or active
/// airport at `mid_ms` has no entry in [`SolverInput::airport_locations`].
fn active_lat_lon(input: &SolverInput, mid_ms: i64) -> Result<(f64, f64), EngineError> {
    if let Some(leg) = input
        .legs
        .iter()
        .find(|l| mid_ms >= l.dep_utc_ms && mid_ms < l.arr_utc_ms)
    {
        let dep = input
            .airport_locations
            .get(&leg.origin_iata)
            .ok_or(EngineError::InvalidArgument)?;
        let arr = input
            .airport_locations
            .get(&leg.dest_iata)
            .ok_or(EngineError::InvalidArgument)?;
        let span = leg.arr_utc_ms.saturating_sub(leg.dep_utc_ms);
        let frac = if span > 0 {
            let f = i64_to_f64(mid_ms.saturating_sub(leg.dep_utc_ms)) / i64_to_f64(span);
            f.clamp(0.0, 1.0)
        } else {
            0.5
        };
        return Ok((
            dep.lat + frac * (arr.lat - dep.lat),
            dep.lon + frac * (arr.lon - dep.lon),
        ));
    }
    let iata = active_airport_iata(input, mid_ms);
    let active = input
        .airport_locations
        .get(iata)
        .ok_or(EngineError::InvalidArgument)?;
    Ok((active.lat, active.lon))
}

/// Returns the active airport IATA code at `mid_ms`.
fn active_airport_iata(input: &SolverInput, mid_ms: i64) -> &str {
    for leg in &input.legs {
        if mid_ms < leg.dep_utc_ms {
            return &leg.origin_iata;
        }
    }
    input.legs.last().map_or("", |leg| leg.dest_iata.as_str())
}

/// Returns `true` if `mid_ms` falls in destination business hours (09:00–18:00 local)
/// during a `HomeAnchor` turnaround stay.
fn is_business_hours_excluded(
    mid_ms: i64,
    mode: SolverTargetMode,
    turnaround: Option<&TurnaroundShape>,
) -> bool {
    if mode != SolverTargetMode::HomeAnchor {
        return false;
    }
    let Some(shape) = turnaround else {
        return false;
    };
    if mid_ms < shape.final_arrival_ms || mid_ms >= shape.return_departure_ms {
        return false;
    }
    let dest_offset_min = shape.destination_offset_min;
    let local_ms = mid_ms.saturating_add(i64::from(dest_offset_min).saturating_mul(60_000));
    let local_min = i32::try_from(local_ms.div_euclid(60_000).rem_euclid(1440)).unwrap_or(0);
    (BUSINESS_START_MIN..BUSINESS_END_MIN).contains(&local_min)
}

#[cfg(test)]
mod tests {
    //! Unit tests for the airport-coordinate lookup in [`active_lat_lon`].

    #![allow(clippy::expect_used)]

    use std::collections::BTreeMap;

    use ce_types::{
        AirportLocation, FlightLegUtc, ProfileSnapshot, ProfileSnapshotInput,
        QuickTurnaroundOverride, SolverWeights,
    };

    use super::*;

    /// Base timestamp: 2026-06-01T00:00:00Z in epoch ms.
    const BASE_MS: i64 = 1_780_272_000_000;

    /// One hour in milliseconds.
    const HOUR_MS: i64 = 3_600_000;

    /// An airport location at `(lat, lon)` with a known elevation.
    fn airport(lat: f64, lon: f64) -> AirportLocation {
        AirportLocation {
            lat,
            lon,
            elevation_m: Some(0.0),
        }
    }

    /// One-hour `LHR -> JFK` leg departing at [`BASE_MS`].
    fn leg() -> FlightLegUtc {
        FlightLegUtc {
            origin_iata: "LHR".to_owned(),
            dest_iata: "JFK".to_owned(),
            dep_utc_ms: BASE_MS,
            arr_utc_ms: BASE_MS + HOUR_MS,
            dep_tz_offset_min: 60,
            arr_tz_offset_min: -240,
            tzdata_version: "2026a".to_owned(),
        }
    }

    /// A [`SolverInput`] holding [`leg`] and `airports`.
    ///
    /// Built as a struct literal on purpose: [`SolverInput::new`] rejects a
    /// missing airport, so this is the only way to reach the lookup's
    /// fail-closed branch.
    fn input_with(airports: BTreeMap<String, AirportLocation>) -> SolverInput {
        SolverInput {
            profile: ProfileSnapshot::new(ProfileSnapshotInput::default())
                .expect("default profile is valid"),
            legs: vec![leg()],
            now_utc_ms: BASE_MS,
            replan_from_now: false,
            airport_locations: airports,
            prior_plan: None,
            weights: SolverWeights::default(),
            target_mode: SolverTargetMode::FinalDestination,
            quick_turnaround_override: QuickTurnaroundOverride::Auto,
            compliance_confirmed: true,
            pre_travel_days: 1,
        }
    }

    /// A complete airport map resolves to coordinates (departure endpoint here).
    #[test]
    fn active_lat_lon_resolves_known_airports() {
        let mut airports = BTreeMap::new();
        airports.insert("LHR".to_owned(), airport(51.47, -0.4543));
        airports.insert("JFK".to_owned(), airport(40.6413, -73.7781));
        let input = input_with(airports);
        let (lat, lon) = active_lat_lon(&input, BASE_MS).expect("both endpoints are known");
        assert!((lat - 51.47).abs() <= 1e-9, "lat = {lat}");
        assert!((lon - -0.4543).abs() <= 1e-9, "lon = {lon}");
    }

    /// A mid-flight sample whose destination airport is missing fails closed
    /// instead of substituting `(0.0, 0.0)`.
    #[test]
    fn active_lat_lon_rejects_a_missing_flight_endpoint() {
        let mut airports = BTreeMap::new();
        airports.insert("LHR".to_owned(), airport(51.47, -0.4543));
        let input = input_with(airports);
        assert!(matches!(
            active_lat_lon(&input, BASE_MS + HOUR_MS / 2),
            Err(EngineError::InvalidArgument)
        ));
    }

    /// Outside any flight, a missing active airport fails closed instead of
    /// substituting `(0.0, 0.0)`.
    #[test]
    fn active_lat_lon_rejects_a_missing_active_airport() {
        let input = input_with(BTreeMap::new());
        assert!(matches!(
            active_lat_lon(&input, BASE_MS - HOUR_MS),
            Err(EngineError::InvalidArgument)
        ));
    }

    /// `build_stage0_context` propagates the lookup error from the in-flight
    /// branch rather than returning a context with bogus coordinates.
    #[test]
    fn build_stage0_context_propagates_a_missing_airport() {
        let mut airports = BTreeMap::new();
        airports.insert("LHR".to_owned(), airport(51.47, -0.4543));
        let input = input_with(airports);
        assert!(matches!(
            build_stage0_context(&input, SolverTargetMode::FinalDestination),
            Err(EngineError::InvalidArgument)
        ));
    }
}
