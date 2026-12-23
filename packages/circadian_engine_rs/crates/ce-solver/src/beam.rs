//! Deterministic beam search solver over 15-minute circadian slots.

use std::cmp::Ordering;

#[cfg(any(test, feature = "test-instrumentation"))]
use std::cell::Cell;

use ce_core::clinical_gates::ClinicalGateResult;
use ce_core::context_mask::ContextMask;
use ce_core::jfk_oscillator::JfkOscillator;
use ce_core::melatonin_pk::MelatoninPk;
use ce_core::phase_estimator::estimate_tau_c;
use ce_core::sleep_caffeine::{CaffeineDose, SleepCaffeine};
use ce_core::sleep_policy::{ROLLING_SLEEP_WINDOW_SLOTS, sleep_cap_violation};
use ce_types::{ActionType, ContextEnv, EngineError, EngineState, SolverInput, StateCheckpoint};
use ce_verify::caffeine_dose_within_cap;

use crate::post_pass::MelatoninDosePlacement;
use crate::stage0::{SLOT_MS, Stage0Context};

/// Default beam width for candidate pruning.
pub const DEFAULT_BEAM_WIDTH: usize = 8;

/// Hard amplitude floor `r >= 0.45` (`r^2 >= 0.2025`).
const AMPLITUDE_FLOOR_SQ: f64 = 0.45 * 0.45;

/// Step duration in hours (15 minutes).
const DT_H: f64 = 0.25;

/// Minimum spacing between melatonin doses in slots (24 hours = 96 slots).
const MELATONIN_MIN_SPACING_SLOTS: usize = 96;

/// Minimum spacing between dynamic caffeine doses in hours.
const CAFFEINE_MIN_SPACING_H: f64 = 2.0;

/// Sleep-pressure threshold above which a wake slot may trigger a dynamic caffeine dose.
const CAFFEINE_TRIGGER_S: f64 = 0.45;

/// Phase-shift melatonin dose in milligrams (chronobiotic).
const MELATONIN_CHRONOBIOTIC_MG: f64 = 0.5;

/// Sleep-aid melatonin dose in milligrams (soporific).
const MELATONIN_SOPORIFIC_MG: f64 = 3.0;

/// Plasma caffeine threshold (mg/L) above which sleep recovery is penalized.
const CAFFEINE_SLEEP_THRESH_MG_L: f64 = 2.0;

/// Hours in a rolling 24-hour caffeine cap window.
const DAY_H: f64 = 24.0;

/// Output of [`run_beam_search`].
#[derive(Debug, Clone)]
pub struct BeamSearchOutput {
    /// Selected primary action per slot.
    pub actions: Vec<ActionType>,
    /// Modeled sleep pressure `S` at each slot start.
    pub sleep_pressures: Vec<f64>,
    /// Melatonin dose placements selected by the beam.
    pub melatonin_placements: Vec<MelatoninDosePlacement>,
    /// Per-slot state checkpoints.
    pub checkpoints: Vec<StateCheckpoint>,
    /// Per-slot cumulative cost (for Layer 2 trace).
    pub slot_costs: Vec<f64>,
    /// Final oscillator state at the end of the horizon.
    pub final_state: EngineState,
}

/// Compact arena entry storing one transition with a parent backpointer.
#[derive(Debug, Clone)]
struct HistoryEntry {
    /// Index of the parent entry in the arena (`None` for slot 0).
    parent: Option<usize>,
    /// Slot index of this transition.
    slot_idx: usize,
    /// Chosen primary action for this slot.
    action: ActionType,
    /// Sleep pressure `S` at slot start.
    sleep_pressure: f64,
    /// Melatonin dose placed at this slot (`0.0` if none).
    mel_dose_mg: f64,
    /// Checkpoint at slot end.
    checkpoint: StateCheckpoint,
    /// Cumulative cost at slot end.
    total_cost: f64,
}

/// One beam candidate state at a given slot.
#[derive(Debug, Clone)]
struct BeamNode {
    /// Cumulative objective cost.
    cost: f64,
    /// Current engine state.
    state: EngineState,
    /// Last chosen primary action (for switch penalty and tie-breaking).
    last_action: Option<ActionType>,
    /// Slot index of the most recent melatonin dose.
    last_melatonin_slot: Option<usize>,
    /// Dynamic caffeine doses taken within the active rolling window.
    caffeine_doses: Vec<CaffeineDose>,
    /// Head index into the shared [`HistoryEntry`] arena.
    history_idx: Option<usize>,
}

