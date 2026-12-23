//! Sleep window validation, budget derivation, and sleep-opportunity membership.

use ce_types::{ActionType, EngineError};

/// Minimum accepted habitual sleep-window duration (4 h, design §5.1).
pub const MIN_HABITUAL_SLEEP_MIN: i32 = 240;

/// Maximum accepted habitual sleep-window duration (12 h, design §5.1).
pub const MAX_HABITUAL_SLEEP_MIN: i32 = 720;

/// Minimum planned daily sleep target after clamping (6 h, design §5.1).
pub const MIN_TARGET_SLEEP_MIN: i32 = 360;

/// Maximum planned daily sleep target after clamping (9.5 h, design §5.1).
pub const MAX_TARGET_SLEEP_MIN: i32 = 570;

/// 15-minute slot grid used for continuous and rolling sleep caps.
pub const SLEEP_POLICY_SLOT_MS: i64 = 900_000;

/// Trailing 24 h rolling sleep window length in 15-minute slots.
pub const ROLLING_SLEEP_WINDOW_SLOTS: i32 = 96;

/// Milliseconds per minute.
const MINUTE_MS: i64 = 60_000;

/// Milliseconds per hour.
const HOUR_MS: i64 = 3_600_000;

/// Milliseconds per 24-hour day.
const DAY_MS: i64 = 24 * HOUR_MS;

/// Minutes per 24-hour day.
const MINUTES_PER_DAY: i32 = 1440;

/// Euclidean modulo into `[0, 1440)`.
const fn wrap_day(minutes: i32) -> i32 {
    minutes.rem_euclid(MINUTES_PER_DAY)
}

/// Habitual sleep-window width in minutes, wrapping past midnight.
///
/// Equal endpoints yield 0. Endpoints are expected in `[0, 1439]`; use
/// [`is_valid_sleep_window`] for validation.
#[must_use]
pub const fn habitual_sleep_duration_min(sleep_start_min: i32, sleep_end_min: i32) -> i32 {
    wrap_day(sleep_end_min.saturating_sub(sleep_start_min))
}

/// Whether `[sleep_start_min, sleep_end_min)` wraps to a valid 4–12 h window.
///
/// Both endpoints must lie in `[0, 1439]`; duration is computed modulo 24 h so
/// windows may cross midnight. Equal endpoints (duration 0) are invalid.
#[must_use]
pub const fn is_valid_sleep_window(sleep_start_min: i32, sleep_end_min: i32) -> bool {
    if sleep_start_min < 0 || sleep_start_min >= MINUTES_PER_DAY {
        return false;
    }
    if sleep_end_min < 0 || sleep_end_min >= MINUTES_PER_DAY {
        return false;
    }
    let duration = habitual_sleep_duration_min(sleep_start_min, sleep_end_min);
    duration >= MIN_HABITUAL_SLEEP_MIN && duration <= MAX_HABITUAL_SLEEP_MIN
}

/// Hard sleep-duration bounds derived from the profile's target sleep.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SleepBudget {
    /// Clamped daily sleep target in minutes.
    pub target_sleep_min: i32,
    /// Maximum continuous core sleep in 15-minute slots.
    pub max_continuous_sleep_slots: i32,
    /// Maximum rolling 24 h sleep in 15-minute slots.
    pub max_rolling_24h_sleep_slots: i32,
}

impl SleepBudget {
    /// Continuous core-sleep cap in milliseconds (`max_continuous_sleep_slots`).
    #[must_use]
    pub fn max_continuous_sleep_ms(self) -> i64 {
        i64::from(self.max_continuous_sleep_slots).saturating_mul(SLEEP_POLICY_SLOT_MS)
    }

    /// Rolling 24 h sleep cap in milliseconds (`max_rolling_24h_sleep_slots`).
    #[must_use]
    pub fn max_rolling_24h_sleep_ms(self) -> i64 {
        i64::from(self.max_rolling_24h_sleep_slots).saturating_mul(SLEEP_POLICY_SLOT_MS)
    }
}

/// Builds the validated sleep budget for a profile sleep window.
///
/// # Errors
///
/// Returns [`EngineError::InvalidArgument`] unless [`is_valid_sleep_window`]
/// accepts the endpoints.
pub fn sleep_budget_for_window(
    sleep_start_min: i32,
    sleep_end_min: i32,
) -> Result<SleepBudget, EngineError> {
    if !is_valid_sleep_window(sleep_start_min, sleep_end_min) {
        return Err(EngineError::InvalidArgument);
    }
    let habitual = habitual_sleep_duration_min(sleep_start_min, sleep_end_min);
    let target = habitual.clamp(MIN_TARGET_SLEEP_MIN, MAX_TARGET_SLEEP_MIN);
    let slot_minutes = 15;
    let max_continuous_cap_min = 600;
    let max_rolling_cap_min = 660;
    Ok(SleepBudget {
        target_sleep_min: target,
        max_continuous_sleep_slots: max_continuous_cap_min.min(target.saturating_add(90))
            / slot_minutes,
        max_rolling_24h_sleep_slots: max_rolling_cap_min.min(target.saturating_add(120))
            / slot_minutes,
    })
}

