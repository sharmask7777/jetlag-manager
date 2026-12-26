//! Formally verified plan validator, `CertifiedPlan` newtype, and clinical invariants.

#![forbid(unsafe_code)]
#![allow(unexpected_cfgs)]

#[cfg(kani)]
mod kani_proofs;

use std::cmp::Ordering;

use ce_core::clinical_gates::{ClinicalGateResult, evaluate_clinical_gates};
use ce_core::context_mask::ContextMask;
use ce_core::sleep_caffeine::SleepCaffeine;
use ce_core::sleep_policy::{
    SleepBudget, is_in_sleep_opportunity, is_sleeping_action, sleep_budget_for_window,
    sleep_cap_violation,
};
use ce_core::trip_segments::{
    TurnaroundShape, cumulative_allowed_shift_h, describe_turnaround,
    is_quick_turnaround_candidate, shortest_shift_delta_phi,
};
use ce_types::{
    ActionBlock, ActionType, CaffeineMetabolism, ContextEnv, EngineError, NapTier, PlanResult,
    ProfileSnapshot, SolverInput, SolverTargetMode, StateCheckpoint, Strategy,
};

/// Milliseconds in one 15-minute solver slot.
const SLOT_MS: i64 = 15 * 60 * 1000;
/// Milliseconds in one hour.
const HOUR_MS: i64 = 60 * 60 * 1000;
/// Milliseconds in one 24-hour day.
const DAY_MS: i64 = 24 * HOUR_MS;
/// Step size in milliseconds for rolling caffeine dose expansion (2 hours).
const CAFFEINE_STEP_MS: i64 = 2 * HOUR_MS;
/// Days after final arrival until ramp completion.
const RAMP_COMPLETION_DAYS_AFTER_ARRIVAL: i64 = 5;
/// Hard safety floor for oscillator amplitude `r`.
const AMPLITUDE_FLOOR: f64 = 0.45;
/// Squared amplitude floor (`0.45 * 0.45`).
const AMPLITUDE_FLOOR_SQ: f64 = AMPLITUDE_FLOOR * AMPLITUDE_FLOOR;
/// Tolerance for floating-point caffeine cap comparisons (mg).
const CAFFEINE_CAP_EPSILON_MG: f64 = 1e-6;
/// Hours in one rolling caffeine cap window.
const DAY_H: f64 = 24.0;
/// Maximum permitted shift rate in hours per day.
const MAX_SHIFT_RATE_H_PER_DAY: f64 = 1.5;

/// A [`PlanResult`] that has passed [`validate_plan_result`].
///
/// The inner [`PlanResult`] is private and cannot be extracted by value;
/// callers may only inspect it via [`CertifiedPlan::as_plan`] or relabel its
/// strategy via [`CertifiedPlan::relabel_strategy`].
#[derive(Debug, Clone, PartialEq)]
pub struct CertifiedPlan(PlanResult);

impl CertifiedPlan {
    /// Returns a shared reference to the certified [`PlanResult`].
    #[must_use]
    pub const fn as_plan(&self) -> &PlanResult {
        &self.0
    }

    /// Relabels the strategy of this certified plan without invalidating its
    /// structural or clinical certification.
    #[must_use]
    pub const fn relabel_strategy(mut self, strategy: Strategy) -> Self {
        self.0.strategy = strategy;
        self
    }
}

/// Policy governing rolling 24-hour caffeine cap checks.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CaffeineCapPolicy {
    /// Fallback dose in milligrams when a block omits both `dose_mg_min` and `dose_mg_max`.
    pub fallback_dose_mg: f64,
    /// Whether zero-duration `CAFFEINE_OK` markers (`end_utc_ms <= start_utc_ms`) are counted.
    pub count_zero_duration_markers: bool,
}

/// A single expanded caffeine dose event.
#[derive(Debug, Clone, Copy, PartialEq)]
struct CaffeineDose {
    /// Timestamp in UTC epoch milliseconds.
    ms: i64,
    /// Dose in milligrams.
    mg: f64,
}

/// Target phase trajectory specification used during plan validation.
#[derive(Debug, Clone, Copy)]
struct TargetSpec {
    /// Shift start in UTC epoch milliseconds.
    shift_start_ms: i64,
    /// First departure in UTC epoch milliseconds.
    departure_ms: i64,
    /// Ramp completion timestamp in UTC epoch milliseconds.
    ramp_end_ms: i64,
    /// Total target phase shift in radians.
    delta_phi: f64,
    /// Target mode.
    mode: SolverTargetMode,
    /// Optional turnaround shape.
    turnaround: Option<TurnaroundShape>,
}

/// Context assembled for validating a [`PlanResult`] under a specific [`SolverTargetMode`].
struct PlanValidationContext<'a> {
    /// Solver input.
    input: &'a SolverInput,
    /// Effective horizon start in UTC epoch milliseconds.
    horizon_start_ms: i64,
    /// Effective horizon end in UTC epoch milliseconds.
    horizon_end_ms: i64,
    /// Sleep budget for the user's habitual sleep window.
    budget: SleepBudget,
    /// Target phase trajectory specification.
    target: TargetSpec,
    /// Home timezone offset in minutes.
    home_offset_min: i32,
}

