//! Post-pass smoothing and overlay layering (`NAP`, `CAFFEINE_OK`, `CAFFEINE_CUTOFF`, `MELATONIN`).

use ce_core::clinical_gates::ClinicalGateResult;
use ce_core::context_mask::ContextMask;
use ce_core::sleep_caffeine::SleepCaffeine;
use ce_core::sleep_policy::SleepBudget;
use ce_types::{
    ActionBlock, ActionType, CaffeineMetabolism, ContextEnv, MelatoninMode, NapTier,
    ProfileSnapshot,
};

use crate::stage0::{DAY_MS, HOUR_MS, SLOT_MS};

/// Guidance code attached to every primary `SLEEP` block (FR-10 dark fallback).
pub const SLEEP_DARK_FALLBACK_GUIDANCE: &str = "sleep_dark_fallback";

/// Guidance code for `NAP` overlay blocks.
pub const NAP_GUIDANCE: &str = "nap";

/// Guidance code for `CAFFEINE_OK` overlay blocks (FR-13).
pub const CAFFEINE_OK_GUIDANCE: &str = "caffeine_ok";

/// Guidance code for `CAFFEINE_CUTOFF` point markers (FR-13).
pub const CAFFEINE_CUTOFF_GUIDANCE: &str = "caffeine_cutoff";

/// Guidance code for `MELATONIN` point markers (FR-12).
pub const MELATONIN_GUIDANCE: &str = "melatonin";

/// Minimum duration of a core sleep window (3 hours = 12 slots).
pub const CORE_SLEEP_MIN_MS: i64 = 3 * HOUR_MS;

/// Sleep pressure threshold above which a nap is considered.
pub const HIGH_SLEEP_PRESSURE_THRESHOLD: f64 = 0.65;

/// Sleep pressure threshold above which a 75-minute recovery nap is preferred.
pub const RECOVERY_NAP_PRESSURE_THRESHOLD: f64 = 0.85;

/// Tactical power-nap duration in slots (15 min).
pub const POWER_NAP_SLOTS: usize = 1;

/// Recovery-nap duration in slots (75 min).
pub const RECOVERY_NAP_SLOTS: usize = 5;

/// Minimum pre-sleep caffeine cutoff floor in hours.
pub const CAFFEINE_CUTOFF_FLOOR_H: f64 = 12.0;

/// Minimum duration of a primary action run (60 minutes = 4 slots).
pub const MIN_PRIMARY_RUN_SLOTS: usize = 4;

/// Number of 15-minute slots in a rolling 24-hour sleep budget window.
const ROLLING_SLEEP_WINDOW_SLOTS: usize = 96;

/// Policy context for [`smooth_primary_actions`].
struct SmoothCtx<'a> {
    /// Per-slot context environments.
    contexts: &'a [ContextEnv],
    /// Per-slot sleep-opportunity flags.
    in_sleep_opportunity: &'a [bool],
    /// Per-slot business-hours exclusion flags.
    business_hours_exclusion: &'a [bool],
    /// Continuous sleep slot cap.
    max_cont: usize,
    /// Rolling 24h sleep slot cap.
    max_roll: usize,
}

/// Checks whether `actions` satisfies continuous and rolling 24h sleep caps.
fn sleep_caps_satisfied(actions: &[ActionType], max_cont: usize, max_roll: usize) -> bool {
    let mut cont = 0_usize;
    for (idx, &action) in actions.iter().enumerate() {
        if action == ActionType::Sleep {
            cont = cont.saturating_add(1);
        } else {
            cont = 0;
        }
        if cont > max_cont {
            return false;
        }
        let start = idx.saturating_sub(ROLLING_SLEEP_WINDOW_SLOTS.saturating_sub(1));
        let roll = actions
            .get(start..=idx)
            .map_or(0, |s| s.iter().filter(|a| **a == ActionType::Sleep).count());
        if roll > max_roll {
            return false;
        }
    }
    true
}

