//! Integration tests for the `verify-vectors` subcommand and CLI argument handling.

#![allow(clippy::expect_used)]

use std::collections::BTreeMap;
use std::path::PathBuf;
use std::process::{Command, Output};

/// Path to the `ce-cli` binary under test.
const fn ce_cli_bin() -> &'static str {
    env!("CARGO_BIN_EXE_ce-cli")
}

/// Repository root: four levels above the `ce-cli` crate directory.
fn repo_root() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("..")
        .join("..")
        .join("..")
        .join("..")
}

/// A unique scratch directory for one test.
fn scratch_dir(name: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("ce-cli-{name}-{}", std::process::id()));
    std::fs::create_dir_all(&dir).expect("create scratch dir");
    dir
}

/// Runs `ce-cli` with `args` and captures its output.
fn run_cli(args: &[&str]) -> Output {
    Command::new(ce_cli_bin())
        .args(args)
        .output()
        .expect("run ce-cli")
}

/// Decodes captured stderr as UTF-8.
fn stderr_of(output: &Output) -> String {
    String::from_utf8(output.stderr.clone()).expect("utf8 stderr")
}

/// Counts `gate` and `caffeine` data rows in a model-sync TSV.
fn count_sync_rows(text: &str) -> (usize, usize) {
    let mut gates = 0usize;
    let mut caffeine = 0usize;
    for line in text.lines() {
        if line.starts_with("gate\t") {
            gates = gates.saturating_add(1);
        } else if line.starts_with("caffeine\t") {
            caffeine = caffeine.saturating_add(1);
        }
    }
    (gates, caffeine)
}

/// Inputs of one `gate` row: harness-derived `(vmask, age, use_mel)`.
type GateKey = (u32, i32, bool);

/// Outputs of one `gate` row: `(allow, lux, mel, cap_ng, bps)`.
type GateOut = (bool, u32, bool, i64, u32);

/// Parses and validates one `gate` row, returning its input key and outputs.
fn parse_gate_row(line: &str) -> (GateKey, GateOut) {
    let mut it = line.split('\t');
    assert_eq!(it.next(), Some("gate"));
    let vmask: u32 = it.next().expect("gate vmask").parse().expect("vmask u32");
    let age: i32 = it.next().expect("gate age").parse().expect("age i32");
    let use_mel: bool = it.next().expect("gate use_mel").parse().expect("use_mel");
    let allow: bool = it.next().expect("gate allow").parse().expect("allow");
    let lux: u32 = it.next().expect("gate lux").parse().expect("lux u32");
    let mel: bool = it.next().expect("gate mel").parse().expect("mel");
    let cap_ng: i64 = it.next().expect("gate cap_ng").parse().expect("cap_ng");
    let bps: u32 = it.next().expect("gate bps").parse().expect("bps");
    assert!(it.next().is_none(), "trailing gate fields: {line}");
    assert!(vmask < 64, "vmask out of range: {line}");
    assert!(
        [18, 35, 59, 60, 100].contains(&age),
        "unexpected age: {line}"
    );
    assert!([500, 10_000].contains(&lux), "unexpected lux: {line}");
    assert!(
        [200_000_000, 400_000_000].contains(&cap_ng),
        "unexpected cap: {line}"
    );
    assert!([10_000, 13_500].contains(&bps), "unexpected bps: {line}");
    ((vmask, age, use_mel), (allow, lux, mel, cap_ng, bps))
}

/// Parses and validates one `caffeine` row, returning `(dose_count, exceeded)`.
fn parse_caffeine_row(line: &str) -> (usize, bool) {
    let mut it = line.split('\t');
    assert_eq!(it.next(), Some("caffeine"));
    let n: usize = it.next().expect("caffeine n").parse().expect("n usize");
    assert!([2, 3].contains(&n), "unexpected dose count: {line}");
    let mut prev_t: Option<i64> = None;
    for _ in 0..n {
        let t_ms: i64 = it.next().expect("dose time").parse().expect("t_ms");
        let mg: f64 = it.next().expect("dose mg").parse().expect("mg");
        assert!(
            [0, 86_399_999, 86_400_000, 172_800_000].contains(&t_ms),
            "unexpected dose time: {line}"
        );
        assert!(
            [0.0, 100.0, 250.0, 300.0].contains(&mg),
            "unexpected mg: {line}"
        );
        if let Some(prev) = prev_t {
            assert!(prev <= t_ms, "doses not time-sorted: {line}");
        }
        prev_t = Some(t_ms);
    }
    let cap_mg: f64 = it.next().expect("caffeine cap").parse().expect("cap");
    assert!((cap_mg - 400.0).abs() < f64::EPSILON, "cap: {line}");
    let exceeded: bool = it
        .next()
        .expect("caffeine exceeded")
        .parse()
        .expect("exceeded");
    assert!(it.next().is_none(), "trailing caffeine fields: {line}");
    (n, exceeded)
}

/// Runs `verify-vectors --out <tmp>` and returns the generated TSV.
fn generate_vectors() -> String {
    let dir = scratch_dir("verify-vectors");
    let out_path = dir.join("verus_model_sync.tsv");
    let out = Command::new(ce_cli_bin())
        .arg("verify-vectors")
        .arg("--out")
        .arg(&out_path)
        .output()
        .expect("run verify-vectors");
    assert!(
        out.status.success(),
        "verify-vectors failed: {:?}",
        out.stderr
    );
    let text = std::fs::read_to_string(&out_path).expect("read generated TSV");
    std::fs::remove_file(&out_path).expect("remove generated TSV");
    std::fs::remove_dir(&dir).expect("remove scratch dir");
    text
}

