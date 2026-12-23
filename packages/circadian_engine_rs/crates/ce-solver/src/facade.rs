//! Whole-trip solver facade, segment slicing, and Layer 2 diagnostic trace.

use ce_core::trip_segments::{
    TripSegment, describe_turnaround, is_quick_turnaround_candidate, split_trip_segments,
};
use ce_types::{
    ActionBlock, ActionType, EngineError, EngineState, PlanResult, SolverInput, SolverTargetMode,
    StateCheckpoint,
};
use ce_verify::{CertifiedPlan, validate_plan_result};

use crate::hierarchical::{HierarchicalCircadianSolver, HierarchicalTraceData};
use crate::quick_turnaround::{QuickTurnaroundEvaluation, compare_quick_turnaround};
use crate::stage0::floor_to_slot;

/// One segment's slice of a whole-trip [`CertifiedPlan`].
#[derive(Debug, Clone, PartialEq)]
pub struct SegmentPlan {
    /// Trip segment metadata.
    pub segment: TripSegment,
    /// Re-validated slice for this segment, or `None` when the slice cannot be
    /// certified as a standalone plan.
    ///
    /// A slice is a filtered subset of the whole-trip plan, so it only covers
    /// part of the trip. [`validate_plan_result`] requires the primary blocks to
    /// tile the input's full horizon, so a mid-trip slice can never validate
    /// (horizon mismatch); such slices are filtered out here rather than
    /// exposed as shippable plans. Only a slice covering the whole horizon (a
    /// single-segment trip) is certified.
    pub plan: Option<CertifiedPlan>,
}

/// Whole-trip result: per-segment slices plus the stitched [`CertifiedPlan`].
#[derive(Debug, Clone, PartialEq)]
pub struct SegmentedPlanResult {
    /// Per-segment slices tiling the horizon.
    pub segments: Vec<SegmentPlan>,
    /// Whole-trip certified plan.
    pub stitched_plan: CertifiedPlan,
    /// Quick-turnaround comparator outcome when eligible, else `None`.
    pub quick_turnaround_evaluation: Option<QuickTurnaroundEvaluation>,
}

/// Layer 2 diagnostic trace emitted by [`solve_trip_with_trace`].
#[derive(Debug, Clone, serde::Serialize)]
pub struct SolveTrace {
    /// Initial spin-up state.
    pub spin_up_state: EngineState,
    /// Per-slot start timestamps (UTC ms).
    pub slot_starts_ms: Vec<i64>,
    /// Per-slot target phase (radians).
    pub target_phis: Vec<f64>,
    /// Per-slot primary actions chosen by beam search.
    pub actions: Vec<ActionType>,
    /// Per-slot cumulative beam cost.
    pub slot_costs: Vec<f64>,
    /// Total number of blocks after post-pass.
    pub post_pass_block_count: usize,
    /// Quick-turnaround evaluation if run.
    #[serde(skip_serializing)]
    pub quick_turnaround_evaluation: Option<QuickTurnaroundEvaluation>,
}

/// Solves a whole trip and slices the resulting [`CertifiedPlan`] into segments.
///
/// # Errors
///
/// Returns [`EngineError`] if input validation, solving, or certification fails.
pub fn solve_trip(input: &SolverInput) -> Result<SegmentedPlanResult, EngineError> {
    let (result, _) = solve_trip_with_trace(input)?;
    Ok(result)
}

/// Solves a whole trip and returns both [`SegmentedPlanResult`] and [`SolveTrace`].
///
/// # Errors
///
/// Returns [`EngineError`] if input validation, solving, or certification fails.
pub fn solve_trip_with_trace(
    input: &SolverInput,
) -> Result<(SegmentedPlanResult, SolveTrace), EngineError> {
    let evaluation = maybe_evaluate(input)?;
    let solver = HierarchicalCircadianSolver;

    let (whole, trace_data): (CertifiedPlan, Option<HierarchicalTraceData>) =
        if let Some(eval) = evaluation.as_ref() {
            if let Some(winner) = eval.plan.as_ref() {
                (winner.clone(), None)
            } else {
                let (plan, td) = solve_whole_trip_with_trace(solver, input)?;
                (plan, Some(td))
            }
        } else {
            let (plan, td) = solve_whole_trip_with_trace(solver, input)?;
            (plan, Some(td))
        };

    let segmented = slice_segments(input, whole, evaluation.clone())?;
    let trace = build_trace(
        trace_data.as_ref(),
        segmented.stitched_plan.as_plan().blocks.len(),
        evaluation,
    );
    Ok((segmented, trace))
}

/// Runs the quick-turnaround comparator when eligible.
fn maybe_evaluate(input: &SolverInput) -> Result<Option<QuickTurnaroundEvaluation>, EngineError> {
    if input.target_mode != SolverTargetMode::FinalDestination {
        return Ok(None);
    }
    if !is_quick_turnaround_candidate(&input.legs) {
        return Ok(None);
    }
    compare_quick_turnaround(input, None).map(Some)
}

/// Solves the whole trip when no quick-turnaround winner was already selected.
fn solve_whole_trip_with_trace(
    solver: HierarchicalCircadianSolver,
    input: &SolverInput,
) -> Result<(CertifiedPlan, HierarchicalTraceData), EngineError> {
    if input.target_mode != SolverTargetMode::FinalDestination {
        return solver.solve_with_trace(input, None, false);
    }
    if describe_turnaround(&input.legs).is_some() {
        return solver.solve_with_trace(input, Some(SolverTargetMode::ShiftExcursion), false);
    }
    solver.solve_with_trace(input, None, false)
}