impl<'a> PlanValidationContext<'a> {
    /// Builds a validation context for `input` and `mode`.
    fn from_input(
        input: &'a SolverInput,
        mode: SolverTargetMode,
        solved_delta_phi_rad: Option<f64>,
    ) -> Result<Self, EngineError> {
        let first_leg = input.legs.first().ok_or(EngineError::InvalidArgument)?;
        let last_leg = input.legs.last().ok_or(EngineError::InvalidArgument)?;
        let horizon_start_ms = effective_horizon_start_ms(input)?;
        let horizon_end_ms = effective_horizon_end_ms(input)?;
        let shift_start_ms = compute_shift_start_ms(
            first_leg.dep_utc_ms,
            input.pre_travel_days,
            input.profile.use_pre_travel,
            horizon_start_ms,
        )?;
        let ramp_ms = RAMP_COMPLETION_DAYS_AFTER_ARRIVAL
            .checked_mul(DAY_MS)
            .ok_or(EngineError::InvalidArgument)?;
        let ramp_end_ms = last_leg
            .arr_utc_ms
            .checked_add(ramp_ms)
            .ok_or(EngineError::InvalidArgument)?;
        let turnaround = describe_turnaround(&input.legs);
        let delta_phi = resolve_delta_phi(input, turnaround, mode, solved_delta_phi_rad)?;
        let budget =
            sleep_budget_for_window(input.profile.sleep_start_min, input.profile.sleep_end_min)?;
        Ok(Self {
            input,
            horizon_start_ms,
            horizon_end_ms,
            budget,
            target: TargetSpec {
                shift_start_ms,
                departure_ms: first_leg.dep_utc_ms,
                ramp_end_ms,
                delta_phi,
                mode,
                turnaround,
            },
            home_offset_min: first_leg.dep_tz_offset_min,
        })
    }

    /// Returns the target phase shift in hours at `t_ms`.
    fn delta_h_at(&self, t_ms: i64) -> f64 {
        target_delta_at(&self.target, t_ms) * 12.0 / core::f64::consts::PI
    }
}

/// Computes the effective phase-shift start timestamp in milliseconds.
fn compute_shift_start_ms(
    dep_utc_ms: i64,
    pre_travel_days: i32,
    use_pre_travel: bool,
    horizon_start_ms: i64,
) -> Result<i64, EngineError> {
    let pre_days = if use_pre_travel {
        i64::from(pre_travel_days)
    } else {
        0
    };
    let pre_ms = pre_days
        .checked_mul(DAY_MS)
        .ok_or(EngineError::InvalidArgument)?;
    let original_shift_start_ms = dep_utc_ms
        .checked_sub(pre_ms)
        .ok_or(EngineError::InvalidArgument)?;
    Ok(original_shift_start_ms.max(horizon_start_ms))
}

/// Resolves and verifies the target phase shift in radians for `mode`.
fn resolve_delta_phi(
    input: &SolverInput,
    turnaround: Option<TurnaroundShape>,
    mode: SolverTargetMode,
    solved_delta_phi_rad: Option<f64>,
) -> Result<f64, EngineError> {
    let expected = delta_phi_for_mode(input, turnaround, mode);
    if let Some(rad) = solved_delta_phi_rad {
        if !rad.is_finite() || (rad - expected).abs() > 1e-6 {
            return Err(EngineError::InvalidArgument);
        }
        return Ok(rad);
    }
    Ok(expected)
}

/// Checks that oscillator state `(x, xc)` satisfies the hard `0.45` amplitude floor.
///
/// Pure transcendental-free check: fails closed if `x`, `xc`, or `x * x + xc * xc`
/// is non-finite, or if `x * x + xc * xc < 0.45 * 0.45`.
///
/// # Errors
///
/// Returns [`EngineError::InvalidArgument`] if the amplitude is below `0.45` or non-finite.
pub fn validate_amplitude_floor(x: f64, xc: f64) -> Result<(), EngineError> {
    if !x.is_finite() || !xc.is_finite() {
        return Err(EngineError::InvalidArgument);
    }
    let sq = x * x + xc * xc;
    if !sq.is_finite() || sq < AMPLITUDE_FLOOR_SQ {
        return Err(EngineError::InvalidArgument);
    }
    Ok(())
}

/// Checks that a [`ActionBlock`] does not violate the melatonin clinical gate.
///
/// # Errors
///
/// Returns [`EngineError::InvalidArgument`] if `block.action_type` is
/// [`ActionType::Melatonin`] and `gates.effective_use_melatonin` is `false`.
pub fn validate_melatonin_gate(
    block: &ActionBlock,
    gates: &ClinicalGateResult,
) -> Result<(), EngineError> {
    if !gates.effective_use_melatonin && block.action_type == ActionType::Melatonin {
        return Err(EngineError::InvalidArgument);
    }
    Ok(())
}

/// Returns `true` if any rolling 24-hour window up to `boundary_ms` exceeds `cap_mg`.
///
/// Uses `checked_add`/`checked_sub` and `i128` for exact `24 h` (`86_400_000 ms`)
/// Stack-only 2-dose rolling `24 h` caffeine cap check (no heap allocations).
///
/// Fails closed returning `true` on any non-finite or negative dose/cap, or
/// timestamp overflow.
#[must_use]
pub fn rolling_two_doses_exceed_cap_core(
    t1_ms: i64,
    mg1: f64,
    t2_ms: i64,
    mg2: f64,
    cap_mg: f64,
) -> bool {
    if !cap_mg.is_finite()
        || cap_mg < 0.0
        || !mg1.is_finite()
        || mg1 < 0.0
        || !mg2.is_finite()
        || mg2 < 0.0
    {
        return true;
    }
    let (earlier_ms, earlier_dose, later_ms, later_dose) = if t1_ms <= t2_ms {
        (t1_ms, mg1, t2_ms, mg2)
    } else {
        (t2_ms, mg2, t1_ms, mg1)
    };
    let Some(cutoff_ms) = later_ms.checked_sub(DAY_MS) else {
        return true;
    };
    let total = if earlier_ms > cutoff_ms {
        earlier_dose + later_dose
    } else {
        later_dose
    };
    !total.is_finite() || total > cap_mg + 1e-9
}