/// A sleep-cap breach found by [`sleep_cap_violation`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SleepCapViolation {
    /// A contiguous run of core `SLEEP` slots exceeded the continuous cap.
    Continuous {
        /// Slot index of the slot that pushed the run over the cap.
        at_index: usize,
        /// Length of the `SLEEP` run ending at `at_index`, in 15-minute slots.
        run_slots: i32,
    },
    /// A trailing 24 h window exceeded the rolling sleep cap.
    Rolling24h {
        /// Slot index of the slot that pushed the window over the cap.
        at_index: usize,
        /// Sleeping slots in the trailing [`ROLLING_SLEEP_WINDOW_SLOTS`] window ending at `at_index`.
        window_slots: i32,
    },
}

/// Whether `action` is a sleeping slot (`SLEEP` or `NAP`).
///
/// Both count toward the rolling 24 h sleep window; only `SLEEP` extends a
/// continuous core-sleep run (a `NAP` resets it).
#[must_use]
pub const fn is_sleeping_action(action: ActionType) -> bool {
    matches!(action, ActionType::Sleep | ActionType::Nap)
}

/// Returns the first sleep-cap violation in `slot_actions`, if any.
///
/// In a single pass, consecutive [`ActionType::Sleep`] slots are counted as
/// the current continuous core-sleep run and checked against
/// `max_continuous_slots`; any other action, `NAP` included, resets that run.
/// Sleeping slots ([`is_sleeping_action`], `SLEEP` or `NAP`) are counted in
/// the trailing [`ROLLING_SLEEP_WINDOW_SLOTS`]-slot window and checked against
/// `max_rolling_24h_slots`. At each slot the continuous cap is checked first.
/// Counts saturate, so extreme inputs never overflow.
#[must_use]
pub fn sleep_cap_violation(
    slot_actions: &[ActionType],
    max_continuous_slots: i32,
    max_rolling_24h_slots: i32,
) -> Option<SleepCapViolation> {
    let window = usize::try_from(ROLLING_SLEEP_WINDOW_SLOTS).unwrap_or(usize::MAX);
    let mut run_slots: i32 = 0;
    let mut window_slots: i32 = 0;
    for (at_index, &action) in slot_actions.iter().enumerate() {
        if action == ActionType::Sleep {
            run_slots = run_slots.saturating_add(1);
        } else {
            run_slots = 0;
        }
        if is_sleeping_action(action) {
            window_slots = window_slots.saturating_add(1);
        }
        if run_slots > max_continuous_slots {
            return Some(SleepCapViolation::Continuous {
                at_index,
                run_slots,
            });
        }
        if let Some(exit_index) = at_index.checked_sub(window)
            && let Some(&exiting) = slot_actions.get(exit_index)
            && is_sleeping_action(exiting)
        {
            window_slots = window_slots.saturating_sub(1);
        }
        if window_slots > max_rolling_24h_slots {
            return Some(SleepCapViolation::Rolling24h {
                at_index,
                window_slots,
            });
        }
    }
    None
}

/// Whether `slot_mid_ms` lies inside the shifted sleep opportunity.
///
/// The target local clock at the slot midpoint is
/// `home_local(slot_mid_ms) - target_delta_h * 60 min` (design §5.2).
#[must_use]
#[allow(clippy::cast_precision_loss, clippy::as_conversions, clippy::float_cmp)]
pub fn is_in_sleep_opportunity(
    slot_mid_ms: i64,
    home_offset_min: i32,
    sleep_start_min: i32,
    target_sleep_min: i32,
    target_delta_h: f64,
) -> bool {
    let local_ms = (slot_mid_ms as f64) + f64::from(home_offset_min) * (MINUTE_MS as f64)
        - target_delta_h * (HOUR_MS as f64);
    let start_ms = f64::from(sleep_start_min) * (MINUTE_MS as f64);
    let day_ms = DAY_MS as f64;
    let mut elapsed_ms = (local_ms - start_ms).rem_euclid(day_ms);
    if elapsed_ms == 0.0 {
        elapsed_ms = 0.0;
    }
    if elapsed_ms == day_ms {
        elapsed_ms = 0.0;
    }
    elapsed_ms < f64::from(target_sleep_min) * (MINUTE_MS as f64)
}
