use ce_verify_verus::{
    caffeine_rolling_cap_exceeded_ng, clinical_gate_evaluate, primary_tiling_sound,
    segments_partition_and_monotone, sleep_budget_ok, MS_PER_24H, NG_PER_MG,
};

// Flat vector arrays generated from tools/diff_harness/vectors/discrete.json (zero serde_json dep).
// (mask, age_years, use_melatonin, photic_entrainment_enabled, expected_photic_duration_multiplier_bps)
const CLINICAL_GATE_VECTORS: &[(u32, u32, bool, bool, u32)] = &[
    (0, 18, false, false, 10000),
    (6, 59, false, false, 10000),
    (12, 100, false, false, 13500),
    (19, 35, false, true, 10000),
    (25, 60, false, true, 13500),
    (32, 18, false, false, 10000),
    (38, 59, false, false, 10000),
    (44, 100, false, false, 13500),
    (51, 35, false, true, 10000),
    (57, 60, false, true, 13500),
    (64, 18, false, false, 10000),
    (70, 59, false, false, 10000),
    (76, 100, false, false, 13500),
    (83, 35, false, true, 10000),
    (89, 60, false, true, 13500),
    (96, 18, false, false, 10000),
    (102, 59, false, false, 10000),
    (108, 100, false, false, 13500),
    (115, 35, false, true, 10000),
    (121, 60, false, true, 13500),
];

#[test]
fn clinical_gates_vector_sync() {
    for &(mask, age_years, use_melatonin, photic_enabled, expected_bps) in CLINICAL_GATE_VECTORS {
        let res = clinical_gate_evaluate(mask, age_years, use_melatonin, photic_enabled);
        assert_eq!(res.photic_duration_multiplier_bps, expected_bps);
        assert_eq!(res.effective_use_melatonin, use_melatonin);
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