/// Returns `true` iff a `dose_mg` dose taken at `at_h` keeps the rolling
/// 24-hour caffeine total within `cap_mg`.
///
/// `prior` holds `(at_h, mg)` pairs of earlier doses; only those strictly less
/// than 24 h before `at_h` count toward the window, and the window total
/// including `dose_mg` must be `<= cap_mg + CAFFEINE_CAP_EPSILON_MG`.
///
/// Fails closed returning `false` on any non-finite or negative time, dose, or
/// cap. Each in-window prior dose is checked with
/// [`rolling_two_doses_exceed_cap_core`] against the running window total, so
/// the solver shares the validator's proven pairwise rule.
#[must_use]
pub fn caffeine_dose_within_cap(
    at_h: f64,
    prior: &[(f64, f64)],
    dose_mg: f64,
    cap_mg: f64,
) -> bool {
    if !caffeine_inputs_in_range(at_h, dose_mg, cap_mg) {
        return false;
    }
    let mut window_total_mg = dose_mg;
    for &(prior_h, prior_mg) in prior {
        if !prior_dose_in_range(prior_h, prior_mg) {
            return false;
        }
        if at_h - prior_h >= DAY_H {
            continue;
        }
        // The prior is in the window by the check above, so the proven pairwise
        // rule can compare the running total against it at one shared instant.
        // The cap carries the documented epsilon, so this early exit is never
        // stricter than the exact window-total check below.
        if prior_pairwise_cap_exceeded(window_total_mg, prior_mg, cap_mg) {
            return false;
        }
        window_total_mg += prior_mg;
    }
    window_total_mg.is_finite() && window_total_mg <= cap_mg + CAFFEINE_CAP_EPSILON_MG
}

/// Returns `true` when the time, dose and cap inputs are finite and non-negative.
#[must_use]
fn caffeine_inputs_in_range(at_h: f64, dose_mg: f64, cap_mg: f64) -> bool {
    at_h.is_finite()
        && at_h >= 0.0
        && dose_mg.is_finite()
        && dose_mg >= 0.0
        && cap_mg.is_finite()
        && cap_mg >= 0.0
}

/// Returns `true` when a prior `(at_h, mg)` dose is finite and non-negative.
#[must_use]
fn prior_dose_in_range(prior_h: f64, prior_mg: f64) -> bool {
    prior_h.is_finite() && prior_h >= 0.0 && prior_mg.is_finite() && prior_mg >= 0.0
}

/// Returns `true` if adding `prior_mg` to the running window total breaches `cap_mg`.
///
/// Applies the proven pairwise rule at one shared instant, with the cap carrying
/// the documented epsilon so the early exit is never stricter than the exact
/// window-total check.
#[must_use]
fn prior_pairwise_cap_exceeded(window_total_mg: f64, prior_mg: f64, cap_mg: f64) -> bool {
    rolling_two_doses_exceed_cap_core(
        0,
        window_total_mg,
        0,
        prior_mg,
        cap_mg + CAFFEINE_CAP_EPSILON_MG,
    )
}

/// boundary expiration. Fails closed returning `true` on any non-finite or negative
/// dose, cap, or running total, or on integer timestamp overflow.
#[must_use]
pub fn caffeine_rolling_cap_exceeded(
    blocks: &[ActionBlock],
    boundary_ms: i64,
    cap_mg: f64,
    policy: CaffeineCapPolicy,
) -> bool {
    if !cap_mg.is_finite()
        || cap_mg < 0.0
        || !policy.fallback_dose_mg.is_finite()
        || policy.fallback_dose_mg < 0.0
    {
        return true;
    }
    let mut doses = Vec::with_capacity(blocks.len());
    for block in blocks {
        if block.action_type == ActionType::CaffeineOk
            && block.priority == 2
            && !collect_caffeine_block_doses(&mut doses, block, boundary_ms, policy)
        {
            return true;
        }
    }
    sort_caffeine_doses_by_ms(&mut doses);
    rolling_doses_exceed_cap(&doses, cap_mg)
}

/// Sorts `doses` in-place by ascending timestamp `ms`.
fn sort_caffeine_doses_by_ms(doses: &mut [CaffeineDose]) {
    for i in 1..doses.len() {
        let mut j = i;
        while let Some(prev) = j.checked_sub(1) {
            let Some((a, b)) = doses.get(prev).zip(doses.get(j)) else {
                break;
            };
            if a.ms <= b.ms {
                break;
            }
            doses.swap(prev, j);
            j = prev;
        }
    }
}

/// Expands `block` into `out`, returning `false` if a fail-closed error occurs.
fn collect_caffeine_block_doses(
    out: &mut Vec<CaffeineDose>,
    block: &ActionBlock,
    boundary_ms: i64,
    policy: CaffeineCapPolicy,
) -> bool {
    if block.start_utc_ms >= boundary_ms {
        return true;
    }
    let mg = block
        .dose_mg_max
        .or(block.dose_mg_min)
        .unwrap_or(policy.fallback_dose_mg);
    if !mg.is_finite() || mg < 0.0 {
        return false;
    }
    if block.end_utc_ms <= block.start_utc_ms {
        if policy.count_zero_duration_markers {
            out.push(CaffeineDose {
                ms: block.start_utc_ms,
                mg,
            });
        }
        return true;
    }
    let end_ms = block.end_utc_ms.min(boundary_ms);
    let mut t = block.start_utc_ms;
    while t < end_ms {
        out.push(CaffeineDose { ms: t, mg });
        let Some(next_t) = t.checked_add(CAFFEINE_STEP_MS) else {
            return false;
        };
        t = next_t;
    }
    true
}

