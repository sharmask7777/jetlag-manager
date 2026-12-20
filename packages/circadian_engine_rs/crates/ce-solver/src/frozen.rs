//! Frozen prefix extraction for mid-trip replanning (`prior_plan`).

use ce_types::{ActionBlock, EngineState, SolverInput};

/// Frozen prefix extracted from `input.prior_plan` before `effective_start_utc_ms`.
#[derive(Debug, Clone)]
pub struct FrozenPrefix {
    /// Primary and overlay blocks from `prior_plan` strictly before `horizon_start_ms`.
    pub blocks: Vec<ActionBlock>,
    /// Initial oscillator/sleep/melatonin state at `horizon_start_ms`, if a matching
    /// checkpoint was found in `prior_plan`.
    pub initial_state: Option<EngineState>,
}

/// Extracts the frozen prefix from `input.prior_plan` up to `horizon_start_ms`.
///
/// Returns an empty prefix with `initial_state: None` when `prior_plan` is absent
/// or `effective_start_utc_ms` is `None`.
#[must_use]
pub fn extract_frozen_prefix(input: &SolverInput, horizon_start_ms: i64) -> FrozenPrefix {
    let Some(prior) = input.prior_plan.as_ref() else {
        return FrozenPrefix {
            blocks: Vec::new(),
            initial_state: None,
        };
    };
    if !input.replan_from_now {
        return FrozenPrefix {
            blocks: Vec::new(),
            initial_state: None,
        };
    }

    let blocks = prior
        .blocks
        .iter()
        .filter(|b| b.end_utc_ms <= horizon_start_ms)
        .cloned()
        .collect();

    let initial_state = prior
        .checkpoints
        .iter()
        .filter(|cp| cp.timestamp_utc_ms <= horizon_start_ms)
        .max_by_key(|cp| cp.timestamp_utc_ms)
        .map(|cp| cp.state);

    FrozenPrefix {
        blocks,
        initial_state,
    }
}

/// Merges `frozen` blocks with newly solved blocks, preserving chronological order.
#[must_use]
pub fn merge_with_frozen(
    frozen: &FrozenPrefix,
    mut solved_blocks: Vec<ActionBlock>,
) -> Vec<ActionBlock> {
    if frozen.blocks.is_empty() {
        return solved_blocks;
    }
    let mut merged = Vec::with_capacity(frozen.blocks.len().saturating_add(solved_blocks.len()));
    merged.extend(frozen.blocks.iter().cloned());
    merged.append(&mut solved_blocks);
    merged.sort_by(|a, b| {
        a.start_utc_ms
            .cmp(&b.start_utc_ms)
            .then_with(|| a.priority.cmp(&b.priority))
            .then_with(|| a.end_utc_ms.cmp(&b.end_utc_ms))
    });
    merged
}