/// Checks whether assigning `target` to `[start, end)` is allowed under policy.
fn can_assign_run(
    actions: &[ActionType],
    start: usize,
    end: usize,
    target: ActionType,
    ctx: &SmoothCtx<'_>,
) -> bool {
    if target == ActionType::Sleep {
        for idx in start..end {
            let env = ctx
                .contexts
                .get(idx)
                .copied()
                .unwrap_or(ContextEnv::GroundDay);
            let in_opp = ctx.in_sleep_opportunity.get(idx).copied().unwrap_or(false);
            let biz = ctx
                .business_hours_exclusion
                .get(idx)
                .copied()
                .unwrap_or(false);
            if biz || ContextMask::sleep_forbidden(env) || (!in_opp && env != ContextEnv::InFlight)
            {
                return false;
            }
        }
        let mut trial = actions.to_vec();
        if let Some(slice) = trial.get_mut(start..end) {
            for slot in slice {
                *slot = ActionType::Sleep;
            }
        }
        return sleep_caps_satisfied(&trial, ctx.max_cont, ctx.max_roll);
    }
    true
}

/// Finds the end index (exclusive) of the constant-action run starting at `start`.
fn run_end(actions: &[ActionType], start: usize) -> usize {
    let Some(&head) = actions.get(start) else {
        return start;
    };
    let mut end = start.saturating_add(1);
    while actions.get(end).copied() == Some(head) {
        end = end.saturating_add(1);
    }
    end
}

/// Attempts one smoothing pass merging the first `< 4`-slot fragment that has a legal neighbor.
fn smooth_one_pass(actions: &mut [ActionType], ctx: &SmoothCtx<'_>) -> bool {
    let mut start = 0_usize;
    while start < actions.len() {
        let end = run_end(actions, start);
        let len = end.saturating_sub(start);
        if len < MIN_PRIMARY_RUN_SLOTS {
            let prev = start.checked_sub(1).and_then(|i| actions.get(i).copied());
            let next = actions.get(end).copied();
            let choice = [prev, next]
                .into_iter()
                .flatten()
                .find(|&cand| can_assign_run(actions, start, end, cand, ctx));
            if let Some(target) = choice
                && let Some(slice) = actions.get_mut(start..end)
            {
                for slot in slice {
                    *slot = target;
                }
                return true;
            }
        }
        start = end;
    }
    false
}

/// Merges primary action fragments shorter than 60 minutes (4 slots).
///
/// Neighbor flips respect sleep opportunity, forbidden-context, business-hours,
/// and sleep-budget invariants.
#[must_use]
pub fn smooth_primary_actions(
    actions: &[ActionType],
    contexts: &[ContextEnv],
    in_sleep_opportunity: &[bool],
    business_hours_exclusion: &[bool],
    sleep_budget: SleepBudget,
) -> Vec<ActionType> {
    let mut result = actions.to_vec();
    let ctx = SmoothCtx {
        contexts,
        in_sleep_opportunity,
        business_hours_exclusion,
        max_cont: usize::try_from(sleep_budget.max_continuous_sleep_slots).unwrap_or(0),
        max_roll: usize::try_from(sleep_budget.max_rolling_24h_sleep_slots).unwrap_or(0),
    };
    for _ in 0..result.len() {
        if !smooth_one_pass(&mut result, &ctx) {
            break;
        }
    }
    result
}

/// Maximal run of consecutive `SLEEP` slots of at least 3 hours.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CoreSleepWindow {
    /// Start timestamp in UTC ms.
    pub start_ms: i64,
    /// End timestamp in UTC ms.
    pub end_ms: i64,
}

/// One melatonin dose placed by the solver at `slot_index`.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct MelatoninDosePlacement {
    /// Slot index in `slot_starts_ms`.
    pub slot_index: usize,
    /// Dose in milligrams.
    pub dose_mg: f64,
}

