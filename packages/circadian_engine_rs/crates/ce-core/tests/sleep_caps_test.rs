//! Tests for the shared continuous / rolling-24 h sleep-cap counter.

use ce_core::sleep_policy::{SleepCapViolation, sleep_cap_violation};
use ce_types::ActionType;

/// Mixed trajectory used across the cap tests: `SLEEP, NAP, SLEEP, NEUTRAL` then
/// a long `SLEEP` tail.
fn mixed_actions() -> Vec<ActionType> {
    let mut actions = vec![
        ActionType::Sleep,
        ActionType::Nap,
        ActionType::Sleep,
        ActionType::Neutral,
    ];
    actions.extend(std::iter::repeat_n(ActionType::Sleep, 100));
    actions
}

#[test]
fn continuous_cap_counts_sleep_and_nap_as_one_run() {
    // `SLEEP + NAP + SLEEP` is a single run because both actions are sleeping.
    assert_eq!(
        sleep_cap_violation(&mixed_actions(), 2, i32::MAX),
        Some(SleepCapViolation::Continuous {
            at_index: 2,
            run_slots: 3,
        })
    );
}

#[test]
fn rolling_cap_counts_sleep_and_nap_in_the_trailing_window() {
    // The three sleeping slots before the neutral slot plus the three after it
    // exceed a rolling cap of 6 at index 7.
    assert_eq!(
        sleep_cap_violation(&mixed_actions(), i32::MAX, 6),
        Some(SleepCapViolation::Rolling24h {
            at_index: 7,
            window_slots: 7,
        })
    );
}

#[test]
fn generous_caps_accept_the_trajectory() {
    assert_eq!(
        sleep_cap_violation(&mixed_actions(), i32::MAX, i32::MAX),
        None
    );
}

#[test]
fn empty_slice_has_no_violation() {
    assert_eq!(sleep_cap_violation(&[], 0, 0), None);
}

#[test]
fn rolling_window_is_exactly_the_trailing_96_slots() {
    // Two sleeping slots 95 slots apart share one 96-slot window.
    let mut overlapping = vec![ActionType::Sleep];
    overlapping.extend(std::iter::repeat_n(ActionType::Neutral, 94));
    overlapping.push(ActionType::Sleep);
    assert_eq!(
        sleep_cap_violation(&overlapping, i32::MAX, 1),
        Some(SleepCapViolation::Rolling24h {
            at_index: 95,
            window_slots: 2,
        })
    );

    // At 96 slots apart the first sleep has just left the window.
    let mut expired = vec![ActionType::Sleep];
    expired.extend(std::iter::repeat_n(ActionType::Neutral, 95));
    expired.push(ActionType::Sleep);
    assert_eq!(sleep_cap_violation(&expired, i32::MAX, 1), None);
}
