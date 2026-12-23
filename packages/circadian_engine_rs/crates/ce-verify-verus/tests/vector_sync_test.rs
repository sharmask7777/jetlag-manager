use ce_verify_verus::{
    caffeine_rolling_cap_exceeded_ng, clinical_gate_evaluate, primary_tiling_sound,
    segments_partition_and_monotone, sleep_budget_ok, MS_PER_24H, NG_PER_MG,
};

// Trust-chain boundary: `cargo test` compiles this crate without `verus_keep_ghost`,
// so the vector assertions below exercise the plain-Rust mirror functions
// (`#[cfg(not(verus_keep_ghost))]` in `src/lib.rs`), not the proven Verus `exec fn`
// models inside the `verus!` block. The mirror and the exec model are hand-synced;
// the generated vectors do not mechanically link the proven model.

/// Repository-relative path of the generated Verus model-sync vectors.
///
/// Written by `cargo run -p ce-cli -- verify-vectors --out <path>` from
/// `packages/circadian_engine_rs`; the content is embedded with [`include_str!`].
const SYNC_VECTORS_REPO_PATH: &str = "tools/diff_harness/vectors/verus_model_sync.tsv";

/// Maps the diff-harness clinical mask to the Verus model's documented layout.
///
/// Intentionally duplicated as `to_verus_mask` in
/// `packages/circadian_engine_rs/crates/ce-cli/src/main.rs` (the `verify-vectors`
/// generator); keep both copies in sync.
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

/// One parsed row of the generated Verus model-sync TSV.
enum Row {
    /// A `gate` row: model inputs plus every expected output field.
    Gate(GateRow),
    /// A `caffeine` row: doses plus the expected cap verdict.
    Caffeine(CaffeineRow),
}

/// Fields of one `gate` row, in column order.
struct GateRow {
    /// Verus-model clinical mask (see `clinical_gate_evaluate`).
    vmask: u32,
    /// Age in years.
    age: u32,
    /// Requested melatonin use.
    use_mel: bool,
    /// Expected `allow_phase_advance_light`.
    allow: bool,
    /// Expected `max_prescribed_lux`.
    lux: u32,
    /// Expected `effective_use_melatonin`.
    mel: bool,
    /// Expected `daily_caffeine_cap_ng`.
    cap_ng: i64,
    /// Expected `photic_duration_multiplier_bps`.
    bps: u32,
}

/// Fields of one `caffeine` row.
struct CaffeineRow {
    /// `(timestamp_ms, dose_ng, is_zero_duration)` in time order.
    doses: Vec<(i64, i64, bool)>,
    /// Daily cap in nanograms.
    cap_ng: i64,
    /// Expected `caffeine_rolling_cap_exceeded_ng` verdict.
    exceeded: bool,
}

/// Converts milligrams to the model's scaled nanograms.
///
/// The generated doses are whole milligrams, so the conversion is exact; the
/// fractional assertion makes a future fractional dose fail closed instead of
/// silently truncating in the cast.
fn mg_to_ng(mg: f64) -> i64 {
    assert_eq!(mg.fract(), 0.0, "{mg} mg is not a whole number of milligrams");
    (mg * NG_PER_MG as f64) as i64
}

#[test]
#[should_panic(expected = "not a whole number of milligrams")]
fn mg_to_ng_rejects_fractional_milligrams() {
    let _ = mg_to_ng(1.5);
}

/// Parses the generated model-sync vectors at `path`.
///
/// The TSV is embedded at compile time with [`include_str!`] (std only, no
/// serde), so `path` must equal [`SYNC_VECTORS_REPO_PATH`]; it stays a parameter
/// so call sites name the file they consume.
fn parse_sync_vectors(path: &str) -> Vec<Row> {
    let text = match path {
        SYNC_VECTORS_REPO_PATH => {
            include_str!("../../../../../tools/diff_harness/vectors/verus_model_sync.tsv")
        }
        other => panic!("unknown sync vector path: {other}"),
    };
    text.lines()
        .filter(|line| !line.starts_with('#') && !line.is_empty())
        .map(parse_row)
        .collect()
}

/// Parses one non-comment TSV line into a [`Row`].
fn parse_row(line: &str) -> Row {
    let fields: Vec<&str> = line.split('\t').collect();
    match fields.first() {
        Some(&"gate") => Row::Gate(parse_gate_row(&fields)),
        Some(&"caffeine") => Row::Caffeine(parse_caffeine_row(&fields)),
        other => panic!("unknown row kind: {other:?}"),
    }
}