/// Inputs to [`build_post_pass_blocks`].
#[derive(Debug, Clone)]
pub struct PostPassInput<'a> {
    /// Primary per-slot actions.
    pub actions: &'a [ActionType],
    /// Epoch-aligned slot start timestamps (UTC ms).
    pub slot_starts_ms: &'a [i64],
    /// Per-slot sleep pressure `S` values.
    pub sleep_pressures: &'a [f64],
    /// Per-slot context environments from Stage 0.
    pub context_envs: &'a [ContextEnv],
    /// Per-slot solar elevations (degrees) from Stage 0.
    pub solar_elevations_deg: &'a [f64],
    /// Per-slot business-hours exclusion flags.
    pub business_hours_exclusion: &'a [bool],
    /// Melatonin placements from the beam search.
    pub melatonin_placements: &'a [MelatoninDosePlacement],
    /// User profile snapshot.
    pub profile: &'a ProfileSnapshot,
    /// Clinical gate evaluation.
    pub clinical_gates: &'a ClinicalGateResult,
}

/// Returns maximal `SLEEP` runs of at least [`CORE_SLEEP_MIN_MS`].
#[must_use]
pub fn core_sleep_windows(actions: &[ActionType], slot_starts_ms: &[i64]) -> Vec<CoreSleepWindow> {
    let mut windows = Vec::new();
    let mut idx = 0;
    while idx < actions.len() && idx < slot_starts_ms.len() {
        if actions.get(idx).copied() != Some(ActionType::Sleep) {
            idx = idx.saturating_add(1);
            continue;
        }
        let start_idx = idx;
        while idx < actions.len() && actions.get(idx).copied() == Some(ActionType::Sleep) {
            idx = idx.saturating_add(1);
        }
        let Some(&start_ms) = slot_starts_ms.get(start_idx) else {
            continue;
        };
        let end_idx = idx.saturating_sub(1);
        let Some(&last_start_ms) = slot_starts_ms.get(end_idx) else {
            continue;
        };
        let end_ms = last_start_ms.saturating_add(SLOT_MS);
        if end_ms.saturating_sub(start_ms) >= CORE_SLEEP_MIN_MS {
            windows.push(CoreSleepWindow { start_ms, end_ms });
        }
    }
    windows
}

/// Converts per-slot primary actions into contiguous `priority = 1` [`ActionBlock`]s.
#[must_use]
pub fn build_primary_blocks(
    actions: &[ActionType],
    slot_starts_ms: &[i64],
    context_envs: &[ContextEnv],
    solar_elevations_deg: &[f64],
) -> Vec<ActionBlock> {
    build_primary_blocks_with_cap(
        actions,
        slot_starts_ms,
        context_envs,
        solar_elevations_deg,
        10_000.0,
    )
}

/// Converts per-slot primary actions into contiguous `priority = 1` [`ActionBlock`]s,
/// clamping `SeekLight` maximum illuminance to `max_prescribed_lux`.
#[must_use]
pub fn build_primary_blocks_with_cap(
    actions: &[ActionType],
    slot_starts_ms: &[i64],
    context_envs: &[ContextEnv],
    solar_elevations_deg: &[f64],
    max_prescribed_lux: f64,
) -> Vec<ActionBlock> {
    let mut blocks = Vec::new();
    let mut idx = 0;
    while idx < actions.len() && idx < slot_starts_ms.len() {
        let Some(&action) = actions.get(idx) else {
            break;
        };
        let context_env = context_envs
            .get(idx)
            .copied()
            .unwrap_or(ContextEnv::GroundDay);
        let start_idx = idx;
        while idx < actions.len()
            && actions.get(idx).copied() == Some(action)
            && context_envs
                .get(idx)
                .copied()
                .unwrap_or(ContextEnv::GroundDay)
                == context_env
        {
            idx = idx.saturating_add(1);
        }
        let Some(&start_ms) = slot_starts_ms.get(start_idx) else {
            continue;
        };
        let Some(&last_start_ms) = slot_starts_ms.get(idx.saturating_sub(1)) else {
            continue;
        };
        let end_ms = last_start_ms.saturating_add(SLOT_MS);
        let guidance_code = if action == ActionType::Sleep {
            SLEEP_DARK_FALLBACK_GUIDANCE.to_owned()
        } else {
            String::new()
        };
        let elev = solar_elevations_deg.get(start_idx).copied().unwrap_or(0.0);
        let (target_lux_min, target_lux_max) =
            primary_lux_range(action, context_env, elev, max_prescribed_lux);
        blocks.push(ActionBlock {
            action_type: action,
            start_utc_ms: start_ms,
            end_utc_ms: end_ms,
            context_env,
            priority: 1,
            target_lux_min,
            target_lux_max,
            dose_mg_min: None,
            dose_mg_max: None,
            eyewear_mode: None,
            melatonin_mode: None,
            nap_tier: None,
            guidance_code,
        });
    }
    blocks
}

