//! Trip segment splitting, shortest-path phase shift, and turnaround analysis.

use core::f64::consts::PI;

use ce_types::{EngineError, FlightLegUtc, Strategy};

/// Segment kinds persisted per plan row (spec §3.2 `circadian_plans`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SegmentType {
    /// Outbound segment.
    Outbound,
    /// Intermediate stopover segment.
    Stopover,
    /// Homebound return segment.
    Homebound,
}

impl SegmentType {
    /// Database string value for this segment type.
    #[must_use]
    pub const fn db_value(self) -> &'static str {
        match self {
            Self::Outbound => "OUTBOUND",
            Self::Stopover => "STOPOVER",
            Self::Homebound => "HOMEBOUND",
        }
    }
}

/// Layover length that splits a trip into distinct segments (FR-05):
/// strictly greater than 36 h splits; exactly 36 h does not.
pub const SEGMENT_SPLIT_LAYOVER_MS: i64 = 36 * 3_600_000;

/// Maximum destination stay for quick-turnaround eligibility (FR-14 / §2.5).
pub const QUICK_TURNAROUND_MAX_STAY_MS: i64 = 72 * 3_600_000;

/// `|final_offset - origin_offset|` tolerance for "returns to origin timezone" (FR-14: ±1 h).
pub const QUICK_TURNAROUND_RETURN_TOLERANCE_MIN: i32 = 60;

/// A "far destination" is more than this many minutes (shortest-path) from home.
const FAR_DESTINATION_MIN_OFFSET_MIN: i32 = 60;

/// Pre-travel target-shift slew cap (hours per day).
pub const MAX_PRE_TRAVEL_SHIFT_RATE_H_PER_DAY: f64 = 1.0;

/// Post-departure modeled advance/delay slew cap (hours per day).
pub const MAX_MODELED_SHIFT_RATE_H_PER_DAY: f64 = 1.5;

/// One contiguous run of legs forming a single segment (FR-05).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TripSegment {
    /// Zero-based segment index.
    pub index: usize,
    /// Segment classification (`Outbound`, `Stopover`, or `Homebound`).
    pub segment_type: SegmentType,
    /// Flight legs in this segment.
    pub legs: Vec<FlightLegUtc>,
}

impl TripSegment {
    /// Departure UTC timestamp of the first leg in this segment.
    #[must_use]
    pub fn first_departure_ms(&self) -> i64 {
        self.legs.first().map_or(0, |l| l.dep_utc_ms)
    }

    /// Arrival UTC timestamp of the last leg in this segment.
    #[must_use]
    pub fn last_arrival_ms(&self) -> i64 {
        self.legs.last().map_or(0, |l| l.arr_utc_ms)
    }
}

/// Splits `legs` into FR-05 segments.
///
/// # Errors
///
/// Returns [`EngineError::InvalidArgument`] if `legs` is empty.
/// Returns `true` when the layover between `prev_arr_ms` and `next_dep_ms`
/// exceeds `SEGMENT_SPLIT_LAYOVER_MS` and should start a new [`TripSegment`].
#[must_use]
pub const fn should_split_segment_at_layover_core(prev_arr_ms: i64, next_dep_ms: i64) -> bool {
    next_dep_ms.saturating_sub(prev_arr_ms) > SEGMENT_SPLIT_LAYOVER_MS
}

/// Maps segment index and total count to [`SegmentType`].
#[must_use]
pub const fn segment_type_for_core(index: usize, count: usize) -> SegmentType {
    if count <= 1 || index == 0 {
        SegmentType::Outbound
    } else if index == count.saturating_sub(1) {
        SegmentType::Homebound
    } else {
        SegmentType::Stopover
    }
}