/// Deterministic rank for [`ActionType`] used as a secondary tie-break key.
#[must_use]
const fn action_tie_rank(action: ActionType) -> u8 {
    match action {
        ActionType::Neutral => 0,
        ActionType::Sleep => 1,
        ActionType::SeekLight => 2,
        ActionType::AvoidLight => 3,
        ActionType::Nap => 4,
        ActionType::CaffeineOk => 5,
        ActionType::CaffeineCutoff => 6,
        ActionType::Melatonin => 7,
        ActionType::PeakFatigue => 8,
    }
}

/// Compares two [`BeamNode`]s deterministically with explicit secondary tie-break keys.
fn cmp_beam_nodes(a: &BeamNode, b: &BeamNode) -> Ordering {
    a.cost
        .total_cmp(&b.cost)
        .then_with(|| {
            let a_last = a.last_action.map_or(0, action_tie_rank);
            let b_last = b.last_action.map_or(0, action_tie_rank);
            a_last.cmp(&b_last)
        })
        .then_with(|| a.state.x.total_cmp(&b.state.x))
        .then_with(|| a.state.xc.total_cmp(&b.state.xc))
}

/// Wraps an angle difference `a - b` into `[-pi, pi]`.
#[must_use]
#[allow(clippy::float_cmp)]
pub fn wrapped_diff_rad(a: f64, b: f64) -> f64 {
    let two_pi = 2.0 * core::f64::consts::PI;
    let mut diff = (a - b + core::f64::consts::PI).rem_euclid(two_pi) - core::f64::consts::PI;
    if diff == -core::f64::consts::PI {
        diff = core::f64::consts::PI;
    }
    diff
}

/// Shared read-only environment for a beam search run.
struct BeamEnv<'a> {
    /// JFK oscillator model.
    osc: JfkOscillator,
    /// Melatonin PK model.
    mel: MelatoninPk,
    /// Clinical gate flags.
    clinical_gates: &'a ClinicalGateResult,
    /// Solver input parameters.
    input: &'a SolverInput,
    /// Maximum consecutive sleep slots allowed by Stage 0 budget.
    max_continuous_sleep_slots: usize,
    /// Maximum rolling 24h sleep slots allowed by Stage 0 budget.
    max_rolling_24h_sleep_slots: usize,
}

#[cfg(any(test, feature = "test-instrumentation"))]
thread_local! {
    /// Per-thread count of [`run_beam_search`] invocations.
    static BEAM_SEARCH_CALLS: Cell<u64> = const { Cell::new(0) };
}

/// Returns the number of [`run_beam_search`] invocations made on the current thread.
///
/// Test instrumentation enabled by the `test-instrumentation` feature.
#[cfg(any(test, feature = "test-instrumentation"))]
#[doc(hidden)]
#[must_use]
pub fn beam_search_call_count() -> u64 {
    BEAM_SEARCH_CALLS.with(Cell::get)
}

/// Resets the current thread's [`run_beam_search`] invocation counter.
///
/// Test instrumentation enabled by the `test-instrumentation` feature.
#[cfg(any(test, feature = "test-instrumentation"))]
#[doc(hidden)]
pub fn reset_beam_search_call_count() {
    BEAM_SEARCH_CALLS.with(|calls| calls.set(0));
}

/// Runs the deterministic beam search over `ctx`.
///
/// # Errors
///
/// Returns [`EngineError::InvalidArgument`] if no valid candidate survives.
pub fn run_beam_search(
    input: &SolverInput,
    ctx: &Stage0Context,
    initial_state: EngineState,
    clinical_gates: &ClinicalGateResult,
) -> Result<BeamSearchOutput, EngineError> {
    #[cfg(any(test, feature = "test-instrumentation"))]
    BEAM_SEARCH_CALLS.with(|calls| calls.set(calls.get().saturating_add(1)));

    let slot_count = ctx.slot_starts_ms.len();
    let mut arena = Vec::with_capacity(slot_count.saturating_mul(DEFAULT_BEAM_WIDTH * 2));
    let mut beam = vec![BeamNode {
        cost: 0.0,
        state: initial_state,
        last_action: None,
        last_melatonin_slot: None,
        caffeine_doses: Vec::new(),
        history_idx: None,
    }];

    let tau_c = estimate_tau_c(&input.profile);
    let env = BeamEnv {
        osc: JfkOscillator::new(tau_c)?,
        mel: MelatoninPk,
        clinical_gates,
        input,
        max_continuous_sleep_slots: usize::try_from(ctx.sleep_budget.max_continuous_sleep_slots)
            .unwrap_or(0),
        max_rolling_24h_sleep_slots: usize::try_from(ctx.sleep_budget.max_rolling_24h_sleep_slots)
            .unwrap_or(0),
    };

    for slot_idx in 0..slot_count {
        beam = step_beam_slot(&beam, slot_idx, ctx, &env, &mut arena)?;
    }

    let best = beam
        .into_iter()
        .min_by(cmp_beam_nodes)
        .ok_or(EngineError::InvalidArgument)?;

    Ok(reconstruct_output(&best, &arena, slot_count))
}

