use ce_verify_verus::{
    caffeine_rolling_cap_exceeded_ng, clinical_gate_evaluate, primary_tiling_sound,
    segments_partition_and_monotone, sleep_budget_ok, MS_PER_24H, NG_PER_MG,
};

/// Maps the diff-harness clinical mask to the Verus model's documented layout.
///
/// Harness bits: 1 light, 2 bipolar, 4 retinal, 8 photosensitizing,
/// 16 melatonin contraindications, 32 pregnant/nursing, 64 caffeine sensitive.
/// Verus bits (see `clinical_gate_evaluate` in `src/lib.rs`): 1 light, 2 bipolar,
/// 4 pregnancy, 8 ocular, 16 melatonin contraindications, 32 caffeine sensitive.
///
/// `CaffeineMetabolism::Pregnancy` is not modeled here: the diff-harness vectors
/// use `CaffeineMetabolism::Normal`, so the Verus pregnancy bit is fed only by
/// the harness pregnant/nursing bit.
fn to_verus_mask(m: u32) -> u32 {
    let mut v = 0u32;
    if m & 1 != 0 {
        v |= 1;
    }
    if m & 2 != 0 {
        v |= 2;
    }
    if m & 32 != 0 {
        v |= 4;
    }
    if m & (4 | 8) != 0 {
        v |= 8;
    }
    if m & 16 != 0 {
        v |= 16;
    }
    if m & 64 != 0 {
        v |= 32;
    }
    v
}

/// One clinical-gate row: `(harness_mask, age_years, use_melatonin, photic_entrainment_enabled,
/// allow_phase_advance_light, max_prescribed_lux, effective_use_melatonin, daily_caffeine_cap_ng,
/// photic_duration_multiplier_bps)`.
type GateVector = (u32, u32, bool, bool, bool, u32, bool, i64, u32);

// Flat vector array generated from tools/diff_harness/vectors/discrete.json (zero serde_json dep).
// Expected values are the diff-harness oracle's; caffeine caps are converted from
// milligrams to nanograms (1 mg = NG_PER_MG). The mask 16 / age 40 row is the
// step-1 regression vector, not a harness row: melatonin is requested despite a
// contraindication, so the gate must clear effective use.

const CLINICAL_GATE_VECTORS: &[GateVector] = &[
    (0, 18, false, false, true, 10000, false, 400_000_000, 10000),
    (6, 59, false, false, false, 500, false, 400_000_000, 10000),
    (12, 100, false, false, true, 500, false, 400_000_000, 13500),
    (19, 35, false, true, false, 10000, false, 400_000_000, 10000),
    (25, 60, false, true, true, 500, false, 400_000_000, 13500),
    (32, 18, false, false, true, 10000, false, 200_000_000, 10000),
    (38, 59, false, false, false, 500, false, 200_000_000, 10000),
    (44, 100, false, false, true, 500, false, 200_000_000, 13500),
    (51, 35, false, true, false, 10000, false, 200_000_000, 10000),
    (57, 60, false, true, true, 500, false, 200_000_000, 13500),
    (64, 18, false, false, true, 10000, false, 200_000_000, 10000),
    (70, 59, false, false, false, 500, false, 200_000_000, 10000),
    (76, 100, false, false, true, 500, false, 200_000_000, 13500),
    (83, 35, false, true, false, 10000, false, 200_000_000, 10000),
    (89, 60, false, true, true, 500, false, 200_000_000, 13500),
    (96, 18, false, false, true, 10000, false, 200_000_000, 10000),
    (102, 59, false, false, false, 500, false, 200_000_000, 10000),
    (108, 100, false, false, true, 500, false, 200_000_000, 13500),
    (115, 35, false, true, false, 10000, false, 200_000_000, 10000),
    (121, 60, false, true, true, 500, false, 200_000_000, 13500),
    // Melatonin requested with no contraindication: effective use survives.
    (0, 35, true, false, true, 10000, true, 400_000_000, 10000),
    // Age 60 boundary with melatonin requested: only the multiplier moves.
    (0, 60, true, false, true, 10000, true, 400_000_000, 13500),
    // Retinal disease (harness bit 4) is not pregnancy: melatonin stays effective.
    (6, 59, true, false, false, 500, true, 400_000_000, 10000),
    // Pregnant/nursing (harness bit 32) blocks melatonin and halves the caffeine cap.
    (32, 35, true, false, true, 10000, false, 200_000_000, 10000),
    // Caffeine sensitivity (harness bit 64) halves the cap but not melatonin.
    (64, 35, true, false, true, 10000, true, 200_000_000, 10000),
    // Every hazard at once.
    (124, 60, true, false, true, 500, false, 200_000_000, 13500),
    // Step-1 regression (hand-derived, not a harness row).
    (16, 40, true, false, true, 10000, false, 400_000_000, 10000),
];

