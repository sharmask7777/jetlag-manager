//! Deterministic beam search solver over 15-minute circadian slots.

use std::cmp::Ordering;

use ce_core::clinical_gates::ClinicalGateResult;
use ce_core::context_mask::ContextMask;
use ce_core::jfk_oscillator::JfkOscillator;
use ce_core::melatonin_pk::MelatoninPk;
use ce_core::phase_estimator::estimate_tau_c;
use ce_core::sleep_caffeine::SleepCaffeine;
use ce_types::{ActionType, ContextEnv, EngineError, EngineState, SolverInput, StateCheckpoint};

use crate::post_pass::MelatoninDosePlacement;
use crate::stage0::{SLOT_MS, Stage0Context};

/// Default beam width for candidate pruning.
pub const DEFAULT_BEAM_WIDTH: usize = 8;

/// Hard amplitude floor `r >= 0.45` (`r^2 >= 0.2025`).
const AMPLITUDE_FLOOR_SQ: f64 = 0.45 * 0.45;

/// Step duration in hours (15 minutes).
const DT_H: f64 = 0.25;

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

/// One beam candidate state at a given slot.
#[derive(Debug, Clone)]
struct BeamNode {
    /// Cumulative objective cost.
    cost: f64,
    /// Current engine state.
    state: EngineState,
    /// Chosen primary actions so far.
    actions: Vec<ActionType>,
    /// Recorded sleep pressure at each slot.
    sleep_pressures: Vec<f64>,
    /// Melatonin placements so far.
    melatonin_placements: Vec<MelatoninDosePlacement>,
    /// Checkpoints at each slot.
    checkpoints: Vec<StateCheckpoint>,
    /// Cumulative cost at each slot.
    slot_costs: Vec<f64>,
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
            let a_last = a.actions.last().copied().map_or(0, action_tie_rank);
            let b_last = b.actions.last().copied().map_or(0, action_tie_rank);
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
    let slot_count = ctx.slot_starts_ms.len();
    let mut beam = vec![BeamNode {
        cost: 0.0,
        state: initial_state,
        actions: Vec::with_capacity(slot_count),
        sleep_pressures: Vec::with_capacity(slot_count),
        melatonin_placements: Vec::new(),
        checkpoints: Vec::with_capacity(slot_count),
        slot_costs: Vec::with_capacity(slot_count),
    }];

    let tau_c = estimate_tau_c(&input.profile);
    let osc = JfkOscillator::new(tau_c)?;
    let mel = MelatoninPk;
    let home_offset_min = input.legs.first().map_or(0, |l| l.dep_tz_offset_min);

    for slot_idx in 0..slot_count {
        beam = step_beam_slot(
            &beam,
            slot_idx,
            ctx,
            home_offset_min,
            osc,
            mel,
            clinical_gates,
            input,
        )?;
    }

    let best = beam
        .into_iter()
        .min_by(cmp_beam_nodes)
        .ok_or(EngineError::InvalidArgument)?;

    Ok(BeamSearchOutput {
        actions: best.actions,
        sleep_pressures: best.sleep_pressures,
        melatonin_placements: best.melatonin_placements,
        checkpoints: best.checkpoints,
        slot_costs: best.slot_costs,
        final_state: best.state,
    })
}