/// Reconstructs the full [`BeamSearchOutput`] once from the winning arena head.
fn reconstruct_output(
    best: &BeamNode,
    arena: &[HistoryEntry],
    slot_count: usize,
) -> BeamSearchOutput {
    let mut actions = Vec::with_capacity(slot_count);
    let mut sleep_pressures = Vec::with_capacity(slot_count);
    let mut melatonin_placements = Vec::new();
    let mut checkpoints = Vec::with_capacity(slot_count);
    let mut slot_costs = Vec::with_capacity(slot_count);

    let mut cursor = best.history_idx;
    while let Some(idx) = cursor {
        let Some(entry) = arena.get(idx) else {
            break;
        };
        actions.push(entry.action);
        sleep_pressures.push(entry.sleep_pressure);
        if entry.mel_dose_mg > 0.0 {
            melatonin_placements.push(MelatoninDosePlacement {
                slot_index: entry.slot_idx,
                dose_mg: entry.mel_dose_mg,
            });
        }
        checkpoints.push(entry.checkpoint.clone());
        slot_costs.push(entry.total_cost);
        cursor = entry.parent;
    }

    actions.reverse();
    sleep_pressures.reverse();
    melatonin_placements.reverse();
    checkpoints.reverse();
    slot_costs.reverse();

    BeamSearchOutput {
        actions,
        sleep_pressures,
        melatonin_placements,
        checkpoints,
        slot_costs,
        final_state: best.state,
    }
}

/// Advances the beam by one 15-minute slot and prunes to [`DEFAULT_BEAM_WIDTH`].
fn step_beam_slot(
    beam: &[BeamNode],
    slot_idx: usize,
    ctx: &Stage0Context,
    benv: &BeamEnv<'_>,
    arena: &mut Vec<HistoryEntry>,
) -> Result<Vec<BeamNode>, EngineError> {
    let Some(&slot_ms) = ctx.slot_starts_ms.get(slot_idx) else {
        return Ok(beam.to_vec());
    };
    let Some(&env) = ctx.masks.get(slot_idx) else {
        return Ok(beam.to_vec());
    };
    let sc = StepContext {
        slot_idx,
        slot_ms,
        env,
        solar_elev: ctx
            .solar_elevations_deg
            .get(slot_idx)
            .copied()
            .unwrap_or(0.0),
        target_phi: ctx.target_phis.get(slot_idx).copied().unwrap_or(0.0),
        biz_excl: ctx
            .business_hours_exclusion
            .get(slot_idx)
            .copied()
            .unwrap_or(false),
        in_sleep_opp: ctx
            .sleep_opportunities
            .get(slot_idx)
            .copied()
            .unwrap_or(false),
    };
    let candidates = allowed_actions_for_slot(
        sc.env,
        sc.solar_elev,
        sc.biz_excl,
        sc.in_sleep_opp,
        benv.clinical_gates,
    );
    let mut next_beam = Vec::with_capacity(beam.len().saturating_mul(candidates.len()));
    for node in beam {
        for &action in &candidates {
            if let Some(child) = expand_node_ctx(node, action, &sc, benv, arena) {
                next_beam.push(child);
            }
        }
    }

    if next_beam.is_empty() {
        return Err(EngineError::InvalidArgument);
    }
    next_beam.sort_by(cmp_beam_nodes);
    next_beam.truncate(DEFAULT_BEAM_WIDTH);
    Ok(next_beam)
}

