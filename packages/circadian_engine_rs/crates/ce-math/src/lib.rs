//! Deterministic transcendentals for the circadian engine.
//!
//! Every transcendental the engine evaluates goes through this crate, which
//! forwards to the pure-Rust [`libm`] port of musl. That makes results
//! independent of the platform C library and removes the Apple-versus-Linux
//! `libm` drift that flips golden plans today. The workspace `clippy.toml` bans
//! the raw `f64` and `f32` methods, so the functions here are the only entry
//! points.
//!
//! All functions take and return `f64`. Signed zeros, infinities and NaN
//! propagate as described on each function, matching `dart:math`.

#![forbid(unsafe_code)]

/// Returns `e^x`.
///
/// `exp(-inf)` is `0.0`, `exp(0.0)` is `1.0`, and a NaN input or overflow
/// yields NaN or `inf` as IEEE 754 prescribes.
#[must_use]
pub fn exp(x: f64) -> f64 {
    libm::exp(x)
}

/// Returns the natural logarithm of `x`.
///
/// `ln(+0.0)` is `-inf`, `ln(1.0)` is `0.0`, and `ln` of a negative number is
/// NaN.
#[must_use]
pub fn ln(x: f64) -> f64 {
    libm::log(x)
}

/// Returns `x` raised to the power `y`.
///
/// This matches `dart:math` `pow(x, y)`, including `pow(x, 0.0) == 1.0` and
/// `pow(1.0, y) == 1.0` for any `y`, even NaN.
#[must_use]
pub fn pow(x: f64, y: f64) -> f64 {
    libm::pow(x, y)
}

/// Returns the sine of `x` radians, with `sin(-0.0) == -0.0`.
#[must_use]
pub fn sin(x: f64) -> f64 {
    libm::sin(x)
}

/// Returns the cosine of `x` radians.
#[must_use]
pub fn cos(x: f64) -> f64 {
    libm::cos(x)
}

/// Returns the tangent of `x` radians, with `tan(-0.0) == -0.0`.
#[must_use]
pub fn tan(x: f64) -> f64 {
    libm::tan(x)
}

/// Returns the arc sine of `x` in radians, in `[-pi/2, pi/2]`.
///
/// Values outside `[-1, 1]` yield NaN. Callers clamp first.
#[must_use]
pub fn asin(x: f64) -> f64 {
    libm::asin(x)
}

/// Returns the angle of the point `(x, y)` in radians, in `(-pi, pi]`.
///
/// The argument order is `(y, x)`, as in `dart:math` and C. It is the phase of
/// the JFK oscillator state, with `CBTmin` at `pi`.
#[must_use]
pub fn atan2(y: f64, x: f64) -> f64 {
    libm::atan2(y, x)
}

/// Returns the correctly rounded square root of `x`.
///
/// `sqrt(-0.0)` is `-0.0` and `sqrt` of a negative number is NaN. Every
/// supported target evaluates this as the IEEE 754 square-root operation.
#[must_use]
pub fn sqrt(x: f64) -> f64 {
    libm::sqrt(x)
}

#[cfg(test)]
mod tests {
    //! Unit tests that need no external crate.

    use super::{exp, ln, pow};

    #[test]
    fn exp_and_ln_round_trip_exactly_at_one() {
        let value = exp(1.0);
        let round_trip = ln(value);
        assert!((round_trip - 1.0).abs() <= 1e-15);
    }

    #[test]
    fn pow_identity_holds_for_nan_exponent() {
        assert_eq!(pow(1.0, f64::NAN).to_bits(), 1.0_f64.to_bits());
        assert_eq!(pow(f64::NAN, 0.0).to_bits(), 1.0_f64.to_bits());
    }
}