/// Computes `(target_lux_min, target_lux_max)` for a primary block, respecting
/// `max_prescribed_lux` for `SeekLight`.
#[allow(clippy::as_conversions, clippy::cast_possible_truncation)]
fn primary_lux_range(
    action: ActionType,
    context_env: ContextEnv,
    elev: f64,
    max_prescribed_lux: f64,
) -> (Option<i32>, Option<i32>) {
    if action == ActionType::Sleep {
        return (None, None);
    }
    ContextMask::lux_bounds(context_env, elev)
        .ok()
        .map_or((Some(0), Some(500)), |b| {
            let max_lux = if action == ActionType::SeekLight {
                b.max_lux.min(max_prescribed_lux)
            } else {
                b.max_lux
            };
            let min_lux = b.min_lux.min(max_lux);
            (Some(min_lux as i32), Some(max_lux as i32))
        })
}

/// Builds all primary (`priority = 1`) and overlay (`priority = 2`) [`ActionBlock`]s
/// for a solved slot trajectory.
#[must_use]
pub fn build_post_pass_blocks(input: &PostPassInput<'_>) -> Vec<ActionBlock> {
    let mut blocks = build_primary_blocks_with_cap(
        input.actions,
        input.slot_starts_ms,
        input.context_envs,
        input.solar_elevations_deg,
        input.clinical_gates.max_prescribed_lux,
    );
    let core_sleeps = core_sleep_windows(input.actions, input.slot_starts_ms);

    add_nap_overlays(input, &mut blocks);
    add_caffeine_overlays(input, &core_sleeps, &mut blocks);
    add_melatonin_overlays(input, &mut blocks);

    blocks.sort_by(|a, b| {
        a.start_utc_ms
            .cmp(&b.start_utc_ms)
            .then_with(|| a.priority.cmp(&b.priority))
            .then_with(|| a.end_utc_ms.cmp(&b.end_utc_ms))
    });
    blocks
}

/// Adds `NAP` overlay blocks when `use_naps` is enabled and sleep pressure exceeds
/// [`HIGH_SLEEP_PRESSURE_THRESHOLD`], emitting 30-min power or 90-min recovery naps.
fn add_nap_overlays(input: &PostPassInput<'_>, blocks: &mut Vec<ActionBlock>) {
    if !input.profile.use_naps {
        return;
    }
    let n = input
        .actions
        .len()
        .min(input.slot_starts_ms.len())
        .min(input.sleep_pressures.len());
    let mut idx = 0;
    while idx < n {
        if let Some((block, advance)) = try_build_nap_overlay(input, idx, n) {
            blocks.push(block);
            idx = idx.saturating_add(advance);
        } else {
            idx = idx.saturating_add(1);
        }
    }
}

/// Checks if `[idx, idx + span)` is eligible for a `NAP` overlay.
fn nap_span_allowed(input: &PostPassInput<'_>, idx: usize, span: usize, n: usize) -> bool {
    if idx.saturating_add(span) > n {
        return false;
    }
    (idx..idx.saturating_add(span)).all(|k| {
        let act = input.actions.get(k).copied();
        let biz = input
            .business_hours_exclusion
            .get(k)
            .copied()
            .unwrap_or(false);
        let env = input
            .context_envs
            .get(k)
            .copied()
            .unwrap_or(ContextEnv::GroundDay);
        act != Some(ActionType::Sleep) && !biz && !ContextMask::sleep_forbidden(env)
    })
}