/// Returns the allowed primary [`ActionType`]s for a slot, respecting `clinical_gates`.
fn allowed_actions_for_slot(
    env: ContextEnv,
    solar_elev: f64,
    biz_excl: bool,
    in_sleep_opp: bool,
    clinical_gates: &ClinicalGateResult,
) -> Vec<ActionType> {
    let Ok(bounds) = ContextMask::lux_bounds(env, solar_elev) else {
        return vec![ActionType::Neutral];
    };
    let mut actions = vec![ActionType::Neutral];
    if !biz_excl
        && !ContextMask::sleep_forbidden(env)
        && (in_sleep_opp || env == ContextEnv::InFlight)
    {
        actions.push(ActionType::Sleep);
    }
    if clinical_gates.photic_entrainment_enabled && bounds.max_lux > 100.0 {
        actions.push(ActionType::SeekLight);
    }
    if bounds.min_lux < 100.0 {
        actions.push(ActionType::AvoidLight);
    }
    actions
}

/// Returns `true` if `state` is in the bipolar phase-advance zone (`h_until_cbt >= 18.0`).
fn is_in_bipolar_advance_zone(state: &EngineState) -> bool {
    let two_pi = 2.0 * core::f64::consts::PI;
    let phase_rad = state.phase_rad();
    if !phase_rad.is_finite() {
        return true;
    }
    let shifted = (phase_rad - core::f64::consts::PI).rem_euclid(two_pi);
    shifted * 24.0 / two_pi >= 18.0
}

/// Returns the gated illuminance for `action` if permitted by `clinical_gates`.
fn gated_lux_for_action(
    node: &BeamNode,
    action: ActionType,
    solar_elev: f64,
    clinical_gates: &ClinicalGateResult,
) -> Option<f64> {
    if action == ActionType::SeekLight {
        if !clinical_gates.photic_entrainment_enabled {
            return None;
        }
        if !clinical_gates.allow_phase_advance_light && is_in_bipolar_advance_zone(&node.state) {
            return None;
        }
        return Some(lux_for_action(action, solar_elev).min(clinical_gates.max_prescribed_lux));
    }
    Some(lux_for_action(action, solar_elev))
}

/// Computes the step objective cost including amplitude soft barrier and switch penalty.
fn compute_step_cost(
    node: &BeamNode,
    action: ActionType,
    next_state: &EngineState,
    target_phi: f64,
    in_sleep_opp: bool,
    input: &SolverInput,
) -> Option<f64> {
    let phase_err = wrapped_diff_rad(next_state.phase_rad(), target_phi);
    let r = ce_math::sqrt(next_state.x * next_state.x + next_state.xc * next_state.xc);
    let amp_barrier = if r < 0.6 {
        let deficit = 0.6 - r;
        input.weights.amplitude * deficit * deficit
    } else {
        0.0
    };
    let sleep_penalty = if (action == ActionType::Sleep) == in_sleep_opp {
        0.0
    } else {
        2.0
    };
    let switch_penalty = match node.last_action {
        Some(prev) if prev != action => input.weights.switch_penalty,
        _ => 0.0,
    };
    let step_cost = input.weights.phase * (phase_err * phase_err)
        + input.weights.sleep_debt * sleep_penalty
        + amp_barrier
        + switch_penalty;
    step_cost.is_finite().then_some(step_cost)
}

/// Computes the slot index in hours.
#[allow(clippy::as_conversions, clippy::cast_precision_loss)]
fn slot_idx_to_h(slot_idx: usize) -> f64 {
    (slot_idx as f64) * DT_H
}

/// Decides whether to place a melatonin dose at `slot_idx` and returns its dose in mg.
fn maybe_melatonin_dose_mg(
    node: &BeamNode,
    slot_idx: usize,
    action: ActionType,
    env: ContextEnv,
    in_sleep_opp: bool,
    clinical_gates: &ClinicalGateResult,
) -> f64 {
    if !clinical_gates.effective_use_melatonin || ContextMask::melatonin_forbidden(env) {
        return 0.0;
    }
    let spacing_ok = node
        .last_melatonin_slot
        .is_none_or(|prev| slot_idx.saturating_sub(prev) >= MELATONIN_MIN_SPACING_SLOTS);
    if !spacing_ok {
        return 0.0;
    }
    let entering_sleep =
        action == ActionType::Sleep && in_sleep_opp && node.last_action != Some(ActionType::Sleep);
    if entering_sleep {
        return MELATONIN_SOPORIFIC_MG;
    }
    if !in_sleep_opp && action == ActionType::AvoidLight && node.state.s > 0.55 {
        return MELATONIN_CHRONOBIOTIC_MG;
    }
    0.0
}