/// Validates the generated TSV, returning `(gate rows, caffeine rows, skipped)`.
fn parse_sync_tsv(text: &str) -> (usize, usize, usize) {
    let lines: Vec<&str> = text.lines().collect();
    assert_eq!(
        lines.first().copied(),
        Some("# gate  vmask  age  use_mel  allow  lux  mel  cap_ng  bps")
    );
    assert_eq!(
        lines.get(1).copied(),
        Some("# caffeine  n  t1  mg1  [t2  mg2 ...]  cap_mg  exceeded")
    );
    assert!(
        lines
            .get(2)
            .is_some_and(|line| line.starts_with("# Skip rule:")),
        "missing skip-rule header"
    );

    let mut gate_outputs: BTreeMap<GateKey, GateOut> = BTreeMap::new();
    let mut gate_rows = 0usize;
    let mut caffeine_rows = 0usize;
    let mut skipped = None;
    for line in &lines {
        if line.starts_with("gate\t") {
            let (key, outputs) = parse_gate_row(line);
            if let Some(previous) = gate_outputs.insert(key, outputs) {
                assert_eq!(previous, outputs, "gate outputs drift for {key:?}");
            }
            gate_rows = gate_rows.saturating_add(1);
        } else if line.starts_with("caffeine\t") {
            let _ = parse_caffeine_row(line);
            caffeine_rows = caffeine_rows.saturating_add(1);
        } else if let Some(rest) = line.strip_prefix("# skipped ") {
            let count = rest.split_whitespace().next().expect("skipped count");
            skipped = Some(count.parse::<usize>().expect("skipped usize"));
        }
    }
    (
        gate_rows,
        caffeine_rows,
        skipped.expect("skip summary line"),
    )
}

#[test]
fn verify_vectors_writes_documented_model_sync_tsv() {
    let text = generate_vectors();
    let (gate_rows, caffeine_rows, skipped) = parse_sync_tsv(&text);

    // 128 harness masks x 5 ages x 2 melatonin flags.
    assert_eq!(gate_rows, 1280);
    // 2-dose and 3-dose multisets over 4 times and 4 doses: 10*10 + 20*20.
    assert_eq!(caffeine_rows.saturating_add(skipped), 500);
    assert_eq!(caffeine_rows, 461, "caffeine row count");
    assert_eq!(skipped, 39, "skipped caffeine rows");

    let committed = std::fs::read_to_string(
        repo_root()
            .join("tools")
            .join("diff_harness")
            .join("vectors")
            .join("verus_model_sync.tsv"),
    )
    .expect("read committed TSV");
    assert_eq!(count_sync_rows(&text), count_sync_rows(&committed));
}

#[test]
fn verify_vectors_rejects_missing_and_unknown_arguments() {
    let no_out = run_cli(&["verify-vectors"]);
    assert!(!no_out.status.success(), "missing --out must fail");
    assert!(
        stderr_of(&no_out).contains("verify-vectors requires --out <path>"),
        "stderr: {}",
        stderr_of(&no_out)
    );

    let missing_value = run_cli(&["verify-vectors", "--out"]);
    assert!(
        !missing_value.status.success(),
        "--out without value must fail"
    );
    assert!(
        stderr_of(&missing_value).contains("verify-vectors requires --out <path>"),
        "stderr: {}",
        stderr_of(&missing_value)
    );

    let unknown = run_cli(&["verify-vectors", "--bogus"]);
    assert!(!unknown.status.success(), "unknown argument must fail");
    assert!(
        stderr_of(&unknown).contains("unknown verify-vectors argument: --bogus"),
        "stderr: {}",
        stderr_of(&unknown)
    );
}

#[test]
fn verify_vectors_reports_unwritable_out_path() {
    let dir = scratch_dir("verify-vectors-unwritable");
    let out_path = dir.join("missing-subdir").join("verus_model_sync.tsv");
    let out = Command::new(ce_cli_bin())
        .arg("verify-vectors")
        .arg("--out")
        .arg(&out_path)
        .output()
        .expect("run verify-vectors");
    assert!(!out.status.success(), "unwritable --out must fail");
    assert!(
        stderr_of(&out).contains("cannot write"),
        "stderr: {}",
        stderr_of(&out)
    );
    std::fs::remove_dir(&dir).expect("remove scratch dir");
}

#[test]
fn cli_usage_and_scenario_errors() {
    let no_args = run_cli(&[]);
    assert!(!no_args.status.success(), "no subcommand must fail");
    assert!(
        stderr_of(&no_args).contains("Usage: ce-cli <subcommand>"),
        "stderr: {}",
        stderr_of(&no_args)
    );

    let no_name = run_cli(&["scenario"]);
    assert!(
        !no_name.status.success(),
        "scenario without a name must fail"
    );
    assert!(
        stderr_of(&no_name).contains("missing scenario name"),
        "stderr: {}",
        stderr_of(&no_name)
    );

    let unknown = run_cli(&["scenario", "not_a_fixture"]);
    assert!(!unknown.status.success(), "unknown scenario must fail");
    assert!(
        stderr_of(&unknown).contains("unknown scenario: not_a_fixture"),
        "stderr: {}",
        stderr_of(&unknown)
    );
}