/// Checks whether sorted `doses` exceed `cap_mg` in any rolling 24-hour window.
fn rolling_doses_exceed_cap(sorted_doses: &[CaffeineDose], cap_mg: f64) -> bool {
    let mut active: Vec<CaffeineDose> = Vec::new();
    for &dose in sorted_doses {
        active.retain(|prior| {
            i128::from(dose.ms).saturating_sub(i128::from(prior.ms)) < i128::from(DAY_MS)
        });
        active.push(dose);
        let mut total = 0.0_f64;
        for d in &active {
            total += d.mg;
            if !total.is_finite() {
                return true;
            }
        }
        if total > cap_mg + CAFFEINE_CAP_EPSILON_MG {
            return true;
        }
    }
    false
}

/// Returns the clinical warning codes for `profile`.
///
/// When `include_unconditional_melatonin` is `false`, matches `clinical_gates.dart`
/// (emitting `"MELATONIN_CONTRAINDICATED"` only when `profile.use_melatonin` is `true`).
/// When `true`, matches `clinical_guard.dart` (emitting `"MELATONIN_CONTRAINDICATED"`
/// unconditionally when contraindicated or pregnant/nursing).
#[must_use]
pub fn current_profile_clinical_warning_codes(
    profile: &ProfileSnapshot,
    include_unconditional_melatonin: bool,
) -> Vec<&'static str> {
    let screen = &profile.clinical_screen;
    let pregnant_or_nursing =
        screen.pregnant_or_nursing || profile.caffeine_metabolism == CaffeineMetabolism::Pregnancy;
    let melatonin_contra = (screen.melatonin_contraindications || pregnant_or_nursing)
        && (include_unconditional_melatonin || profile.use_melatonin);
    let checks = [
        (!screen.light_perception, "NON_24_SPECIALIST_REFERRAL"),
        (screen.bipolar_history, "BIPOLAR_PHASE_ADVANCE_CAUTION"),
        (
            screen.retinal_disease || screen.photosensitizing_meds,
            "OCULAR_PHOTOSENSITIVITY_LUX_CAP",
        ),
        (melatonin_contra, "MELATONIN_CONTRAINDICATED"),
        (profile.age_years >= 60, "AGE_60_PLUS_CAUTION"),
    ];
    checks
        .into_iter()
        .filter_map(|(cond, code)| cond.then_some(code))
        .collect()
}

/// Validates `plan` against `input` and returns a [`CertifiedPlan`].
///
/// # Errors
///
/// Returns [`EngineError::InvalidArgument`] if any structural, tiling, sleep-cap,
/// amplitude-floor, overlay, or clinical invariant is violated.
pub fn validate_plan_result(
    plan: PlanResult,
    input: &SolverInput,
    override_mode: Option<SolverTargetMode>,
) -> Result<CertifiedPlan, EngineError> {
    let initial_mode = override_mode.unwrap_or(input.target_mode);
    match validate_plan_result_for_mode(&plan, input, initial_mode) {
        Ok(()) => Ok(CertifiedPlan(plan)),
        Err(err) => {
            if override_mode.is_some() {
                return Err(err);
            }
            let inferred = infer_validation_mode(input, &plan);
            if inferred != initial_mode
                && validate_plan_result_for_mode(&plan, input, inferred).is_ok()
            {
                return Ok(CertifiedPlan(plan));
            }
            Err(err)
        }
    }
}

/// Infers the fallback validation mode when `input.target_mode` is `FinalDestination`.
fn infer_validation_mode(input: &SolverInput, plan: &PlanResult) -> SolverTargetMode {
    if input.target_mode != SolverTargetMode::FinalDestination {
        return input.target_mode;
    }
    if describe_turnaround(&input.legs).is_none() {
        return SolverTargetMode::FinalDestination;
    }
    if plan.strategy == Strategy::QuickTurnaroundAnchor {
        if is_quick_turnaround_candidate(&input.legs) {
            SolverTargetMode::HomeAnchor
        } else {
            SolverTargetMode::FinalDestination
        }
    } else {
        SolverTargetMode::ShiftExcursion
    }
}

/// Validates `plan` against `input` under `mode`.
fn validate_plan_result_for_mode(
    plan: &PlanResult,
    input: &SolverInput,
    mode: SolverTargetMode,
) -> Result<(), EngineError> {
    let ctx = PlanValidationContext::from_input(input, mode, plan.solved_delta_phi_rad)?;
    validate_block_priorities(&plan.blocks)?;
    let mut primaries: Vec<&ActionBlock> = plan.blocks.iter().filter(|b| b.priority == 1).collect();
    primaries.sort_by_key(|b| b.start_utc_ms);
    let overlays: Vec<&ActionBlock> = plan.blocks.iter().filter(|b| b.priority == 2).collect();
    validate_primary_tiling(&primaries, &ctx)?;
    let slot_actions = collect_slot_actions(&primaries, &ctx)?;
    validate_sleep_caps(&slot_actions, &ctx)?;
    validate_nap_tiers(&primaries)?;
    validate_checkpoints(&plan.checkpoints)?;
    validate_overlays(&overlays, &slot_actions, &ctx, plan.strategy)?;
    let gates = evaluate_clinical_gates(&ctx.input.profile);
    validate_clinical_invariants(plan, ctx.input, &gates)
}

/// Validates each primary block and collects per-slot actions.
fn collect_slot_actions(
    primaries: &[&ActionBlock],
    ctx: &PlanValidationContext<'_>,
) -> Result<Vec<ActionType>, EngineError> {
    let mut slot_actions = Vec::new();
    for block in primaries {
        validate_primary_block(block, ctx, &mut slot_actions)?;
    }
    Ok(slot_actions)
}

/// Validates that checkpoints are non-empty, finite, and satisfy the amplitude floor.
fn validate_checkpoints(checkpoints: &[StateCheckpoint]) -> Result<(), EngineError> {
    if checkpoints.is_empty() {
        return Err(EngineError::InvalidArgument);
    }
    for cp in checkpoints {
        if !cp.state.n.is_finite() || !cp.state.s.is_finite() {
            return Err(EngineError::InvalidArgument);
        }
        validate_amplitude_floor(cp.state.x, cp.state.xc)?;
    }
    Ok(())
}

