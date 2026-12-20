//! Context classification and constraints for one 15-minute slot (spec S2.4).

use core::f64::consts::PI;

use ce_types::{ContextEnv, EngineError, FlightLegUtc};

use crate::solar_ephemeris::solar_elevation_deg;

/// 15-minute control grid slot duration in milliseconds (Module 2 / 5).
pub const CONTROL_SLOT_MS: i64 = 900_000;

/// Pre-departure transit window length before departure (120 min).
pub const TRANSIT_BEFORE_DEP_MS: i64 = 120 * 60 * 1000;

/// Post-arrival transit window length after arrival (60 min).
pub const TRANSIT_AFTER_ARR_MS: i64 = 60 * 60 * 1000;

/// Takeoff/landing window at each end of a flight (30 min).
pub const TAKEOFF_LANDING_MS: i64 = 30 * 60 * 1000;

/// Feasible illuminance bounds for one context (spec S2.4).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ContextLuxBounds {
    /// Minimum feasible illuminance in lux.
    pub min_lux: f64,
    /// Maximum feasible illuminance in lux.
    pub max_lux: f64,
    /// Floor (lux) specifically for `AVOID_LIGHT` prescriptions.
    pub avoid_light_floor_lux: f64,
}

/// Stage 0 compiled feasibility masks for one 15-minute slot.
#[derive(Debug, Clone, Copy, PartialEq)]
#[allow(clippy::struct_excessive_bools)]
pub struct SlotFeasibility {
    /// Classified environment context.
    pub env: ContextEnv,
    /// Whether core sleep is feasible.
    pub can_sleep: bool,
    /// Whether a nap is feasible.
    pub can_nap: bool,
    /// Whether bright light is feasible.
    pub can_bright_light: bool,
    /// Whether dark glasses are feasible.
    pub can_dark_glasses: bool,
    /// Whether melatonin is feasible.
    pub can_melatonin: bool,
    /// Whether caffeine is feasible.
    pub can_caffeine: bool,
    /// Maximum ambient illuminance in lux.
    pub i_amb_lux: f64,
    /// Spectral weighting factor.
    pub kappa_spec: f64,
}

/// Pure-integer flight context classification for `slot_ms` against `legs`.
///
/// Global precedence, independent of leg list order: `TakeoffLanding` of any
/// leg wins over `InFlight` of any leg, which wins over `AirportTransit` of any
/// leg. Returns `None` when `slot_ms` is outside all flight/transit windows.
#[must_use]
pub fn classify_flight_context(slot_ms: i64, legs: &[FlightLegUtc]) -> Option<ContextEnv> {
    if legs.iter().any(|leg| is_takeoff_or_landing(slot_ms, leg)) {
        return Some(ContextEnv::TakeoffLanding);
    }
    if legs.iter().any(|leg| is_in_flight(slot_ms, leg)) {
        return Some(ContextEnv::InFlight);
    }
    if legs.iter().any(|leg| is_transit(slot_ms, leg)) {
        return Some(ContextEnv::AirportTransit);
    }
    None
}

/// Whether `slot_ms` is within `[dep, dep+30m)` or `[arr-30m, arr)` of `leg`.
const fn is_takeoff_or_landing(slot_ms: i64, leg: &FlightLegUtc) -> bool {
    if slot_ms < leg.dep_utc_ms || slot_ms >= leg.arr_utc_ms {
        return false;
    }
    slot_ms < leg.dep_utc_ms.saturating_add(TAKEOFF_LANDING_MS)
        || slot_ms >= leg.arr_utc_ms.saturating_sub(TAKEOFF_LANDING_MS)
}

/// Whether `slot_ms` is within `[dep+30m, arr-30m)` of `leg`.
const fn is_in_flight(slot_ms: i64, leg: &FlightLegUtc) -> bool {
    slot_ms >= leg.dep_utc_ms.saturating_add(TAKEOFF_LANDING_MS)
        && slot_ms < leg.arr_utc_ms.saturating_sub(TAKEOFF_LANDING_MS)
}

/// Whether `slot_ms` is within `[dep-120m, dep)` or `[arr, arr+60m)` of `leg`.
const fn is_transit(slot_ms: i64, leg: &FlightLegUtc) -> bool {
    let before_dep =
        slot_ms >= leg.dep_utc_ms.saturating_sub(TRANSIT_BEFORE_DEP_MS) && slot_ms < leg.dep_utc_ms;
    let after_arr =
        slot_ms >= leg.arr_utc_ms && slot_ms < leg.arr_utc_ms.saturating_add(TRANSIT_AFTER_ARR_MS);
    before_dep || after_arr
}

/// Maximum daylight illuminance in lux for a given solar elevation.
fn day_max_lux(elevation_deg: f64) -> f64 {
    let raw = 10_000.0 * ce_math::sin(elevation_deg * PI / 180.0);
    raw.clamp(500.0, 10_000.0)
}

