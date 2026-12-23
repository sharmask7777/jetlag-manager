//! Quick-turnaround dual-simulation comparator (Shift vs. Home-Anchor).

use crate::beam::wrapped_diff_rad;
use crate::hierarchical::HierarchicalCircadianSolver;
use ce_core::trip_segments::{
    TurnaroundShape, describe_turnaround, is_quick_turnaround_candidate,
    shift_strategy_for_delta_phi, shortest_shift_delta_phi,
};
use ce_types::{
    EngineError, PlanResult, QuickTurnaroundOverride, SolverInput, SolverTargetMode, Strategy,
};
use ce_verify::{CertifiedPlan, validate_plan_result};

/// Weight of the daytime-sleepiness term in integrated misalignment (`pi / 6`).
pub const QUICK_TURNAROUND_LAMBDA: f64 = core::f64::consts::PI / 6.0;

/// Weight of the rolling 24 h sleep-excess term in integrated misalignment (`pi / 12`).
pub const QUICK_TURNAROUND_SLEEP_EXCESS_WEIGHT: f64 = core::f64::consts::PI / 12.0;

/// Anchor-selection threshold: Home-Anchor ships iff `m_anchor < 0.85 * m_shift`.
pub const QUICK_TURNAROUND_ANCHOR_RATIO_THRESHOLD: f64 = 0.85;

/// Outcome of the dual-simulation comparison for one trip.
#[derive(Debug, Clone, PartialEq)]
pub struct QuickTurnaroundEvaluation {
    /// Whether the trip was eligible for quick-turnaround comparison.
    pub eligible: bool,
    /// Winning strategy (or normal Shift strategy when ineligible).
    pub strategy: Strategy,
    /// Turnaround geometry, or `None` for one-way / near-home trips.
    pub shape: Option<TurnaroundShape>,
    /// Winning certified plan (`None` when ineligible).
    pub plan: Option<CertifiedPlan>,
    /// Certified Shift candidate plan (`None` when ineligible or failed).
    pub shift_plan: Option<CertifiedPlan>,
    /// Certified Home-Anchor candidate plan (`None` when ineligible or failed).
    pub anchor_plan: Option<CertifiedPlan>,
    /// Integrated misalignment total `M_shift` (rad·h).
    pub shift_misalignment_total: Option<f64>,
    /// Integrated misalignment total `M_anchor` (rad·h).
    pub anchor_misalignment_total: Option<f64>,
}

impl QuickTurnaroundEvaluation {
    /// Returns `M_anchor / M_shift`, or `None` when ineligible or `m_shift == 0.0`
    /// or either value is non-finite.
    #[must_use]
    pub fn anchor_to_shift_ratio(&self) -> Option<f64> {
        let shift = self.shift_misalignment_total?;
        let anchor = self.anchor_misalignment_total?;
        if !shift.is_finite() || !anchor.is_finite() || shift == 0.0 {
            return None;
        }
        Some(anchor / shift)
    }
}

/// Selects whether Home-Anchor wins (`true`) over Shift (`false`).
///
/// Enforces strict `< 0.85 * m_shift` inequality and fails closed on non-finite inputs.
///
/// # Errors
///
/// Returns [`EngineError::InvalidArgument`] if `m_shift` or `m_anchor` is non-finite.
pub fn select_quick_turnaround_winner(
    m_shift: f64,
    m_anchor: f64,
    override_opt: Option<QuickTurnaroundOverride>,
) -> Result<bool, EngineError> {
    if !m_shift.is_finite() || !m_anchor.is_finite() {
        return Err(EngineError::InvalidArgument);
    }
    match override_opt.unwrap_or(QuickTurnaroundOverride::Auto) {
        QuickTurnaroundOverride::ForceAnchor => Ok(true),
        QuickTurnaroundOverride::ForceShift => Ok(false),
        QuickTurnaroundOverride::Auto => {
            Ok(m_anchor < QUICK_TURNAROUND_ANCHOR_RATIO_THRESHOLD * m_shift)
        }
    }
}