/// Validates that every block has priority `1` (primary) or `2` (overlay).
fn validate_block_priorities(blocks: &[ActionBlock]) -> Result<(), EngineError> {
    for block in blocks {
        if block.priority != 1 && block.priority != 2 {
            return Err(EngineError::InvalidArgument);
        }
    }
    Ok(())
}

/// Validates that primary blocks form a contiguous, 15-minute-aligned tiling of the horizon.
fn validate_primary_tiling(
    primaries: &[&ActionBlock],
    ctx: &PlanValidationContext<'_>,
) -> Result<(), EngineError> {
    if primaries.is_empty() {
        return Err(EngineError::InvalidArgument);
    }
    let mut cursor = ctx.horizon_start_ms;
    for block in primaries {
        if block.start_utc_ms != cursor {
            return Err(EngineError::InvalidArgument);
        }
        let duration_ms = block
            .end_utc_ms
            .checked_sub(block.start_utc_ms)
            .ok_or(EngineError::InvalidArgument)?;
        if duration_ms <= 0 || duration_ms % SLOT_MS != 0 {
            return Err(EngineError::InvalidArgument);
        }
        cursor = block.end_utc_ms;
    }
    if cursor != ctx.horizon_end_ms {
        return Err(EngineError::InvalidArgument);
    }
    Ok(())
}

/// Validates a single primary block and appends its per-slot [`ActionType`]s.
fn validate_primary_block(
    block: &ActionBlock,
    ctx: &PlanValidationContext<'_>,
    slot_actions: &mut Vec<ActionType>,
) -> Result<(), EngineError> {
    if !is_primary_action(block.action_type) {
        return Err(EngineError::InvalidArgument);
    }
    validate_primary_lux(block)?;
    let mut t = block.start_utc_ms;
    while t < block.end_utc_ms {
        validate_primary_slot(block, t, ctx)?;
        slot_actions.push(block.action_type);
        t = t.checked_add(SLOT_MS).ok_or(EngineError::InvalidArgument)?;
    }
    Ok(())
}

/// Validates target lux and absence of dose fields on a primary block.
const fn validate_primary_lux(block: &ActionBlock) -> Result<(), EngineError> {
    match (block.target_lux_min, block.target_lux_max) {
        (None, None) => {
            if is_wake_action(block.action_type) {
                return Err(EngineError::InvalidArgument);
            }
        }
        (Some(lux_min), Some(lux_max)) => {
            if lux_min < 0 || lux_max < 0 || lux_min > lux_max {
                return Err(EngineError::InvalidArgument);
            }
        }
        _ => return Err(EngineError::InvalidArgument),
    }
    if block.dose_mg_min.is_some() || block.dose_mg_max.is_some() {
        return Err(EngineError::InvalidArgument);
    }
    Ok(())
}

/// Validates a single 15-minute slot within a primary block.
fn validate_primary_slot(
    block: &ActionBlock,
    slot_start_ms: i64,
    ctx: &PlanValidationContext<'_>,
) -> Result<(), EngineError> {
    let env = expected_slot_env(ctx.input, slot_start_ms)?;
    if env != block.context_env {
        return Err(EngineError::InvalidArgument);
    }
    reject_anchor_business_sleep(block.action_type, slot_start_ms, ctx)?;
    if block.action_type == ActionType::Sleep {
        validate_sleep_slot(slot_start_ms, env, ctx)?;
    } else if block.action_type == ActionType::Nap && ContextMask::sleep_forbidden(env) {
        return Err(EngineError::InvalidArgument);
    }
    Ok(())
}

/// Rejects `SLEEP` or `NAP` during Home-Anchor destination business hours (09:00-18:00).
fn reject_anchor_business_sleep(
    action_type: ActionType,
    slot_start_ms: i64,
    ctx: &PlanValidationContext<'_>,
) -> Result<(), EngineError> {
    if action_type != ActionType::Sleep && action_type != ActionType::Nap {
        return Ok(());
    }
    if is_anchor_business_wake(&ctx.target, slot_start_ms) {
        return Err(EngineError::InvalidArgument);
    }
    Ok(())
}

/// Validates a `SLEEP` slot against forbidden contexts and sleep opportunity.
fn validate_sleep_slot(
    slot_start_ms: i64,
    env: ContextEnv,
    ctx: &PlanValidationContext<'_>,
) -> Result<(), EngineError> {
    if ContextMask::sleep_forbidden(env) {
        return Err(EngineError::InvalidArgument);
    }
    if env == ContextEnv::InFlight {
        return Ok(());
    }
    let slot_mid_ms = slot_start_ms
        .checked_add(SLOT_MS / 2)
        .ok_or(EngineError::InvalidArgument)?;
    let in_opportunity = is_in_sleep_opportunity(
        slot_mid_ms,
        ctx.home_offset_min,
        ctx.input.profile.sleep_start_min,
        ctx.budget.target_sleep_min,
        ctx.delta_h_at(slot_start_ms),
    );
    if !in_opportunity {
        return Err(EngineError::InvalidArgument);
    }
    Ok(())
}

/// Validates continuous and rolling 24-hour sleep caps.
fn validate_sleep_caps(
    slot_actions: &[ActionType],
    ctx: &PlanValidationContext<'_>,
) -> Result<(), EngineError> {
    if sleep_cap_violation(
        slot_actions,
        ctx.budget.max_continuous_sleep_slots,
        ctx.budget.max_rolling_24h_sleep_slots,
    )
    .is_some()
    {
        return Err(EngineError::InvalidArgument);
    }
    Ok(())
}