/// Builds a single `NAP` overlay block at `idx` if eligible.
fn try_build_nap_overlay(
    input: &PostPassInput<'_>,
    idx: usize,
    n: usize,
) -> Option<(ActionBlock, usize)> {
    let s_val = input.sleep_pressures.get(idx).copied().unwrap_or(0.0);
    if s_val <= HIGH_SLEEP_PRESSURE_THRESHOLD {
        return None;
    }
    let (span_slots, nap_tier) =
        if s_val > RECOVERY_NAP_PRESSURE_THRESHOLD && nap_span_allowed(input, idx, 6, n) {
            (6_usize, NapTier::Recovery75Min)
        } else if nap_span_allowed(input, idx, 2, n) {
            (2_usize, NapTier::Power15Min)
        } else {
            return None;
        };
    let start_ms = input.slot_starts_ms.get(idx).copied()?;
    let end_ms = start_ms.saturating_add(i64::try_from(span_slots).ok()?.saturating_mul(SLOT_MS));
    let context_env = input
        .context_envs
        .get(idx)
        .copied()
        .unwrap_or(ContextEnv::GroundDay);
    let block = ActionBlock {
        action_type: ActionType::Nap,
        start_utc_ms: start_ms,
        end_utc_ms: end_ms,
        context_env,
        priority: 2,
        target_lux_min: None,
        target_lux_max: None,
        dose_mg_min: None,
        dose_mg_max: None,
        eyewear_mode: None,
        melatonin_mode: None,
        nap_tier: Some(nap_tier),
        guidance_code: NAP_GUIDANCE.to_owned(),
    };
    Some((block, 12_usize.max(span_slots)))
}

/// Computes the pre-sleep caffeine cutoff in milliseconds.
///
/// General profiles use the FR-13 6-hour floor (`SleepCaffeine::MINIMUM_CUTOFF_H`).
/// CYP1A2-inhibited and pregnancy profiles enforce the 12-hour floor
/// (`CAFFEINE_CUTOFF_FLOOR_H`).
#[must_use]
pub fn caffeine_cutoff_ms(metabolism: CaffeineMetabolism, body_weight_kg: f64) -> i64 {
    let dose_mg = (0.6 * body_weight_kg).clamp(40.0, 200.0);
    let floor_h = match metabolism {
        CaffeineMetabolism::Cyp1a2Inhibited | CaffeineMetabolism::Pregnancy => {
            CAFFEINE_CUTOFF_FLOOR_H
        }
        CaffeineMetabolism::Fast | CaffeineMetabolism::Normal | CaffeineMetabolism::Slow => {
            SleepCaffeine::MINIMUM_CUTOFF_H
        }
    };
    let cutoff_h = SleepCaffeine::fr13_cutoff_h(dose_mg, metabolism, body_weight_kg, 0.25)
        .unwrap_or(floor_h)
        .max(floor_h);
    #[allow(clippy::as_conversions, clippy::cast_possible_truncation)]
    let ms = (cutoff_h * 3_600_000.0).round() as i64;
    ms
}

/// Floors `ts_ms` down to the nearest 15-minute slot boundary.
const fn align_down_slot(ts_ms: i64) -> i64 {
    ts_ms.div_euclid(SLOT_MS).saturating_mul(SLOT_MS)
}

/// Adds `CAFFEINE_OK` and `CAFFEINE_CUTOFF` overlays respecting `profile.use_caffeine`
/// and the rolling 24 h cap.
fn add_caffeine_overlays(
    input: &PostPassInput<'_>,
    core_sleeps: &[CoreSleepWindow],
    blocks: &mut Vec<ActionBlock>,
) {
    if !input.profile.use_caffeine {
        return;
    }
    let cutoff_ms = caffeine_cutoff_ms(
        input.profile.caffeine_metabolism,
        input.profile.body_weight_kg,
    );
    let dose_mg = (0.6 * input.profile.body_weight_kg).clamp(40.0, 200.0);
    let cap_mg = input.clinical_gates.daily_caffeine_cap_mg;
    let mut placed_doses: Vec<(i64, f64)> = Vec::new();

    for window in core_sleeps {
        let cutoff_at = align_down_slot(window.start_ms.saturating_sub(cutoff_ms));
        if let Some(&first_slot) = input.slot_starts_ms.first()
            && cutoff_at >= first_slot
            && let Ok(cutoff_idx) = input.slot_starts_ms.binary_search(&cutoff_at)
            && let Some(&cutoff_env) = input.context_envs.get(cutoff_idx)
        {
            blocks.push(ActionBlock {
                action_type: ActionType::CaffeineCutoff,
                start_utc_ms: cutoff_at,
                end_utc_ms: cutoff_at,
                context_env: cutoff_env,
                priority: 2,
                target_lux_min: None,
                target_lux_max: None,
                dose_mg_min: None,
                dose_mg_max: None,
                eyewear_mode: None,
                melatonin_mode: None,
                nap_tier: None,
                guidance_code: CAFFEINE_CUTOFF_GUIDANCE.to_owned(),
            });

            try_place_caffeine_ok(
                input,
                first_slot,
                cutoff_at,
                dose_mg,
                cap_mg,
                &mut placed_doses,
                blocks,
            );
        }
    }
}

