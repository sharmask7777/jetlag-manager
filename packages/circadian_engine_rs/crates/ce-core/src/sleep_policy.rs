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
/// `home_local(slot_mid_ms) - target_delta_h * 60 min` (design §5.2). The
/// Euclidean wrap is computed from an exact integer decomposition; only an
/// astronomically large shift falls back to a floating-point remainder
/// (`f64::rem_euclid`), and a non-finite shift is outside the window.
///
/// The wrap keeps an elapsed time that rounds to a full day at the end of the
/// day instead of clamping it to zero: an instant a hair below midnight is
/// outside the window, not inside it. That is an intentional correctness fix -
/// the removed `elapsed == day` clamp fired on the rounding artifact of
/// `f64::rem_euclid` and reported such instants as inside every window (pinned
/// by `tests::hair_below_midnight_is_outside_the_window`).
#[must_use]
#[allow(
    clippy::cast_precision_loss,
    clippy::cast_possible_truncation,
    clippy::as_conversions,
    clippy::float_cmp
)]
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
    let target_ms_f = f64::from(target_sleep_min) * (MINUTE_MS as f64);
    let shifted_ms = local_ms - start_ms;
    if !shifted_ms.is_finite() {
        return false;
    }
    // Euclidean wrap without f64 `%`: Kani 0.68 lowers a float remainder to
    // CBMC's integer `mod`, which CBMC ignores for float bit-vectors, so a
    // `%`-based wrap cannot be verified. The integral part wraps exactly in
    // i128; the fractional part only moves the window's end boundary, so the
    // comparison is decided exactly.
    let whole_ms = shifted_ms as i128;
    if whole_ms == i128::MAX || whole_ms == i128::MIN {
        // Beyond i128's exact cast range (an astronomically large shift):
        // keep the original floating-point wrap.
        return shifted_ms.rem_euclid(day_ms) < target_ms_f;
    }
    let frac_ms = shifted_ms - (whole_ms as f64);
    let day = i128::from(DAY_MS);
    let wrapped_ms = whole_ms.rem_euclid(day);
    let target_ms = i128::from(target_sleep_min).saturating_mul(i128::from(MINUTE_MS));
    if wrapped_ms == 0 && frac_ms < 0.0 {
        // `wrapped + frac` is just below a full day: inside the window only if
        // the window itself is longer than a day.
        return target_ms >= day;
    }
    wrapped_ms < target_ms || (wrapped_ms == target_ms && frac_ms < 0.0)
}

#[cfg(test)]
mod tests {
    //! Equivalence tests for the `%`-free Euclidean wrap.

    #![allow(clippy::arithmetic_side_effects, clippy::float_cmp)]

    use super::*;

    /// The pre-refactor implementation. Its `f64::rem_euclid` is exact in
    /// native Rust; Kani 0.68 mis-models it, which is why the shipped wrap no
    /// longer uses `%`.
    #[allow(clippy::cast_precision_loss, clippy::as_conversions, clippy::float_cmp)]
    fn reference(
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

    /// Asserts the shipped wrap and the f64 remainder agree for one input tuple.
    fn assert_same(slot_mid_ms: i64, home: i32, start: i32, target: i32, delta: f64) {
        assert_eq!(
            is_in_sleep_opportunity(slot_mid_ms, home, start, target, delta),
            reference(slot_mid_ms, home, start, target, delta),
            "slot={slot_mid_ms} home={home} start={start} target={target} delta={delta}"
        );
    }

    /// Fractional, exact-grid, huge and non-finite target shifts.
    const DELTAS: [f64; 12] = [
        0.0,
        0.1,
        -0.1,
        5.5,
        -8.0,
        1.37,
        -11.999,
        12.0,
        -12.0,
        1e300,
        f64::INFINITY,
        f64::NAN,
    ];

    /// The slot nearest the window's end boundary for one window and shift.
    #[allow(clippy::cast_possible_truncation, clippy::as_conversions)]
    fn boundary_slot(start: i32, target: i32, home: i32, delta: f64) -> i64 {
        (f64::from(start + target - home) * 60_000.0 + delta * 3_600_000.0) as i64
    }

    /// Asserts agreement at the boundary, a few milliseconds on each side, and
    /// a day away from it.
    fn check_boundary(start: i32, target: i32, home: i32, delta: f64) {
        let slot = boundary_slot(start, target, home, delta);
        for step in [-2_i64, -1, 0, 1, 2] {
            assert_same(slot.saturating_add(step), home, start, target, delta);
        }
        if let Some(prev) = slot.checked_sub(DAY_MS) {
            assert_same(prev, home, start, target, delta);
        }
        if let Some(next) = slot.checked_add(DAY_MS) {
            assert_same(next, home, start, target, delta);
        }
    }

    /// Both wraps agree around the window boundary, where the fractional part
    /// of the shift decides the boundary.
    #[test]
    fn wrap_matches_at_window_boundary() {
        let windows = [
            (0_i32, 240_i32),
            (1, 480),
            (359, 480),
            (1380, 720),
            (1439, 240),
        ];
        for &home in &[-720_i32, -480, 0, 330, 840] {
            for &(start, target) in &windows {
                for &delta in &DELTAS {
                    check_boundary(start, target, home, delta);
                }
            }
        }
    }

    /// Both wraps agree at the i64 extremes and for non-finite shifts.
    #[test]
    fn wrap_matches_at_extremes() {
        let extremes = [
            i64::MIN,
            i64::MIN + 1,
            -DAY_MS,
            -1,
            0,
            1,
            DAY_MS,
            i64::MAX - 1,
            i64::MAX,
        ];
        for &slot in &extremes {
            for &home in &[-720_i32, 840] {
                for &delta in &DELTAS {
                    assert_same(slot, home, 0, 480, delta);
                    assert_same(slot, home, 1439, 720, delta);
                }
            }
        }
    }

    /// The exact wrap pins both fractional branches.
    ///
    /// `1/256 h` is `14_062.5 ms`, so these slots put the shifted instant half
    /// a millisecond below an integer boundary - the only way a negative
    /// fraction reaches the special cases.
    #[test]
    fn wrap_decides_fractional_branches() {
        // shifted = -0.5 ms: `wrapped == 0` and the fraction is below it, so
        // the instant is at the end of the day, outside the window.
        assert_same(14_062, 0, 0, 480, 1.0 / 256.0);
        // shifted = 480 min - 0.5 ms (mod 24 h): `wrapped == target` and only
        // the negative fraction keeps it inside the window.
        assert_same(-57_585_938, 0, 0, 480, 1.0 / 256.0);
    }

    /// An instant a hair below a day multiple is outside the window.
    ///
    /// The removed `elapsed == day` clamp fired here: `f64::rem_euclid` of a
    /// tiny negative shift returns `day - tiny`, which rounds up to exactly
    /// `day`, and the clamp mapped that to zero - inside every window. The
    /// exact wrap keeps it at the end of the day. This is the fixed behavior.
    #[test]
    #[allow(clippy::cast_precision_loss, clippy::as_conversions)]
    fn hair_below_midnight_is_outside_the_window() {
        let delta_h = 1e-16_f64; // about 0.4 ns of shift
        let day = DAY_MS as f64;
        let old_elapsed = (-(delta_h * 3_600_000.0)).rem_euclid(day);
        assert_eq!(old_elapsed, day, "rem_euclid rounds up to a full day here");
        assert!(!is_in_sleep_opportunity(0, 0, 0, 480, delta_h));
    }
}