/// Splits a chronologically sorted list of flight legs into [`TripSegment`]s.
///
/// # Errors
///
/// Returns [`EngineError::InvalidArgument`] if `legs` is empty.
pub fn split_trip_segments(legs: &[FlightLegUtc]) -> Result<Vec<TripSegment>, EngineError> {
    let Some(first) = legs.first() else {
        return Err(EngineError::InvalidArgument);
    };
    let mut runs: Vec<Vec<FlightLegUtc>> = Vec::new();
    let mut current = vec![first.clone()];
    for pair in legs.windows(2) {
        if let [prev, next] = pair {
            if should_split_segment_at_layover_core(prev.arr_utc_ms, next.dep_utc_ms) {
                runs.push(current);
                current = Vec::new();
            }
            current.push(next.clone());
        }
    }
    runs.push(current);
    let count = runs.len();
    Ok(runs
        .into_iter()
        .enumerate()
        .map(|(index, seg_legs)| TripSegment {
            index,
            segment_type: segment_type_for_core(index, count),
            legs: seg_legs,
        })
        .collect())
}

/// Signed shortest-path phase shift (radians) that takes a clock entrained
/// at `home_offset_min` to the same local clock time at `dest_offset_min`.
#[must_use]
pub fn shortest_shift_delta_phi(home_offset_min: i32, dest_offset_min: i32) -> f64 {
    let raw_shift_min = home_offset_min.saturating_sub(dest_offset_min);
    let shift_min = raw_shift_min
        .saturating_add(720)
        .rem_euclid(1440)
        .saturating_sub(720);
    2.0 * PI * f64::from(shift_min) / 1440.0
}

/// Shift strategy for a signed destination delta (positive delays; zero tie reports advance).
#[must_use]
pub fn shift_strategy_for_delta_phi(delta_phi: f64) -> Strategy {
    if delta_phi > 0.0 {
        Strategy::ShiftDelay
    } else {
        Strategy::ShiftAdvance
    }
}

/// Cumulative target-shift hours permitted by `t_ms` under the Module 5 Practicality Filter.
#[must_use]
#[allow(clippy::cast_precision_loss, clippy::as_conversions)]
pub fn cumulative_allowed_shift_h(t_ms: i64, start_ms: i64, departure_ms: i64) -> f64 {
    if t_ms <= start_ms {
        return 0.0;
    }
    let hour_ms = 3_600_000.0;
    let pre_end = if departure_ms > start_ms {
        t_ms.min(departure_ms)
    } else {
        start_ms
    };
    let pre_hours = pre_end.saturating_sub(start_ms).max(0) as f64 / hour_ms;
    let mut allowed_h = pre_hours * MAX_PRE_TRAVEL_SHIFT_RATE_H_PER_DAY / 24.0;
    let post_start = departure_ms.max(start_ms);
    if t_ms > post_start {
        let post_hours = t_ms.saturating_sub(post_start) as f64 / hour_ms;
        allowed_h += post_hours * MAX_MODELED_SHIFT_RATE_H_PER_DAY / 24.0;
    }
    allowed_h
}

/// Shape of a round trip's far-destination turnaround, when one exists.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct TurnaroundShape {
    /// Home timezone offset in minutes.
    pub home_offset_min: i32,
    /// Destination timezone offset in minutes.
    pub destination_offset_min: i32,
    /// Signed shortest-path shift from home to destination (radians).
    pub destination_delta_phi: f64,
    /// Arrival instant at the destination (end of outbound travel).
    pub outbound_arrival_ms: i64,
    /// First departure instant after arriving at the destination.
    pub return_departure_ms: i64,
    /// Arrival instant of the final leg (back within ±1 h of home).
    pub final_arrival_ms: i64,
    /// Ground stay at the destination: `return_departure_ms - outbound_arrival_ms`.
    pub stay_ms: i64,
}

/// Signed shortest-path difference `a - b` in minutes, in `[-720, 720)`.
const fn shortest_offset_diff_min(a: i32, b: i32) -> i32 {
    a.saturating_sub(b)
        .saturating_add(720)
        .rem_euclid(1440)
        .saturating_sub(720)
}

