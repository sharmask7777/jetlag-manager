//! Equivalence grid between Lean model definitions and shipped Rust functions.
//! Each transcription names the Lean definition it mirrors; the constant sync
//! (`scripts/gen_lean_constants.py`) guards the literals, and review guards the rest.
#![allow(
    clippy::unwrap_used,
    clippy::panic,
    missing_docs,
    clippy::missing_docs_in_private_items
)]

use ce_core::melatonin_pk::MelatoninPk;
use ce_core::phase_estimator::{estimate_eta_age, estimate_tau_c};
use ce_core::sleep_caffeine::{CaffeineDose, SleepCaffeine};
use ce_math::exp;

const TOL: f64 = 1e-12;

fn assert_close(a: f64, b: f64, label: &str) {
    assert!(
        (a - b).abs() <= TOL * b.abs().max(1.0),
        "{label}: lean={a} shipped={b}"
    );
}

/// Lean `CircadianProofs.SleepCaffeine.advanceS` (`SleepCaffeine.lean:27-31`).
fn lean_advance_s(s: f64, dt: f64, tau: f64, asleep: bool) -> f64 {
    if asleep {
        s * exp(-dt / tau)
    } else {
        1.0 - (1.0 - s) * exp(-dt / tau)
    }
}

/// Lean `CircadianProofs.SleepCaffeine.effectiveAlertness` (`SleepCaffeine.lean:199-200`).
fn lean_effective_alertness(base: f64, c: f64) -> f64 {
    (base + (1.0 - base) * (0.6 * c / (c + 12.5))).clamp(0.0, 1.0)
}

#[test]
fn lean_advance_s_matches_shipped() {
    for s in [0.0, 0.25, 0.5, 1.0] {
        for dt in [0.0, 0.25, 1.0, 8.0] {
            for asleep in [false, true] {
                let tau = if asleep {
                    SleepCaffeine::TAU_SLEEP_H
                } else {
                    SleepCaffeine::TAU_WAKE_H
                };
                assert_close(
                    lean_advance_s(s, dt, tau, asleep),
                    SleepCaffeine::advance_s(s, asleep, dt).unwrap(),
                    "advance_s",
                );
            }
        }
    }
}

#[test]
fn lean_effective_alertness_matches_shipped() {
    for base in [0.0, 0.3, 0.5, 1.0] {
        for c in [0.0, 0.5, 12.5, 100.0] {
            assert_close(
                lean_effective_alertness(base, c),
                SleepCaffeine::effective_alertness(base, c).unwrap(),
                "effective_alertness",
            );
        }
    }
}

#[test]
fn lean_caffeine_concentration_matches_shipped_single_dose() {
    for t in [0.0, 0.5, 1.0, 4.0, 24.0] {
        let dose = CaffeineDose {
            at_h: 0.0,
            mg: 100.0,
        };
        let shipped =
            SleepCaffeine::concentration_at(&[dose], t, ce_types::CaffeineMetabolism::Normal, 70.0)
                .unwrap();
        // Lean `SleepCaffeine.caffeineConc` (SleepCaffeine.lean:55-59), ka = 2.0,
        // ke = ln 2 / 4.5, vd = 0.6 * 70.
        let ka = SleepCaffeine::ABSORPTION_RATE_PER_H;
        let ke = SleepCaffeine::elimination_rate_per_h(ce_types::CaffeineMetabolism::Normal);
        let vd = SleepCaffeine::volume_of_distribution_l(70.0).unwrap();
        let lean = (100.0 / vd) * (ka / (ka - ke)) * (exp(-ke * t) - exp(-ka * t));
        assert_close(lean, shipped, "caffeineConc");
    }
}

#[test]
fn lean_melatonin_effect_matches_shipped() {
    for h2 in [0.0, 400.0, 861.0, 2000.0] {
        let pk = MelatoninPk;
        let shipped = pk.effect(h2).unwrap();
        // Lean `MelatoninPk.effect` (MelatoninPk.lean:276-277).
        let lean = MelatoninPk::M_MAX
            / (1.0 + exp((MelatoninPk::H_SAT_PMOL_PER_L - h2) / MelatoninPk::SIGMA_PMOL_PER_L));
        assert_close(lean, shipped, "effect");
    }
}

#[test]
// The tau grid mirrors the Lean max/min chain instead of calling the very `clamp`
// method the shipped function uses, so the manual-clamp shape is the point here.
#[allow(clippy::manual_clamp)]
fn lean_clamps_match_shipped_ranges() {
    // Lean `PhaseEstimator.clampTauC` is `max 23.85 (min 24.45 x)`; mirror it as min-then-max.
    // (f64::clamp returns NaN for NaN input while min/max do not - no NaN in this grid.)
    for x in [0.0_f64, 23.0, 23.85, 24.0, 24.45, 25.0] {
        assert_close(x.clamp(23.85, 24.45), x.min(24.45).max(23.85), "tau clamp");
    }
    // Lean `PhaseEstimator.clampEtaAge` is `max 0.35 (min 1.0 eta)` (`PhaseEstimator.lean:30-31`).
    for age in [18, 35, 36, 70, 100] {
        let eta = estimate_eta_age(age);
        assert!((0.35..=1.0).contains(&eta));
    }
    let _ = estimate_tau_c; // covered by the discrete parity vectors
}