/// Computes integrated misalignment total (rad·h) over the trip's checkpoints.
///
/// `HomeAnchor` plans are scored against target delta `0.0` (maintaining home phase);
/// shift plans are scored against the shortest-path destination phase delta.
#[must_use]
pub fn integrated_misalignment_total(plan: &PlanResult, input: &SolverInput) -> f64 {
    if plan.checkpoints.is_empty() {
        return 0.0;
    }
    let home_offset_min = input.legs.first().map_or(0, |l| l.dep_tz_offset_min);
    let dest_offset_min = input
        .legs
        .last()
        .map_or(home_offset_min, |l| l.arr_tz_offset_min);
    let target_delta = if plan.strategy == Strategy::QuickTurnaroundAnchor {
        0.0
    } else {
        shortest_shift_delta_phi(home_offset_min, dest_offset_min)
    };

    let mut total = 0.0;
    let first_ts = plan.checkpoints.first().map_or(0, |c| c.timestamp_utc_ms);
    let max_window_ms: i64 = 7 * 24 * 3_600_000;
    for (idx, cp) in plan.checkpoints.iter().enumerate() {
        if cp.timestamp_utc_ms.saturating_sub(first_ts) > max_window_ms {
            break;
        }
        let dt_h = plan
            .checkpoints
            .get(idx.saturating_add(1))
            .map_or(0.25, |next_cp| {
                let diff_ms = next_cp.timestamp_utc_ms.saturating_sub(cp.timestamp_utc_ms);
                if diff_ms > 0 {
                    #[allow(clippy::as_conversions, clippy::cast_precision_loss)]
                    let h = (diff_ms as f64) / 3_600_000.0;
                    h.min(1.0)
                } else {
                    0.25
                }
            });
        let phi = cp.state.phase_rad();
        let err = wrapped_diff_rad(phi, target_delta).abs();
        let sleepiness = QUICK_TURNAROUND_LAMBDA * cp.state.s.clamp(0.0, 1.0);
        total += (err + sleepiness) * dt_h;
    }
    total
}

/// Runs the quick-turnaround dual simulation when eligible.
///
/// # Errors
///
/// Returns [`EngineError`] if both Shift and Home-Anchor solves fail or produce
/// non-finite misalignment totals.
pub fn compare_quick_turnaround(
    input: &SolverInput,
    override_opt: Option<QuickTurnaroundOverride>,
) -> Result<QuickTurnaroundEvaluation, EngineError> {
    let shape = describe_turnaround(&input.legs);
    let home_offset_min = input.legs.first().map_or(0, |l| l.dep_tz_offset_min);
    let delta_phi = shape.as_ref().map_or_else(
        || {
            let last_offset = input
                .legs
                .last()
                .map_or(home_offset_min, |l| l.arr_tz_offset_min);
            shortest_shift_delta_phi(home_offset_min, last_offset)
        },
        |s| s.destination_delta_phi,
    );
    let shift_strategy = shift_strategy_for_delta_phi(delta_phi);

    if !is_quick_turnaround_candidate(&input.legs) {
        return Ok(QuickTurnaroundEvaluation {
            eligible: false,
            strategy: shift_strategy,
            shape,
            plan: None,
            shift_plan: None,
            anchor_plan: None,
            shift_misalignment_total: None,
            anchor_misalignment_total: None,
        });
    }

    let solver = HierarchicalCircadianSolver;
    let shift_res = solver.solve(input, Some(SolverTargetMode::ShiftExcursion));
    let anchor_res = solver.solve(input, Some(SolverTargetMode::HomeAnchor));
    resolve_dual_results(
        input,
        shift_res,
        anchor_res,
        shift_strategy,
        shape,
        override_opt,
    )
}

/// Resolves the dual Shift/Anchor solver results into a [`QuickTurnaroundEvaluation`].
fn resolve_dual_results(
    input: &SolverInput,
    shift_res: Result<CertifiedPlan, EngineError>,
    anchor_res: Result<CertifiedPlan, EngineError>,
    shift_strategy: Strategy,
    shape: Option<TurnaroundShape>,
    override_opt: Option<QuickTurnaroundOverride>,
) -> Result<QuickTurnaroundEvaluation, EngineError> {
    match (shift_res, anchor_res) {
        (Ok(shift_raw), Ok(anchor_raw)) => resolve_dual_plans(
            input,
            shift_raw,
            anchor_raw,
            shift_strategy,
            shape,
            override_opt,
        ),
        (Ok(shift_raw), Err(_)) => resolve_shift_only(input, shift_raw, shift_strategy, shape),
        (Err(_), Ok(anchor_raw)) => resolve_anchor_only(input, anchor_raw, shape),
        (Err(e), Err(_)) => Err(e),
    }
}