/// Returns whether `dur_ms` is a nap duration defined by [`NapTier::duration_slots`].
fn is_nap_duration(dur_ms: i64) -> bool {
    [NapTier::Power15Min, NapTier::Recovery75Min]
        .into_iter()
        .any(|tier| {
            i64::try_from(tier.duration_slots())
                .ok()
                .and_then(|slots| slots.checked_mul(SLOT_MS))
                == Some(dur_ms)
        })
}

/// Validates nap block durations (from [`NapTier::duration_slots`]) and absence of adjacent naps.
fn validate_nap_tiers(primaries: &[&ActionBlock]) -> Result<(), EngineError> {
    let mut prev_was_nap = false;
    for block in primaries {
        if block.action_type != ActionType::Nap {
            prev_was_nap = false;
            continue;
        }
        if prev_was_nap {
            return Err(EngineError::InvalidArgument);
        }
        let dur_ms = block
            .end_utc_ms
            .checked_sub(block.start_utc_ms)
            .ok_or(EngineError::InvalidArgument)?;
        if !is_nap_duration(dur_ms) {
            return Err(EngineError::InvalidArgument);
        }
        prev_was_nap = true;
    }
    Ok(())
}

/// Validates overlay blocks (type, horizon alignment, context, and wake/melatonin rules).
fn validate_overlays(
    overlays: &[&ActionBlock],
    slot_actions: &[ActionType],
    ctx: &PlanValidationContext<'_>,
    strategy: Strategy,
) -> Result<(), EngineError> {
    for block in overlays {
        if !is_overlay_action(block.action_type) {
            return Err(EngineError::InvalidArgument);
        }
        validate_overlay_placement(block, ctx)?;
        if block.action_type == ActionType::CaffeineOk
            || block.action_type == ActionType::PeakFatigue
        {
            validate_wake_overlay(block, slot_actions, ctx)?;
        }
    }
    let _ = strategy;
    Ok(())
}

/// Validates overlay alignment and duration span.
fn validate_overlay_span(
    block: &ActionBlock,
    ctx: &PlanValidationContext<'_>,
) -> Result<(), EngineError> {
    let start_ms = block.start_utc_ms;
    if start_ms < ctx.horizon_start_ms || start_ms >= ctx.horizon_end_ms {
        return Err(EngineError::InvalidArgument);
    }
    let offset = start_ms
        .checked_sub(ctx.horizon_start_ms)
        .ok_or(EngineError::InvalidArgument)?;
    if offset % SLOT_MS != 0 {
        return Err(EngineError::InvalidArgument);
    }
    if block.end_utc_ms < start_ms || block.end_utc_ms > ctx.horizon_end_ms {
        return Err(EngineError::InvalidArgument);
    }
    if block.end_utc_ms > start_ms {
        let dur_ms = block
            .end_utc_ms
            .checked_sub(start_ms)
            .ok_or(EngineError::InvalidArgument)?;
        if dur_ms % SLOT_MS != 0 {
            return Err(EngineError::InvalidArgument);
        }
    }
    Ok(())
}

/// Validates overlay action type against context-environment restrictions.
fn validate_overlay_context(
    block: &ActionBlock,
    expected_env: ContextEnv,
) -> Result<(), EngineError> {
    if expected_env != block.context_env {
        return Err(EngineError::InvalidArgument);
    }
    if block.action_type == ActionType::Melatonin && ContextMask::melatonin_forbidden(expected_env)
    {
        return Err(EngineError::InvalidArgument);
    }
    if block.action_type == ActionType::Nap {
        let dur_ms = block
            .end_utc_ms
            .checked_sub(block.start_utc_ms)
            .ok_or(EngineError::InvalidArgument)?;
        if !is_nap_duration(dur_ms) || ContextMask::sleep_forbidden(expected_env) {
            return Err(EngineError::InvalidArgument);
        }
    }
    Ok(())
}

/// Validates overlay alignment, span, and context environment.
fn validate_overlay_placement(
    block: &ActionBlock,
    ctx: &PlanValidationContext<'_>,
) -> Result<(), EngineError> {
    validate_overlay_span(block, ctx)?;
    let expected_env = expected_slot_env(ctx.input, block.start_utc_ms)?;
    validate_overlay_context(block, expected_env)
}

/// Validates that a wake overlay (`CAFFEINE_OK` or `PEAK_FATIGUE`) falls on wake slots.
fn validate_wake_overlay(
    block: &ActionBlock,
    slot_actions: &[ActionType],
    ctx: &PlanValidationContext<'_>,
) -> Result<(), EngineError> {
    let offset = block
        .start_utc_ms
        .checked_sub(ctx.horizon_start_ms)
        .ok_or(EngineError::InvalidArgument)?;
    let idx = usize::try_from(offset / SLOT_MS).map_err(|_| EngineError::InvalidArgument)?;
    let Some(&slot_action) = slot_actions.get(idx) else {
        return Err(EngineError::InvalidArgument);
    };
    if is_sleeping_action(slot_action) {
        return Err(EngineError::InvalidArgument);
    }
    Ok(())
}

/// Validates all clinical gate invariants across `plan.blocks`.
fn validate_clinical_invariants(
    plan: &PlanResult,
    input: &SolverInput,
    gates: &ClinicalGateResult,
) -> Result<(), EngineError> {
    let mut sorted: Vec<&ActionBlock> = plan.blocks.iter().collect();
    sorted.sort_by_key(|b| b.start_utc_ms);
    for block in &sorted {
        validate_block_clinical_gate(block, input, gates, &plan.checkpoints)?;
    }
    let fallback_dose = SleepCaffeine::recommended_dose_mg(input.profile.body_weight_kg)?;
    let policy = CaffeineCapPolicy {
        fallback_dose_mg: fallback_dose,
        count_zero_duration_markers: false,
    };
    if caffeine_rolling_cap_exceeded(&plan.blocks, i64::MAX, gates.daily_caffeine_cap_mg, policy) {
        return Err(EngineError::InvalidArgument);
    }
    Ok(())
}