#[test]
fn clinical_gates_vector_sync() {
    for &(mask, age_years, use_melatonin, photic_enabled, allow, lux, effective, cap_ng, bps) in
        CLINICAL_GATE_VECTORS
    {
        let res = clinical_gate_evaluate(
            to_verus_mask(mask),
            age_years,
            use_melatonin,
            photic_enabled,
        );
        assert_eq!(res.allow_phase_advance_light, allow, "allow mask={mask}");
        assert_eq!(res.max_prescribed_lux, lux, "lux mask={mask}");
        assert_eq!(
            res.effective_use_melatonin, effective,
            "effective melatonin mask={mask}"
        );
        assert_eq!(res.daily_caffeine_cap_ng, cap_ng, "cap mask={mask}");
        assert_eq!(res.photic_duration_multiplier_bps, bps, "bps mask={mask}");
    }
}

#[test]
fn caffeine_rolling_24h_boundary_and_zero_duration_markers() {
    let cap_ng = 400 * NG_PER_MG;
    // Exact 24h boundary: dose at t=0 expires at t=MS_PER_24H
    let doses_exact_boundary = [
        (0, 300 * NG_PER_MG, false),
        (MS_PER_24H, 300 * NG_PER_MG, false),
    ];
    assert!(!caffeine_rolling_cap_exceeded_ng(&doses_exact_boundary, cap_ng, true));

    // 1 ms before 24h boundary: both doses active => 600mg > 400mg
    let doses_inside_boundary = [
        (0, 300 * NG_PER_MG, false),
        (MS_PER_24H - 1, 300 * NG_PER_MG, false),
    ];
    assert!(caffeine_rolling_cap_exceeded_ng(&doses_inside_boundary, cap_ng, true));

    // Zero-duration legacy marker flag
    let doses_with_marker = [
        (0, 250 * NG_PER_MG, false),
        (1_000, 250 * NG_PER_MG, true),
    ];
    assert!(!caffeine_rolling_cap_exceeded_ng(&doses_with_marker, cap_ng, false));
    assert!(caffeine_rolling_cap_exceeded_ng(&doses_with_marker, cap_ng, true));
}

#[test]
fn sleep_budget_and_tiling_invariants() {
    assert!(sleep_budget_ok(8 * 3_600_000, 12 * 3_600_000, 14 * 3_600_000, 24 * 3_600_000));
    assert!(!sleep_budget_ok(13 * 3_600_000, 12 * 3_600_000, 14 * 3_600_000, 24 * 3_600_000));

    let starts = [0, 900_000, 1_800_000];
    let ends = [900_000, 1_800_000, 2_700_000];
    assert!(segments_partition_and_monotone(&starts, &ends, 0, 2_700_000));
    assert!(primary_tiling_sound(&starts, &ends, 900_000, 0, 2_700_000));
    assert!(!primary_tiling_sound(&starts, &ends, 600_000, 0, 2_700_000));
}