/// Context classification and constraints for one 15-minute slot.
#[derive(Debug, Clone, Copy)]
pub struct ContextMask;

impl ContextMask {
    /// Classifies the slot at `slot_ms` against `legs`, falling back to solar
    /// day/night at `(lat, lon)` on the ground.
    ///
    /// # Errors
    ///
    /// Returns [`EngineError::InvalidArgument`] for non-finite coordinates or
    /// latitude outside `[-90, 90]` / longitude outside `[-180, 180]`.
    pub fn for_slot(
        slot_ms: i64,
        legs: &[FlightLegUtc],
        lat: f64,
        lon: f64,
    ) -> Result<ContextEnv, EngineError> {
        if !lat.is_finite() || !(-90.0..=90.0).contains(&lat) {
            return Err(EngineError::InvalidArgument);
        }
        if !lon.is_finite() || !(-180.0..=180.0).contains(&lon) {
            return Err(EngineError::InvalidArgument);
        }
        if let Some(env) = classify_flight_context(slot_ms, legs) {
            return Ok(env);
        }
        let elevation_deg = solar_elevation_deg(lat, lon, slot_ms)?;
        Ok(if elevation_deg > 0.0 {
            ContextEnv::GroundDay
        } else {
            ContextEnv::GroundNight
        })
    }

    /// Feasible lux bounds for `env` (spec S2.4).
    ///
    /// # Errors
    ///
    /// Returns [`EngineError::InvalidArgument`] if `elevation_deg` is not finite.
    pub fn lux_bounds(
        env: ContextEnv,
        elevation_deg: f64,
    ) -> Result<ContextLuxBounds, EngineError> {
        if !elevation_deg.is_finite() {
            return Err(EngineError::InvalidArgument);
        }
        Ok(match env {
            ContextEnv::GroundDay => ContextLuxBounds {
                min_lux: 5.0,
                max_lux: day_max_lux(elevation_deg),
                avoid_light_floor_lux: 0.0,
            },
            ContextEnv::GroundNight => ContextLuxBounds {
                min_lux: 0.0,
                max_lux: 500.0,
                avoid_light_floor_lux: 0.0,
            },
            ContextEnv::AirportTransit => ContextLuxBounds {
                min_lux: 0.0,
                max_lux: 10_000.0,
                avoid_light_floor_lux: 50.0,
            },
            ContextEnv::InFlight | ContextEnv::TakeoffLanding => ContextLuxBounds {
                min_lux: 0.0,
                max_lux: 300.0,
                avoid_light_floor_lux: 0.0,
            },
        })
    }

    /// Whether `SLEEP` is forbidden in `env` (spec S2.4 + FR-12).
    #[must_use]
    pub const fn sleep_forbidden(env: ContextEnv) -> bool {
        matches!(env, ContextEnv::AirportTransit | ContextEnv::TakeoffLanding)
    }

    /// Whether `MELATONIN` is forbidden in `env` (FR-12).
    #[must_use]
    pub const fn melatonin_forbidden(env: ContextEnv) -> bool {
        matches!(env, ContextEnv::AirportTransit | ContextEnv::TakeoffLanding)
    }

    /// Stage 0 feasibility mask compilation for one 15-min slot.
    ///
    /// # Errors
    ///
    /// Returns [`EngineError::InvalidArgument`] if `elevation_deg` is not finite.
    #[allow(clippy::fn_params_excessive_bools)]
    pub fn compile_slot(
        env: ContextEnv,
        elevation_deg: f64,
        in_sleep_opportunity: bool,
        anchor_business_wake: bool,
        clinical_melatonin_allowed: bool,
        clinical_photic_allowed: bool,
    ) -> Result<SlotFeasibility, EngineError> {
        let bounds = Self::lux_bounds(env, elevation_deg)?;
        let sleep_ok = !Self::sleep_forbidden(env)
            && !anchor_business_wake
            && (in_sleep_opportunity || env == ContextEnv::InFlight);
        let nap_ok = !Self::sleep_forbidden(env) && !anchor_business_wake;
        let bright_ok = clinical_photic_allowed && bounds.max_lux >= 250.0;
        let mel_ok = clinical_melatonin_allowed && !Self::melatonin_forbidden(env);
        let kappa = if matches!(env, ContextEnv::GroundDay | ContextEnv::AirportTransit) {
            0.95
        } else {
            0.45
        };
        Ok(SlotFeasibility {
            env,
            can_sleep: sleep_ok,
            can_nap: nap_ok,
            can_bright_light: bright_ok,
            can_dark_glasses: env != ContextEnv::GroundNight,
            can_melatonin: mel_ok,
            can_caffeine: env == ContextEnv::InFlight || !sleep_ok,
            i_amb_lux: bounds.max_lux,
            kappa_spec: kappa,
        })
    }
}