/// Computes monotonic segment boundary timestamps covering `[horizon_start_ms, horizon_end_ms]`.
fn compute_segment_boundaries(
    trip_segments: &[TripSegment],
    primaries: &[&ActionBlock],
    horizon_start_ms: i64,
    horizon_end_ms: i64,
) -> Vec<i64> {
    let mut boundaries = Vec::with_capacity(trip_segments.len().saturating_add(1));
    boundaries.push(horizon_start_ms);
    let mut prev_boundary = horizon_start_ms;
    for seg in trip_segments.iter().skip(1) {
        let floored = floor_to_slot(seg.first_departure_ms());
        let snapped = primaries
            .iter()
            .find(|b| b.start_utc_ms >= floored && b.start_utc_ms >= prev_boundary)
            .map_or(floored, |b| b.start_utc_ms);
        let bounded = snapped.clamp(prev_boundary, horizon_end_ms);
        boundaries.push(bounded);
        prev_boundary = bounded;
    }
    boundaries.push(horizon_end_ms);
    boundaries
}

/// Slices `whole` (`&CertifiedPlan`) into per-segment [`SegmentPlan`]s.
///
/// Each derived slice is re-validated with [`validate_plan_result`]. Because the
/// validator's horizon is the whole trip, a mid-trip slice fails the primary
/// tiling horizon check by construction; those slices are filtered out
/// (`SegmentPlan::plan` is `None`) instead of being shipped uncertified. The
/// segment metadata is kept so callers still see every segment.
fn slice_segments(
    input: &SolverInput,
    whole: CertifiedPlan,
    evaluation: Option<QuickTurnaroundEvaluation>,
) -> Result<SegmentedPlanResult, EngineError> {
    let trip_segments = split_trip_segments(&input.legs)?;
    let plan_ref = whole.as_plan();

    let mut primaries: Vec<&ActionBlock> =
        plan_ref.blocks.iter().filter(|b| b.priority == 1).collect();
    primaries.sort_by(|a, b| {
        a.start_utc_ms
            .cmp(&b.start_utc_ms)
            .then_with(|| a.end_utc_ms.cmp(&b.end_utc_ms))
    });

    let horizon_start_ms = primaries.first().map_or(0, |b| b.start_utc_ms);
    let horizon_end_ms = primaries.last().map_or(horizon_start_ms, |b| b.end_utc_ms);
    let boundaries =
        compute_segment_boundaries(&trip_segments, &primaries, horizon_start_ms, horizon_end_ms);

    let mut segments = Vec::with_capacity(trip_segments.len());
    for (idx, seg) in trip_segments.into_iter().enumerate() {
        let seg_start = boundaries.get(idx).copied().unwrap_or(horizon_start_ms);
        let seg_end = boundaries
            .get(idx.saturating_add(1))
            .copied()
            .unwrap_or(horizon_end_ms);

        let blocks: Vec<ActionBlock> = plan_ref
            .blocks
            .iter()
            .filter(|b| b.start_utc_ms >= seg_start && b.start_utc_ms < seg_end)
            .cloned()
            .collect();
        let checkpoints: Vec<StateCheckpoint> = plan_ref
            .checkpoints
            .iter()
            .filter(|cp| {
                let ge_start = if idx == 0 {
                    cp.timestamp_utc_ms >= seg_start
                } else {
                    cp.timestamp_utc_ms > seg_start
                };
                ge_start && cp.timestamp_utc_ms <= seg_end
            })
            .cloned()
            .collect();

        let slice = PlanResult {
            strategy: plan_ref.strategy,
            blocks,
            checkpoints,
            clinical_warnings: plan_ref.clinical_warnings.clone(),
            requested_horizon_start_utc_ms: plan_ref.requested_horizon_start_utc_ms,
            solved_delta_phi_rad: plan_ref.solved_delta_phi_rad,
        };

        // Re-validate the slice; `None` lets the validator infer the mode from the
        // input and the slice's strategy. Only certified slices are shipped.
        let plan = validate_plan_result(slice, input, None).ok();
        segments.push(SegmentPlan { segment: seg, plan });
    }

    Ok(SegmentedPlanResult {
        segments,
        stitched_plan: whole,
        quick_turnaround_evaluation: evaluation,
    })
}

/// Builds a [`SolveTrace`] from optional [`HierarchicalTraceData`].
fn build_trace(
    trace_data: Option<&HierarchicalTraceData>,
    post_pass_block_count: usize,
    quick_turnaround_evaluation: Option<QuickTurnaroundEvaluation>,
) -> SolveTrace {
    match trace_data {
        Some(td) => SolveTrace {
            spin_up_state: td.spin_up_state,
            slot_starts_ms: td.stage0.slot_starts_ms.clone(),
            target_phis: td.stage0.target_phis.clone(),
            actions: td.beam.actions.clone(),
            slot_costs: td.beam.slot_costs.clone(),
            post_pass_block_count,
            quick_turnaround_evaluation,
        },
        None => SolveTrace {
            spin_up_state: EngineState {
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
            },
            slot_starts_ms: Vec::new(),
            target_phis: Vec::new(),
            actions: Vec::new(),
            slot_costs: Vec::new(),
            post_pass_block_count,
            quick_turnaround_evaluation,
        },
    }
}