/// Resolves the case where both the Shift and Home-Anchor solves succeeded.
///
/// Re-certifies both plans, scores them, and keeps the winner selected by
/// [`select_quick_turnaround_winner`] while exposing both candidates.
fn resolve_dual_plans(
    input: &SolverInput,
    shift_raw: CertifiedPlan,
    anchor_raw: CertifiedPlan,
    shift_strategy: Strategy,
    shape: Option<TurnaroundShape>,
    override_opt: Option<QuickTurnaroundOverride>,
) -> Result<QuickTurnaroundEvaluation, EngineError> {
    let shift_plan = relabel_recertified(
        shift_raw,
        shift_strategy,
        input,
        SolverTargetMode::ShiftExcursion,
    )?;
    let anchor_plan = relabel_recertified(
        anchor_raw,
        Strategy::QuickTurnaroundAnchor,
        input,
        SolverTargetMode::HomeAnchor,
    )?;
    let m_shift = integrated_misalignment_total(shift_plan.as_plan(), input);
    let m_anchor = integrated_misalignment_total(anchor_plan.as_plan(), input);
    let eff_override = override_opt.or(Some(input.quick_turnaround_override));
    let anchor_wins = select_quick_turnaround_winner(m_shift, m_anchor, eff_override)?;
    let (strategy, winner) = if anchor_wins {
        (Strategy::QuickTurnaroundAnchor, anchor_plan.clone())
    } else {
        (shift_strategy, shift_plan.clone())
    };
    Ok(QuickTurnaroundEvaluation {
        eligible: true,
        strategy,
        shape,
        plan: Some(winner),
        shift_plan: Some(shift_plan),
        anchor_plan: Some(anchor_plan),
        shift_misalignment_total: Some(m_shift),
        anchor_misalignment_total: Some(m_anchor),
    })
}

/// Resolves the case where only the Shift solve succeeded.
fn resolve_shift_only(
    input: &SolverInput,
    shift_raw: CertifiedPlan,
    shift_strategy: Strategy,
    shape: Option<TurnaroundShape>,
) -> Result<QuickTurnaroundEvaluation, EngineError> {
    let plan = relabel_recertified(
        shift_raw,
        shift_strategy,
        input,
        SolverTargetMode::ShiftExcursion,
    )?;
    Ok(single_compatible_evaluation(
        plan,
        shift_strategy,
        shape,
        input,
        true,
    ))
}

/// Resolves the case where only the Home-Anchor solve succeeded.
fn resolve_anchor_only(
    input: &SolverInput,
    anchor_raw: CertifiedPlan,
    shape: Option<TurnaroundShape>,
) -> Result<QuickTurnaroundEvaluation, EngineError> {
    let plan = relabel_recertified(
        anchor_raw,
        Strategy::QuickTurnaroundAnchor,
        input,
        SolverTargetMode::HomeAnchor,
    )?;
    Ok(single_compatible_evaluation(
        plan,
        Strategy::QuickTurnaroundAnchor,
        shape,
        input,
        false,
    ))
}

/// Relabels `plan`'s strategy and re-validates it under `mode`.
///
/// Relabelling changes the plan's strategy without touching its blocks or
/// checkpoints, so the plan is run through [`validate_plan_result`] again before
/// it is exposed as a [`CertifiedPlan`]. A validation failure is returned as an
/// [`EngineError`] rather than shipping an uncertified plan.
fn relabel_recertified(
    plan: CertifiedPlan,
    strategy: Strategy,
    input: &SolverInput,
    mode: SolverTargetMode,
) -> Result<CertifiedPlan, EngineError> {
    let relabelled = plan.relabel_strategy(strategy);
    validate_plan_result(relabelled.as_plan().clone(), input, Some(mode))
}

/// Fallback evaluation when only one of the two branches succeeded.
fn single_compatible_evaluation(
    plan: CertifiedPlan,
    strategy: Strategy,
    shape: Option<TurnaroundShape>,
    input: &SolverInput,
    is_shift: bool,
) -> QuickTurnaroundEvaluation {
    let cost = integrated_misalignment_total(plan.as_plan(), input);
    QuickTurnaroundEvaluation {
        eligible: true,
        strategy,
        shape,
        plan: Some(plan.clone()),
        shift_plan: if is_shift { Some(plan.clone()) } else { None },
        anchor_plan: if is_shift { None } else { Some(plan) },
        shift_misalignment_total: if is_shift { Some(cost) } else { None },
        anchor_misalignment_total: if is_shift { None } else { Some(cost) },
    }
}