/// Attempts to place a single `CAFFEINE_OK` window 2 hours before `cutoff_at`.
#[allow(clippy::too_many_arguments)]
fn try_place_caffeine_ok(
    input: &PostPassInput<'_>,
    first_slot: i64,
    cutoff_at: i64,
    dose_mg: f64,
    cap_mg: f64,
    placed_doses: &mut Vec<(i64, f64)>,
    blocks: &mut Vec<ActionBlock>,
) {
    let caf_start = cutoff_at.saturating_sub(2 * HOUR_MS);
    let caf_end = caf_start.saturating_add(HOUR_MS);
    let horizon_end = input
        .slot_starts_ms
        .last()
        .copied()
        .map_or(first_slot, |t| t.saturating_add(SLOT_MS));
    if caf_start >= first_slot
        && caf_end <= horizon_end
        && let Ok(slot_idx) = input.slot_starts_ms.binary_search(&caf_start)
        && input.actions.get(slot_idx).copied() != Some(ActionType::Sleep)
        && let Some(&caf_env) = input.context_envs.get(slot_idx)
    {
        let rolling = placed_doses
            .iter()
            .filter(|(t, _)| caf_start.saturating_sub(*t) < DAY_MS)
            .map(|(_, mg)| *mg)
            .sum::<f64>();
        if rolling + dose_mg <= cap_mg {
            placed_doses.push((caf_start, dose_mg));
            blocks.push(ActionBlock {
                action_type: ActionType::CaffeineOk,
                start_utc_ms: caf_start,
                end_utc_ms: caf_end,
                context_env: caf_env,
                priority: 2,
                target_lux_min: None,
                target_lux_max: None,
                dose_mg_min: Some(dose_mg),
                dose_mg_max: Some(dose_mg),
                eyewear_mode: None,
                melatonin_mode: None,
                nap_tier: None,
                guidance_code: CAFFEINE_OK_GUIDANCE.to_owned(),
            });
        }
    }
}

/// Adds `MELATONIN` point markers from `melatonin_placements` when permitted.
fn add_melatonin_overlays(input: &PostPassInput<'_>, blocks: &mut Vec<ActionBlock>) {
    if !input.clinical_gates.effective_use_melatonin {
        return;
    }
    for placement in input.melatonin_placements {
        if placement.dose_mg <= 0.0 || !placement.dose_mg.is_finite() {
            continue;
        }
        let Some(&start_ms) = input.slot_starts_ms.get(placement.slot_index) else {
            continue;
        };
        let context_env = input
            .context_envs
            .get(placement.slot_index)
            .copied()
            .unwrap_or(ContextEnv::GroundDay);
        if ContextMask::melatonin_forbidden(context_env) {
            continue;
        }
        let mode = if placement.dose_mg >= 2.0 {
            MelatoninMode::Soporific
        } else {
            MelatoninMode::Chronobiotic
        };
        blocks.push(ActionBlock {
            action_type: ActionType::Melatonin,
            start_utc_ms: start_ms,
            end_utc_ms: start_ms,
            context_env,
            priority: 2,
            target_lux_min: None,
            target_lux_max: None,
            dose_mg_min: Some(placement.dose_mg),
            dose_mg_max: Some(placement.dose_mg),
            eyewear_mode: None,
            melatonin_mode: Some(mode),
            nap_tier: None,
            guidance_code: MELATONIN_GUIDANCE.to_owned(),
        });
    }
}