/// Updates dynamic caffeine doses and computes plasma concentration at `sc.slot_idx`.
fn update_caffeine_state(
    node: &BeamNode,
    action: ActionType,
    sc: &StepContext,
    benv: &BeamEnv<'_>,
) -> (Vec<CaffeineDose>, f64) {
    if !benv.input.profile.use_caffeine {
        return (Vec::new(), 0.0);
    }
    let at_h = slot_idx_to_h(sc.slot_idx);
    // Keep only doses within the last 48h to keep cloning tiny and bounded.
    let mut doses: Vec<CaffeineDose> = node
        .caffeine_doses
        .iter()
        .copied()
        .filter(|d| at_h - d.at_h < 2.0 * DAY_H)
        .collect();
    let can_dose = !sc.biz_excl
        && !sc.in_sleep_opp
        && action != ActionType::Sleep
        && action != ActionType::AvoidLight
        && node.state.s > CAFFEINE_TRIGGER_S
        && doses
            .last()
            .is_none_or(|d| at_h - d.at_h >= CAFFEINE_MIN_SPACING_H);
    if can_dose {
        let dose_mg = (0.6 * benv.input.profile.body_weight_kg).clamp(40.0, 200.0);
        let prior: Vec<(f64, f64)> = doses.iter().map(|d| (d.at_h, d.mg)).collect();
        if caffeine_dose_within_cap(
            at_h,
            &prior,
            dose_mg,
            benv.clinical_gates.daily_caffeine_cap_mg,
        ) {
            doses.push(CaffeineDose { at_h, mg: dose_mg });
        }
    }
    let mg_l = SleepCaffeine::concentration_at(
        &doses,
        at_h + DT_H,
        benv.input.profile.caffeine_metabolism,
        benv.input.profile.body_weight_kg,
    )
    .unwrap_or(0.0);
    (doses, mg_l)
}

/// Parameters describing one beam expansion step.
struct StepContext {
    /// Current slot index.
    slot_idx: usize,
    /// Slot start timestamp (UTC ms).
    slot_ms: i64,
    /// Context environment for this slot.
    env: ContextEnv,
    /// Solar elevation in degrees.
    solar_elev: f64,
    /// Target phase in radians.
    target_phi: f64,
    /// Whether this slot is in business-hours wake exclusion.
    biz_excl: bool,
    /// Whether this slot is in the sleep opportunity window.
    in_sleep_opp: bool,
}

/// Result of advancing the coupled engine state by one slot.
struct StepResult {
    /// Updated engine state.
    state: EngineState,
    /// Melatonin dose placed in this slot (0.0 if none).
    mel_dose_mg: f64,
    /// Updated dynamic caffeine dose history.
    caffeine_doses: Vec<CaffeineDose>,
}

/// Advances the coupled oscillator, melatonin, sleep, and caffeine state for one slot.
fn advance_state(
    node: &BeamNode,
    action: ActionType,
    sc: &StepContext,
    benv: &BeamEnv<'_>,
) -> Option<StepResult> {
    let lux = gated_lux_for_action(node, action, sc.solar_elev, benv.clinical_gates)?;
    let is_asleep = action == ActionType::Sleep;
    let light_drive = JfkOscillator::light_drive(&node.state, lux).ok()?;
    let mel_dose_mg = maybe_melatonin_dose_mg(
        node,
        sc.slot_idx,
        action,
        sc.env,
        sc.in_sleep_opp,
        benv.clinical_gates,
    );
    let mel_next = benv
        .mel
        .step(&node.state, DT_H, light_drive, mel_dose_mg)
        .ok()?;
    let mel_eff = benv.mel.effect(mel_next.melatonin_h2).ok()?;
    let jfk_next = benv
        .osc
        .step(&node.state, lux, DT_H, mel_eff, Some(is_asleep))
        .ok()?;
    let r_sq = jfk_next.x * jfk_next.x + jfk_next.xc * jfk_next.xc;
    if !r_sq.is_finite() || r_sq < AMPLITUDE_FLOOR_SQ {
        return None;
    }
    let (caffeine_doses, caffeine_mg_l) = update_caffeine_state(node, action, sc, benv);
    let s_next = SleepCaffeine::advance_s_modulated(
        node.state.s,
        is_asleep,
        DT_H,
        jfk_next.x,
        caffeine_mg_l,
        CAFFEINE_SLEEP_THRESH_MG_L,
    )
    .ok()?;
    let state = EngineState {
        x: jfk_next.x,
        xc: jfk_next.xc,
        n: jfk_next.n,
        s: s_next,
        caffeine_mg_l,
        sleep_inertia_w: node.state.sleep_inertia_w,
        melatonin_h1: mel_next.melatonin_h1,
        melatonin_h2: mel_next.melatonin_h2,
        melatonin_h3: mel_next.melatonin_h3,
        phase_sigma_h: node.state.phase_sigma_h,
    };
    Some(StepResult {
        state,
        mel_dose_mg,
        caffeine_doses,
    })
}

