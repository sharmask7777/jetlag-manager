//! Hierarchical circadian solver returning [`ce_verify::CertifiedPlan`].

use ce_core::clinical_gates::evaluate_clinical_gates;
use ce_core::trip_segments::shift_strategy_for_delta_phi;
use ce_types::{EngineError, EngineState, PlanResult, SolverInput, SolverTargetMode, Strategy};
use ce_verify::{CertifiedPlan, validate_plan_result};

use crate::beam::{BeamSearchOutput, run_beam_search};
use crate::frozen::{extract_frozen_prefix, merge_with_frozen};
use crate::post_pass::{PostPassInput, build_post_pass_blocks, smooth_primary_actions};
use crate::stage0::{Stage0Context, build_stage0_context};

/// Hierarchical circadian solver that runs Stage 0 masking, beam search,
/// post-pass overlay layering, and formal plan certification.
#[derive(Debug, Clone, Copy, Default)]
pub struct HierarchicalCircadianSolver;

/// Internal trace artifacts captured during a single hierarchical solve.
#[derive(Debug, Clone)]
pub struct HierarchicalTraceData {
    /// Initial oscillator/sleep state at the start of the solve.
    pub spin_up_state: EngineState,
    /// Stage 0 context.
    pub stage0: Stage0Context,
    /// Beam search output.
    pub beam: BeamSearchOutput,
}

impl HierarchicalCircadianSolver {
    /// Solves `input` and returns a [`CertifiedPlan`].
    ///
    /// # Errors
    ///
    /// Returns [`EngineError`] if input validation, beam search, or plan certification fails.
    pub fn solve(
        &self,
        input: &SolverInput,
        override_mode: Option<SolverTargetMode>,
        compliance_confirmed: bool,
    ) -> Result<CertifiedPlan, EngineError> {
        let (certified, _) = self.solve_with_trace(input, override_mode, compliance_confirmed)?;
        Ok(certified)
    }

    /// Alias for [`Self::solve`].
    ///
    /// # Errors
    ///
    /// Returns [`EngineError`] if input validation, beam search, or plan certification fails.
    pub fn try_solve(
        &self,
        input: &SolverInput,
        override_mode: Option<SolverTargetMode>,
        compliance_confirmed: bool,
    ) -> Result<CertifiedPlan, EngineError> {
        self.solve(input, override_mode, compliance_confirmed)
    }

    /// Solves `input` and returns both [`CertifiedPlan`] and [`HierarchicalTraceData`].
    ///
    /// # Errors
    ///
    /// Returns [`EngineError`] if input validation, beam search, or plan certification fails.
    pub fn solve_with_trace(
        &self,
        input: &SolverInput,
        override_mode: Option<SolverTargetMode>,
        compliance_confirmed: bool,
    ) -> Result<(CertifiedPlan, HierarchicalTraceData), EngineError> {
        let mode = override_mode.unwrap_or(input.target_mode);
        let _ = compliance_confirmed;
        let clinical_gates = evaluate_clinical_gates(&input.profile);
        let stage0 = build_stage0_context(input, mode)?;
        let frozen = extract_frozen_prefix(input, stage0.horizon_start_ms);

        let spin_up_state = frozen.initial_state.unwrap_or_else(default_spin_up_state);

        // Bounded convergence retries: `[false, true]` capped at 2.
        let mut last_err = None;
        for _relax in [false, true] {
            match run_beam_search(input, &stage0, spin_up_state, &clinical_gates) {
                Ok(beam) => {
                    let certified = certify_beam_output(
                        beam.clone(),
                        input,
                        mode,
                        &stage0,
                        &frozen,
                        &clinical_gates,
                    )?;
                    let trace = HierarchicalTraceData {
                        spin_up_state,
                        stage0,
                        beam,
                    };
                    return Ok((certified, trace));
                }
                Err(err) => {
                    last_err = Some(err);
                }
            }
        }

        Err(last_err.unwrap_or(EngineError::InvalidArgument))
    }
}

/// Smooths primary actions, builds post-pass overlays, merges any frozen prefix,
/// and validates the final [`PlanResult`].
fn certify_beam_output(
    beam: BeamSearchOutput,
    input: &SolverInput,
    mode: SolverTargetMode,
    stage0: &Stage0Context,
    frozen: &crate::frozen::FrozenPrefix,
    clinical_gates: &ce_core::clinical_gates::ClinicalGateResult,
) -> Result<CertifiedPlan, EngineError> {
    let smoothed_actions = smooth_primary_actions(
        &beam.actions,
        &stage0.masks,
        &stage0.sleep_opportunities,
        &stage0.business_hours_exclusion,
        stage0.sleep_budget,
    );
    let solved_blocks = build_post_pass_blocks(&PostPassInput {
        actions: &smoothed_actions,
        slot_starts_ms: &stage0.slot_starts_ms,
        sleep_pressures: &beam.sleep_pressures,
        context_envs: &stage0.masks,
        solar_elevations_deg: &stage0.solar_elevations_deg,
        business_hours_exclusion: &stage0.business_hours_exclusion,
        melatonin_placements: &beam.melatonin_placements,
        profile: &input.profile,
        clinical_gates,
    });
    let blocks = if frozen.blocks.is_empty() {
        solved_blocks
    } else {
        merge_with_frozen(frozen, solved_blocks)
    };
    let plan = PlanResult {
        strategy: strategy_for_mode(mode, stage0.delta_phi),
        blocks,
        checkpoints: beam.checkpoints,
        clinical_warnings: clinical_gates.warnings.clone(),
        requested_horizon_start_utc_ms: Some(stage0.horizon_start_ms),
        solved_delta_phi_rad: Some(stage0.delta_phi),
    };
    if frozen.blocks.is_empty() {
        validate_plan_result(plan, input, Some(mode))
    } else {
        let mut full_input = input.clone();
        full_input.replan_from_now = false;
        if let Some(first_frozen) = frozen.blocks.first() {
            full_input.now_utc_ms = first_frozen.start_utc_ms;
        }
        validate_plan_result(plan, &full_input, Some(mode))
    }
}

/// Default habitual baseline spin-up state.
#[must_use]
const fn default_spin_up_state() -> EngineState {
    EngineState {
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
    }
}

/// Maps `(mode, delta_phi)` to the corresponding [`Strategy`].
#[must_use]
fn strategy_for_mode(mode: SolverTargetMode, delta_phi: f64) -> Strategy {
    match mode {
        SolverTargetMode::HomeAnchor => Strategy::QuickTurnaroundAnchor,
        SolverTargetMode::FinalDestination | SolverTargetMode::ShiftExcursion => {
            shift_strategy_for_delta_phi(delta_phi)
        }
    }
}
