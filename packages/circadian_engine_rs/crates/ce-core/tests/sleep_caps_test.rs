//! Tests for the shared continuous / rolling-24 h sleep-cap counter.

use ce_core::sleep_policy::{SleepCapViolation, sleep_cap_violation};
use ce_types::ActionType;

#[test]
fn continuous_cap_counts_only_core_sleep() {
    // `NAP` is not a core SLEEP run: it resets the continuous run, so
    // SLEEP+SLEEP+NAP+SLEEP never exceeds a continuous cap of 2.
    let actions = [
        ActionType::Sleep,
        ActionType::Sleep,
        ActionType::Nap,
        ActionType::Sleep,
    ];
    assert_eq!(sleep_cap_violation(&actions, 2, i32::MAX), None);
}

#[test]
fn continuous_cap_rejects_three_core_sleep_slots() {
    let actions = [ActionType::Sleep; 3];
    assert_eq!(
        sleep_cap_violation(&actions, 2, i32::MAX),
        Some(SleepCapViolation::Continuous {
            at_index: 2,
            run_slots: 3,
        })
    );
}

#[test]
fn rolling_cap_counts_sleep_and_nap_in_the_trailing_window() {
    // Seven sleeping slots (SLEEP and NAP mixed) exceed a rolling cap of 6
    // even though no core SLEEP run is longer than one slot.
    let actions = [
        ActionType::Sleep,
        ActionType::Nap,
        ActionType::Sleep,
        ActionType::Nap,
        ActionType::Sleep,
        ActionType::Nap,
        ActionType::Sleep,
    ];
    assert_eq!(
        sleep_cap_violation(&actions, i32::MAX, 6),
        Some(SleepCapViolation::Rolling24h {
            at_index: 6,
            window_slots: 7,
        })
    );
}

#[test]
fn generous_caps_accept_sleeping_slots() {
    let actions = [ActionType::Sleep, ActionType::Nap, ActionType::Sleep];
    assert_eq!(sleep_cap_violation(&actions, i32::MAX, i32::MAX), None);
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