/// Validates clinical gates for a single `ActionBlock`.
fn validate_block_clinical_gate(
    block: &ActionBlock,
    input: &SolverInput,
    gates: &ClinicalGateResult,
    checkpoints: &[StateCheckpoint],
) -> Result<(), EngineError> {
    validate_melatonin_gate(block, gates)?;
    if !input.profile.use_naps && block.action_type == ActionType::Nap {
        return Err(EngineError::InvalidArgument);
    }
    if !input.profile.use_caffeine
        && (block.action_type == ActionType::CaffeineOk
            || block.action_type == ActionType::CaffeineCutoff)
    {
        return Err(EngineError::InvalidArgument);
    }
    if block.action_type == ActionType::SeekLight {
        validate_seek_light_gates(block, gates, checkpoints)?;
    }
    Ok(())
}

/// Validates `SEEK_LIGHT` clinical gates (light perception, lux cap, bipolar advance zone).
fn validate_seek_light_gates(
    block: &ActionBlock,
    gates: &ClinicalGateResult,
    checkpoints: &[StateCheckpoint],
) -> Result<(), EngineError> {
    if !gates.photic_entrainment_enabled {
        return Err(EngineError::InvalidArgument);
    }
    if let Some(lux_max) = block.target_lux_max
        && f64::from(lux_max) > gates.max_prescribed_lux
    {
        return Err(EngineError::InvalidArgument);
    }
    if !gates.allow_phase_advance_light && has_checkpoint_in_advance_zone(block, checkpoints) {
        return Err(EngineError::InvalidArgument);
    }
    Ok(())
}

/// Returns `true` if any checkpoint in `[block.start_utc_ms, block.end_utc_ms]` is in
/// the bipolar phase-advance zone (`h_until_cbt >= 18.0`).
fn has_checkpoint_in_advance_zone(block: &ActionBlock, checkpoints: &[StateCheckpoint]) -> bool {
    let two_pi = 2.0 * core::f64::consts::PI;
    for cp in checkpoints {
        if cp.timestamp_utc_ms < block.start_utc_ms || cp.timestamp_utc_ms > block.end_utc_ms {
            continue;
        }
        let phase_rad = cp.state.phase_rad();
        if !phase_rad.is_finite() {
            return true;
        }
        // `atan2` returns `[-pi, pi]`, so `phase_rad - PI` lies in
        // `[-2pi, 0]` and one conditional wrap is exactly
        // `rem_euclid(two_pi)` here (only the sign of a zero result can
        // differ, which the `>= 18.0` comparison cannot observe). Kani
        // cannot model floating-point remainder, so this keeps the
        // advance-zone boundary provable.
        let mut shifted = phase_rad - core::f64::consts::PI;
        if shifted < 0.0 {
            shifted += two_pi;
        }
        let h_until_cbt = shifted * 24.0 / two_pi;
        if h_until_cbt >= 18.0 {
            return true;
        }
    }
    false
}

/// Computes the effective horizon start in UTC epoch milliseconds.
fn effective_horizon_start_ms(input: &SolverInput) -> Result<i64, EngineError> {
    let first_leg = input.legs.first().ok_or(EngineError::InvalidArgument)?;
    let pre_days = if input.profile.use_pre_travel {
        i64::from(input.pre_travel_days)
    } else {
        0
    };
    let pre_ms = pre_days
        .checked_mul(DAY_MS)
        .ok_or(EngineError::InvalidArgument)?;
    let raw_start = first_leg
        .dep_utc_ms
        .checked_sub(pre_ms)
        .ok_or(EngineError::InvalidArgument)?;
    let aligned = align_down_to_slot(raw_start)?;
    if input.replan_from_now && input.now_utc_ms > aligned {
        align_down_to_slot(input.now_utc_ms)
    } else {
        Ok(aligned)
    }
}

/// Computes the effective horizon end in UTC epoch milliseconds.
fn effective_horizon_end_ms(input: &SolverInput) -> Result<i64, EngineError> {
    let last_leg = input.legs.last().ok_or(EngineError::InvalidArgument)?;
    let post_ms = RAMP_COMPLETION_DAYS_AFTER_ARRIVAL
        .checked_mul(DAY_MS)
        .ok_or(EngineError::InvalidArgument)?;
    let raw_end = last_leg
        .arr_utc_ms
        .checked_add(post_ms)
        .ok_or(EngineError::InvalidArgument)?;
    align_up_to_slot(raw_end)
}

/// Aligns `ms` down to a 15-minute slot boundary.
fn align_down_to_slot(ms: i64) -> Result<i64, EngineError> {
    let rem = ms.rem_euclid(SLOT_MS);
    ms.checked_sub(rem).ok_or(EngineError::InvalidArgument)
}

/// Aligns `ms` up to a 15-minute slot boundary.
fn align_up_to_slot(ms: i64) -> Result<i64, EngineError> {
    let rem = ms.rem_euclid(SLOT_MS);
    if rem == 0 {
        Ok(ms)
    } else {
        let add = SLOT_MS
            .checked_sub(rem)
            .ok_or(EngineError::InvalidArgument)?;
        ms.checked_add(add).ok_or(EngineError::InvalidArgument)
    }
}

/// Computes the expected [`ContextEnv`] for `slot_start_ms`.
fn expected_slot_env(input: &SolverInput, slot_start_ms: i64) -> Result<ContextEnv, EngineError> {
    let (lat, lon) = ground_coords(input, slot_start_ms)?;
    ContextMask::for_slot(slot_start_ms, &input.legs, lat, lon)
}