#[cfg(test)]
mod tests {
    //! Unit tests for re-certification after relabelling.

    #![allow(clippy::expect_used)]

    use std::collections::BTreeMap;

    use ce_types::{
        AirportLocation, FlightLegUtc, ProfileSnapshot, ProfileSnapshotInput, SolverWeights,
    };

    use super::*;

    /// Base timestamp: 2026-06-01T00:00:00Z in epoch ms.
    const BASE_MS: i64 = 1_780_272_000_000;
    /// One hour in ms.
    const HOUR_MS: i64 = 3_600_000;
    /// One day in ms.
    const DAY_MS: i64 = 24 * HOUR_MS;

    /// Round trip LHR -> JFK -> LHR with a non-zero destination delta.
    fn round_trip_input() -> SolverInput {
        let mut airports = BTreeMap::new();
        airports.insert(
            "LHR".to_owned(),
            AirportLocation {
                lat: 51.47,
                lon: -0.4543,
                elevation_m: Some(25.0),
            },
        );
        airports.insert(
            "JFK".to_owned(),
            AirportLocation {
                lat: 40.6413,
                lon: -73.7781,
                elevation_m: Some(4.0),
            },
        );
        SolverInput {
            profile: ProfileSnapshot::new(ProfileSnapshotInput::default()).expect("valid profile"),
            legs: vec![
                FlightLegUtc {
                    origin_iata: "LHR".to_owned(),
                    dest_iata: "JFK".to_owned(),
                    dep_utc_ms: BASE_MS + 3 * DAY_MS + 10 * HOUR_MS,
                    arr_utc_ms: BASE_MS + 3 * DAY_MS + 18 * HOUR_MS,
                    dep_tz_offset_min: 60,
                    arr_tz_offset_min: -240,
                    tzdata_version: "2026a".to_owned(),
                },
                FlightLegUtc {
                    origin_iata: "JFK".to_owned(),
                    dest_iata: "LHR".to_owned(),
                    dep_utc_ms: BASE_MS + 5 * DAY_MS + 10 * HOUR_MS,
                    arr_utc_ms: BASE_MS + 5 * DAY_MS + 17 * HOUR_MS,
                    dep_tz_offset_min: -240,
                    arr_tz_offset_min: 60,
                    tzdata_version: "2026a".to_owned(),
                },
            ],
            now_utc_ms: BASE_MS,
            replan_from_now: false,
            airport_locations: airports,
            weights: SolverWeights::default(),
            pre_travel_days: 1,
            prior_plan: None,
            target_mode: SolverTargetMode::FinalDestination,
            quick_turnaround_override: QuickTurnaroundOverride::Auto,
            compliance_confirmed: false,
        }
    }

    /// A plan relabelled for a different mode than the one it was solved under
    /// must be rejected, not silently shipped.
    #[test]
    fn relabel_recertified_rejects_a_mode_mismatch() {
        let input = round_trip_input();
        let anchor = HierarchicalCircadianSolver
            .solve(&input, Some(SolverTargetMode::HomeAnchor))
            .expect("anchor solve succeeds");
        assert!(
            relabel_recertified(
                anchor,
                Strategy::QuickTurnaroundAnchor,
                &input,
                SolverTargetMode::ShiftExcursion,
            )
            .is_err(),
            "a HomeAnchor plan must not re-certify as a ShiftExcursion plan"
        );
    }

    /// Re-certification under the original mode accepts the plan and returns the
    /// relabelled strategy.
    #[test]
    fn relabel_recertified_returns_the_new_strategy_when_the_mode_matches() {
        let input = round_trip_input();
        let shift = HierarchicalCircadianSolver
            .solve(&input, Some(SolverTargetMode::ShiftExcursion))
            .expect("shift solve succeeds");
        assert_eq!(shift.as_plan().strategy, Strategy::ShiftDelay);
        let recertified = relabel_recertified(
            shift,
            Strategy::ShiftAdvance,
            &input,
            SolverTargetMode::ShiftExcursion,
        )
        .expect("matching mode re-certifies");
        assert_eq!(recertified.as_plan().strategy, Strategy::ShiftAdvance);
    }
}