/// Index of the destination leg: farthest (shortest-path) from home, last winning ties.
fn last_far_arrival_index(legs: &[FlightLegUtc], home_offset_min: i32) -> Option<usize> {
    let mut best_index: Option<usize> = None;
    let mut best_distance_min = FAR_DESTINATION_MIN_OFFSET_MIN;
    for (i, leg) in legs.iter().enumerate() {
        let distance_min = shortest_offset_diff_min(leg.arr_tz_offset_min, home_offset_min).abs();
        if distance_min > best_distance_min {
            best_distance_min = distance_min;
            best_index = Some(i);
        } else if best_index.is_some() && distance_min == best_distance_min {
            best_index = Some(i);
        }
    }
    best_index
}

/// Checks whether a progress value lies on the monotonic arc toward `dest_progress`.
const fn on_monotonic_arc(progress: i32, prev_progress: i32, dest_progress: i32) -> bool {
    if dest_progress >= 0 {
        progress >= prev_progress && progress <= dest_progress
    } else {
        progress <= prev_progress && progress >= dest_progress
    }
}

/// True when every arrival offset up to `dest_index` lies on the shortest arc monotonically.
fn is_en_route_monotonic(legs: &[FlightLegUtc], home_offset_min: i32, dest_index: usize) -> bool {
    let Some(dest_leg) = legs.get(dest_index) else {
        return false;
    };
    let dest_progress = shortest_offset_diff_min(dest_leg.arr_tz_offset_min, home_offset_min);
    let mut prev_progress = 0;
    for leg in legs.iter().take(dest_index.saturating_add(1)) {
        let progress = shortest_offset_diff_min(leg.arr_tz_offset_min, home_offset_min);
        if !on_monotonic_arc(progress, prev_progress, dest_progress) {
            return false;
        }
        prev_progress = progress;
    }
    true
}

/// Single-destination gate: monotonic en-route arrivals and all other stays <= 36 h.
fn is_single_destination_trip(
    legs: &[FlightLegUtc],
    home_offset_min: i32,
    dest_index: usize,
) -> bool {
    if !is_en_route_monotonic(legs, home_offset_min, dest_index) {
        return false;
    }
    for (i, pair) in legs.windows(2).enumerate() {
        if i == dest_index {
            continue;
        }
        if let [prev, next] = pair
            && next.dep_utc_ms.saturating_sub(prev.arr_utc_ms) > SEGMENT_SPLIT_LAYOVER_MS
        {
            return false;
        }
    }
    true
}

/// Describes the turnaround of `legs`, or `None` when not a single-destination round trip.
#[must_use]
pub fn describe_turnaround(legs: &[FlightLegUtc]) -> Option<TurnaroundShape> {
    let (first, last) = match (legs.first(), legs.last()) {
        (Some(f), Some(l)) if legs.len() >= 2 => (f, l),
        _ => return None,
    };
    let home_offset_min = first.dep_tz_offset_min;
    let final_offset_min = last.arr_tz_offset_min;
    if final_offset_min.saturating_sub(home_offset_min).abs()
        > QUICK_TURNAROUND_RETURN_TOLERANCE_MIN
    {
        return None;
    }
    let index = last_far_arrival_index(legs, home_offset_min)?;
    if !is_single_destination_trip(legs, home_offset_min, index) {
        return None;
    }
    let dest_leg = legs.get(index)?;
    let next_leg = legs.get(index.saturating_add(1))?;
    let outbound_arrival_ms = dest_leg.arr_utc_ms;
    let return_departure_ms = next_leg.dep_utc_ms;
    Some(TurnaroundShape {
        home_offset_min,
        destination_offset_min: dest_leg.arr_tz_offset_min,
        destination_delta_phi: shortest_shift_delta_phi(
            home_offset_min,
            dest_leg.arr_tz_offset_min,
        ),
        outbound_arrival_ms,
        return_departure_ms,
        final_arrival_ms: last.arr_utc_ms,
        stay_ms: return_departure_ms.saturating_sub(outbound_arrival_ms),
    })
}

/// Whether `legs` qualify for the §2.5 dual-simulation comparator (stay <= 72 h).
#[must_use]
pub fn is_quick_turnaround_candidate(legs: &[FlightLegUtc]) -> bool {
    describe_turnaround(legs).is_some_and(|shape| shape.stay_ms <= QUICK_TURNAROUND_MAX_STAY_MS)
}