/// Advances the beam by one 15-minute slot and prunes to [`DEFAULT_BEAM_WIDTH`].
#[allow(clippy::too_many_arguments)]
fn step_beam_slot(
    beam: &[BeamNode],
    slot_idx: usize,
    ctx: &Stage0Context,
    _home_offset_min: i32,
    osc: JfkOscillator,
    mel: MelatoninPk,
    clinical_gates: &ClinicalGateResult,
    input: &SolverInput,
) -> Result<Vec<BeamNode>, EngineError> {
    let Some(&slot_ms) = ctx.slot_starts_ms.get(slot_idx) else {
        return Ok(beam.to_vec());
    };
    let Some(&env) = ctx.masks.get(slot_idx) else {
        return Ok(beam.to_vec());
    };
    let solar_elev = ctx
        .solar_elevations_deg
        .get(slot_idx)
        .copied()
        .unwrap_or(0.0);
    let target_phi = ctx.target_phis.get(slot_idx).copied().unwrap_or(0.0);
    let biz_excl = ctx
        .business_hours_exclusion
        .get(slot_idx)
        .copied()
        .unwrap_or(false);
    let in_sleep_opp = ctx
        .sleep_opportunities
        .get(slot_idx)
        .copied()
        .unwrap_or(false);

    let candidates =
        allowed_actions_for_slot(env, solar_elev, biz_excl, in_sleep_opp, clinical_gates);
    let mut next_beam = Vec::new();
    for node in beam {
        for &action in &candidates {
            if let Some(child) = expand_node(
                node,
                action,
                slot_ms,
                solar_elev,
                target_phi,
                in_sleep_opp,
                osc,
                mel,
                clinical_gates,
                input,
            ) {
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
    let switch_penalty = match node.actions.last().copied() {
        Some(prev) if prev != action => input.weights.switch_penalty,
        _ => 0.0,
    };
    let step_cost = input.weights.phase * (phase_err * phase_err)
        + input.weights.sleep_debt * sleep_penalty
        + amp_barrier
        + switch_penalty;
    step_cost.is_finite().then_some(step_cost)
}

/// Expands one [`BeamNode`] by one 15-minute slot under `action`.
#[allow(clippy::too_many_arguments)]
fn expand_node(
    node: &BeamNode,
    action: ActionType,
    slot_ms: i64,
    solar_elev: f64,
    target_phi: f64,
    in_sleep_opp: bool,
    osc: JfkOscillator,
    mel: MelatoninPk,
    clinical_gates: &ClinicalGateResult,
    input: &SolverInput,
) -> Option<BeamNode> {
    let lux = gated_lux_for_action(node, action, solar_elev, clinical_gates)?;
    let is_asleep = action == ActionType::Sleep;
    let light_drive = JfkOscillator::light_drive(&node.state, lux).ok()?;

    let mel_next = mel.step(&node.state, DT_H, light_drive, 0.0).ok()?;
    let mel_eff = mel.effect(mel_next.melatonin_h2).ok()?;
    let jfk_next = osc
        .step(&node.state, lux, mel_eff, DT_H, Some(is_asleep))
        .ok()?;

    let r_sq = jfk_next.x * jfk_next.x + jfk_next.xc * jfk_next.xc;
    if !r_sq.is_finite() || r_sq < AMPLITUDE_FLOOR_SQ {
        return None;
    }

    let s_next = SleepCaffeine::advance_s(node.state.s, is_asleep, DT_H).ok()?;
    let next_state = EngineState {
        x: jfk_next.x,
        xc: jfk_next.xc,
        n: jfk_next.n,
        s: s_next,
        caffeine_mg_l: node.state.caffeine_mg_l,
        sleep_inertia_w: node.state.sleep_inertia_w,
        melatonin_h1: mel_next.melatonin_h1,
        melatonin_h2: mel_next.melatonin_h2,
        melatonin_h3: mel_next.melatonin_h3,
        phase_sigma_h: node.state.phase_sigma_h,
    };
    let step_cost = compute_step_cost(node, action, &next_state, target_phi, in_sleep_opp, input)?;
    let total_cost = node.cost + step_cost;
    let mut actions = node.actions.clone();
    actions.push(action);
    let mut sleep_pressures = node.sleep_pressures.clone();
    sleep_pressures.push(node.state.s);
    let mut checkpoints = node.checkpoints.clone();
    checkpoints.push(StateCheckpoint {
        timestamp_utc_ms: slot_ms.saturating_add(SLOT_MS),
        state: next_state,
        predicted_cbtmin_ms: 0,
    });
    let mut slot_costs = node.slot_costs.clone();
    slot_costs.push(total_cost);

    Some(BeamNode {
        cost: total_cost,
        state: next_state,
        actions,
        sleep_pressures,
        melatonin_placements: node.melatonin_placements.clone(),
        checkpoints,
        slot_costs,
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