/// Returns `(lat, lon)` for the ground location at `slot_start_ms`.
fn ground_coords(input: &SolverInput, slot_start_ms: i64) -> Result<(f64, f64), EngineError> {
    let first_leg = input.legs.first().ok_or(EngineError::InvalidArgument)?;
    let mut iata = first_leg.origin_iata.as_str();
    for leg in &input.legs {
        if slot_start_ms >= leg.arr_utc_ms {
            iata = leg.dest_iata.as_str();
        }
    }
    let loc = input
        .airport_locations
        .get(iata)
        .ok_or(EngineError::InvalidArgument)?;
    Ok((loc.lat, loc.lon))
}

/// Computes `delta_phi` in radians for `mode`.
fn delta_phi_for_mode(
    input: &SolverInput,
    turnaround: Option<TurnaroundShape>,
    mode: SolverTargetMode,
) -> f64 {
    let Some(first_leg) = input.legs.first() else {
        return 0.0;
    };
    let Some(last_leg) = input.legs.last() else {
        return 0.0;
    };
    match mode {
        SolverTargetMode::HomeAnchor => 0.0,
        SolverTargetMode::ShiftExcursion => turnaround.map_or_else(
            || shortest_shift_delta_phi(first_leg.dep_tz_offset_min, last_leg.arr_tz_offset_min),
            |t| shortest_shift_delta_phi(t.home_offset_min, t.destination_offset_min),
        ),
        SolverTargetMode::FinalDestination => {
            shortest_shift_delta_phi(first_leg.dep_tz_offset_min, last_leg.arr_tz_offset_min)
        }
    }
}

/// Computes the target phase delta in radians at `t_ms`.
#[allow(clippy::cast_precision_loss, clippy::as_conversions)]
fn target_delta_at(target: &TargetSpec, t_ms: i64) -> f64 {
    if target.mode == SolverTargetMode::HomeAnchor {
        return 0.0;
    }
    let delta_h = target.delta_phi * 12.0 / core::f64::consts::PI;
    if delta_h.abs() < 1e-9 {
        return 0.0;
    }
    let allowed_pre = cumulative_allowed_shift_h(t_ms, target.shift_start_ms, target.departure_ms);
    let post_days = if t_ms <= target.departure_ms {
        0.0
    } else {
        (t_ms.saturating_sub(target.departure_ms)) as f64 / (DAY_MS as f64)
    };
    let total_allowed = allowed_pre + post_days * MAX_SHIFT_RATE_H_PER_DAY;
    let clamped_h = if delta_h > 0.0 {
        delta_h.min(total_allowed)
    } else {
        delta_h.max(-total_allowed)
    };
    if t_ms >= target.ramp_end_ms {
        target.delta_phi
    } else {
        clamped_h * core::f64::consts::PI / 12.0
    }
}

/// Returns `true` if `slot_start_ms` falls in Home-Anchor destination business hours (09:00-18:00).
fn is_anchor_business_wake(target: &TargetSpec, slot_start_ms: i64) -> bool {
    if target.mode != SolverTargetMode::HomeAnchor {
        return false;
    }
    let Some(turnaround) = target.turnaround else {
        return false;
    };
    if slot_start_ms < turnaround.outbound_arrival_ms
        || slot_start_ms >= turnaround.return_departure_ms
    {
        return false;
    }
    let offset_ms = i64::from(turnaround.destination_offset_min).saturating_mul(60 * 1000);
    let local_ms = slot_start_ms.saturating_add(offset_ms);
    let min_of_day = local_ms.rem_euclid(DAY_MS) / (60 * 1000);
    (9 * 60..18 * 60).contains(&min_of_day)
}

/// Returns `true` for primary action types.
const fn is_primary_action(action: ActionType) -> bool {
    matches!(
        action,
        ActionType::SeekLight
            | ActionType::AvoidLight
            | ActionType::Sleep
            | ActionType::Neutral
            | ActionType::Nap
    )
}

/// Returns `true` for overlay action types.
const fn is_overlay_action(action: ActionType) -> bool {
    matches!(
        action,
        ActionType::Nap
            | ActionType::Melatonin
            | ActionType::CaffeineOk
            | ActionType::CaffeineCutoff
            | ActionType::PeakFatigue
    )
}

/// Returns `true` for wake primary actions (`SEEK_LIGHT`, `AVOID_LIGHT`, `NEUTRAL`).
const fn is_wake_action(action: ActionType) -> bool {
    matches!(
        action,
        ActionType::SeekLight | ActionType::AvoidLight | ActionType::Neutral
    )
}

/// Compares two `i64` values (helper for sorting).
#[allow(dead_code)]
const fn cmp_i64(a: i64, b: i64) -> Ordering {
    if a < b {
        Ordering::Less
    } else if a > b {
        Ordering::Greater
    } else {
        Ordering::Equal
    }
}

#[cfg(test)]
mod tests {
    //! Unit tests for private helpers the integration tests cannot reach.

    use ce_types::SolverTargetMode;

    use super::{DAY_MS, TargetSpec, target_delta_at};

    /// Pins the one-ulp `12/pi` round-trip overshoot at `delta_phi = 0.1`:
    /// just before ramp completion the allowed shift exceeds the solved shift
    /// by one ulp, so `|target_delta_at(t)| <= |delta_phi|` is not exact there.
    /// The Kani harness documents this as a known defect and keeps the exact
    /// bound for the shifts where it holds.
    #[test]
    fn target_delta_overshoots_by_one_ulp_at_tenth_radian() {
        let target = TargetSpec {
            shift_start_ms: 0,
            departure_ms: DAY_MS,
            ramp_end_ms: 6 * DAY_MS,
            delta_phi: 0.1,
            mode: SolverTargetMode::FinalDestination,
            turnaround: None,
        };
        let at = target_delta_at(&target, 6 * DAY_MS - 1);
        assert!(
            at > target.delta_phi,
            "expected the round-trip overshoot, got {at}"
        );
        assert_eq!(at, target.delta_phi.next_up());
    }
}