/// Returns `true` if `node` can take another `Sleep` slot without exceeding sleep caps.
///
/// Rebuilds the trailing sleep window (the candidate slot plus up to 95 history
/// slots) from the arena and applies the shared [`sleep_cap_violation`] policy,
/// so the beam and the validator agree on what counts as sleep.
///
/// The sleep budget's continuous cap is at most 40 slots, well under the
/// 96-slot window, so truncating the walk cannot hide a continuous breach.
fn can_sleep_within_budget(node: &BeamNode, benv: &BeamEnv<'_>, arena: &[HistoryEntry]) -> bool {
    let window = usize::try_from(ROLLING_SLEEP_WINDOW_SLOTS).unwrap_or(usize::MAX);
    let mut actions = Vec::with_capacity(window);
    actions.push(ActionType::Sleep);
    let mut remaining = window.saturating_sub(1);
    let mut cursor = node.history_idx;
    while remaining > 0
        && let Some(idx) = cursor
    {
        let Some(entry) = arena.get(idx) else {
            break;
        };
        actions.push(entry.action);
        cursor = entry.parent;
        remaining = remaining.saturating_sub(1);
    }
    actions.reverse();
    let max_continuous = i32::try_from(benv.max_continuous_sleep_slots).unwrap_or(i32::MAX);
    let max_rolling = i32::try_from(benv.max_rolling_24h_sleep_slots).unwrap_or(i32::MAX);
    sleep_cap_violation(&actions, max_continuous, max_rolling).is_none()
}

/// Expands one [`BeamNode`] by one 15-minute slot under `action`.
fn expand_node_ctx(
    node: &BeamNode,
    action: ActionType,
    sc: &StepContext,
    benv: &BeamEnv<'_>,
    arena: &mut Vec<HistoryEntry>,
) -> Option<BeamNode> {
    if action == ActionType::Sleep && !can_sleep_within_budget(node, benv, arena) {
        return None;
    }
    let res = advance_state(node, action, sc, benv)?;
    let step_cost = compute_step_cost(
        node,
        action,
        &res.state,
        sc.target_phi,
        sc.in_sleep_opp,
        benv.input,
    )?;
    let total_cost = node.cost + step_cost;
    let entry_idx = arena.len();
    arena.push(HistoryEntry {
        parent: node.history_idx,
        slot_idx: sc.slot_idx,
        action,
        sleep_pressure: node.state.s,
        mel_dose_mg: res.mel_dose_mg,
        checkpoint: StateCheckpoint {
            timestamp_utc_ms: sc.slot_ms.saturating_add(SLOT_MS),
            state: res.state,
            predicted_cbtmin_ms: 0,
        },
        total_cost,
    });
    Some(BeamNode {
        cost: total_cost,
        state: res.state,
        last_action: Some(action),
        last_melatonin_slot: if res.mel_dose_mg > 0.0 {
            Some(sc.slot_idx)
        } else {
            node.last_melatonin_slot
        },
        caffeine_doses: res.caffeine_doses,
        history_idx: Some(entry_idx),
    })
}

/// Maps `(action, solar_elev)` to effective illuminance in lux.
#[must_use]
fn lux_for_action(action: ActionType, solar_elev: f64) -> f64 {
    match action {
        ActionType::Sleep => 0.0,
        ActionType::AvoidLight => 10.0,
        ActionType::SeekLight => {
            if solar_elev > 0.0 {
                10_000.0
            } else {
                2_500.0
            }
        }
        ActionType::Neutral
        | ActionType::Nap
        | ActionType::CaffeineOk
        | ActionType::CaffeineCutoff
        | ActionType::Melatonin
        | ActionType::PeakFatigue => {
            if solar_elev > 0.0 {
                500.0
            } else {
                50.0
            }
        }
    }
}