/// Parses a `gate` row: kind, vmask, age, use_mel, allow, lux, mel, cap_ng, bps.
fn parse_gate_row(fields: &[&str]) -> GateRow {
    let [_, vmask, age, use_mel, allow, lux, mel, cap_ng, bps] = fields else {
        panic!("malformed gate row: {fields:?}");
    };
    GateRow {
        vmask: vmask.parse().expect("gate vmask"),
        age: age.parse().expect("gate age"),
        use_mel: use_mel.parse().expect("gate use_mel"),
        allow: allow.parse().expect("gate allow"),
        lux: lux.parse().expect("gate lux"),
        mel: mel.parse().expect("gate mel"),
        cap_ng: cap_ng.parse().expect("gate cap_ng"),
        bps: bps.parse().expect("gate bps"),
    }
}

/// Parses a `caffeine` row: kind, n, n dose pairs `(t_ms, mg)`, cap_mg, exceeded.
fn parse_caffeine_row(fields: &[&str]) -> CaffeineRow {
    let [_, n, rest @ .., cap_mg, exceeded] = fields else {
        panic!("malformed caffeine row: {fields:?}");
    };
    let n: usize = n.parse().expect("caffeine n");
    assert_eq!(rest.len(), 2 * n, "caffeine dose field count");
    let doses = rest
        .chunks_exact(2)
        .map(|pair| {
            let [t_ms, mg] = pair else {
                panic!("malformed dose pair: {pair:?}");
            };
            let t_ms: i64 = t_ms.parse().expect("dose t_ms");
            let mg: f64 = mg.parse().expect("dose mg");
            (t_ms, mg_to_ng(mg), false)
        })
        .collect();
    CaffeineRow {
        doses,
        cap_ng: mg_to_ng(cap_mg.parse().expect("caffeine cap_mg")),
        exceeded: exceeded.parse().expect("caffeine exceeded"),
    }
}

/// Exact number of `gate` rows in the checked-in model-sync vectors.
///
/// Pinned so a regenerated vector file that silently loses rows fails here
/// instead of passing a bare `> 0`; re-count (`grep -c '^gate' <tsv>`) and
/// update together with the vector file.
const EXPECTED_GATE_ROWS: usize = 1280;

/// Exact number of `caffeine` rows in the checked-in model-sync vectors.
///
/// Pinned for the same reason as [`EXPECTED_GATE_ROWS`].
const EXPECTED_CAFFEINE_ROWS: usize = 461;

#[test]
fn generated_gate_vectors_match_model() {
    let mut rows = 0usize;
    for row in parse_sync_vectors(SYNC_VECTORS_REPO_PATH) {
        let Row::Gate(gate) = row else {
            continue;
        };
        rows += 1;
        let res = clinical_gate_evaluate(gate.vmask, gate.age, gate.use_mel, true);
        assert_eq!(
            res.allow_phase_advance_light, gate.allow,
            "allow vmask={}",
            gate.vmask
        );
        assert_eq!(res.max_prescribed_lux, gate.lux, "lux vmask={}", gate.vmask);
        assert_eq!(
            res.effective_use_melatonin, gate.mel,
            "mel vmask={}",
            gate.vmask
        );
        assert_eq!(
            res.daily_caffeine_cap_ng, gate.cap_ng,
            "cap vmask={}",
            gate.vmask
        );
        assert_eq!(
            res.photic_duration_multiplier_bps, gate.bps,
            "bps vmask={}",
            gate.vmask
        );
    }
    assert_eq!(rows, EXPECTED_GATE_ROWS, "gate rows parsed");
}

#[test]
fn generated_caffeine_vectors_match_model() {
    let mut rows = 0usize;
    for row in parse_sync_vectors(SYNC_VECTORS_REPO_PATH) {
        let Row::Caffeine(vector) = row else {
            continue;
        };
        rows += 1;
        assert_eq!(
            caffeine_rolling_cap_exceeded_ng(&vector.doses, vector.cap_ng, true),
            vector.exceeded,
            "doses={:?} cap_ng={}",
            vector.doses,
            vector.cap_ng
        );
    }
    assert_eq!(rows, EXPECTED_CAFFEINE_ROWS, "caffeine rows parsed");
}
