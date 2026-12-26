//! Determinism tests for the `ce-math` software-`libm` wrappers.

#[test]
fn exp_zero_is_one() {
    assert_eq!(ce_math::exp(0.0), 1.0);
}

#[test]
fn ln_exp_one_round_trips() {
    let value = ce_math::ln(ce_math::exp(1.0));
    assert!((value - 1.0).abs() <= 1e-15, "ln(exp(1.0)) = {value}");
}

#[test]
fn power_and_trig_identities_hold() {
    assert_eq!(ce_math::pow(2.0, 10.0), 1024.0);
    assert_eq!(ce_math::sqrt(9.0), 3.0);
    assert_eq!(ce_math::sin(0.0), 0.0);
    assert_eq!(ce_math::cos(0.0), 1.0);
    assert_eq!(ce_math::tan(0.0), 0.0);
    assert_eq!(ce_math::asin(0.0), 0.0);
    assert!((ce_math::atan2(1.0, 0.0) - core::f64::consts::FRAC_PI_2).abs() <= 1e-15);
}

#[test]
fn libm_matches_pinned_bits() {
    // Pinned software-libm outputs: the bits must never drift between
    // platforms or libm crate releases.
    let bits = |x: f64| x.to_bits();
    assert_eq!(bits(ce_math::exp(1.0)), 0x4005_bf0a_8b14_576a);
    assert_eq!(bits(ce_math::ln(2.0)), 0x3fe6_2e42_fefa_39ef);
    assert_eq!(bits(ce_math::sin(1.0)), 0x3fea_ed54_8f09_0cee);
    assert_eq!(bits(ce_math::cos(1.0)), 0x3fe1_4a28_0fb5_068c);
    assert_eq!(bits(ce_math::tan(1.0)), 0x3ff8_eb24_5cbe_e3a6);
    assert_eq!(bits(ce_math::asin(0.5)), 0x3fe0_c152_382d_7366);
    assert_eq!(bits(ce_math::atan2(1.0, 1.0)), 0x3fe9_21fb_5444_2d18);
    assert_eq!(bits(ce_math::sqrt(2.0)), 0x3ff6_a09e_667f_3bcd);
    assert_eq!(bits(ce_math::pow(2.0, 0.5)), 0x3ff6_a09e_667f_3bcd);
}
