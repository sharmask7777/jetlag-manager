//! CLI and differential-testing harness for the Rust circadian engine.

#![forbid(unsafe_code)]
#![allow(clippy::print_stdout, clippy::print_stderr)]

mod fixtures;

use std::io::{self, BufRead, Write};
use std::process::ExitCode;
use std::time::Instant;

use ce_core::clinical_gates::evaluate_clinical_gates_core;
use ce_solver::{solve_trip, solve_trip_with_trace};
use ce_types::{
    ActionBlock, ActionType, CaffeineMetabolism, ClinicalScreen, ContextEnv, SolverInput,
    canonical_json_sha256,
};
use ce_verify::{CaffeineCapPolicy, caffeine_rolling_cap_exceeded};

use crate::fixtures::all_golden_fixtures;

/// Prints CLI usage to stderr.
fn print_usage() {
    eprintln!(
        "Usage: ce-cli <subcommand>\n\
         Subcommands:\n\
         \tgolden          Solve all 5 golden fixtures and print summary\n\
         \tlatency         Benchmark solve_trip on golden fixtures (median < 250 ms)\n\
         \tscenario <name> Solve a named golden fixture and print PlanResult JSON\n\
         \tsolve-json      Read SolverInput JSON lines from stdin, emit PlanResult JSON lines\n\
         \ttrace-json      Read SolverInput JSON lines from stdin, emit SolverTrace JSON lines\n\
         \thash-goldens    Print canonical_json_sha256 for all 5 golden fixtures\n\
         \tverify-vectors  Write Verus model-sync vectors (requires --out <path>)"
    );
}

/// Runs all 5 golden fixtures and prints a JSON summary.
fn cmd_golden() -> ExitCode {
    let Ok(fixtures) = all_golden_fixtures() else {
        eprintln!("failed to build golden fixtures");
        return ExitCode::FAILURE;
    };
    let mut results = Vec::with_capacity(fixtures.len());
    for f in &fixtures {
        match solve_trip(&f.input) {
            Ok(res) => {
                let plan = res.stitched_plan.as_plan();
                let hash = match canonical_json_sha256(plan) {
                    Ok(h) => h,
                    Err(e) => {
                        eprintln!("hash error for {}: {e}", f.name);
                        return ExitCode::FAILURE;
                    }
                };
                results.push(serde_json::json!({
                    "name": f.name,
                    "description": f.description,
                    "strategy": plan.strategy,
                    "blocks": plan.blocks.len(),
                    "sha256": hash,
                }));
            }
            Err(e) => {
                eprintln!("solve_trip failed for {}: {e}", f.name);
                return ExitCode::FAILURE;
            }
        }
    }
    match serde_json::to_string_pretty(&results) {
        Ok(s) => {
            println!("{s}");
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("serialize error: {e}");
            ExitCode::FAILURE
        }
    }
}

/// Benchmarks `solve_trip` across the 5 golden fixtures (5x5 = 25 runs).
fn cmd_latency() -> ExitCode {
    let Ok(fixtures) = all_golden_fixtures() else {
        eprintln!("failed to build golden fixtures");
        return ExitCode::FAILURE;
    };
    let mut times_ms = Vec::with_capacity(fixtures.len().saturating_mul(5));
    for _ in 0..5 {
        for f in &fixtures {
            let start = Instant::now();
            if let Err(e) = solve_trip(&f.input) {
                eprintln!("latency run failed for {}: {e}", f.name);
                return ExitCode::FAILURE;
            }
            let elapsed_ms = start.elapsed().as_secs_f64() * 1000.0;
            times_ms.push(elapsed_ms);
        }
    }
    times_ms.sort_by(f64::total_cmp);
    let n = times_ms.len();
    let min_ms = times_ms.first().copied().unwrap_or(0.0);
    let median_ms = times_ms.get(n / 2).copied().unwrap_or(0.0);
    let p95_idx = n.saturating_mul(95) / 100;
    let p95_ms = times_ms.get(p95_idx).copied().unwrap_or(0.0);
    let max_ms = times_ms.last().copied().unwrap_or(0.0);

    println!(
        "{}",
        serde_json::json!({
            "runs": n,
            "min_ms": min_ms,
            "median_ms": median_ms,
            "p95_ms": p95_ms,
            "max_ms": max_ms,
            "budget_ms": 250.0,
            "pass": median_ms < 250.0,
        })
    );

    if median_ms < 250.0 {
        ExitCode::SUCCESS
    } else {
        eprintln!("median latency {median_ms:.3} ms >= 250 ms budget");
        ExitCode::FAILURE
    }
}

/// Parses the scenario name and runs the `scenario` subcommand.
fn cmd_scenario_from_args(mut args: impl Iterator<Item = String>) -> ExitCode {
    let Some(name) = args.next() else {
        eprintln!("missing scenario name");
        return ExitCode::FAILURE;
    };
    cmd_scenario(&name)
}

/// Solves a single named golden fixture and prints its `PlanResult` JSON.
fn cmd_scenario(name: &str) -> ExitCode {
    let Ok(fixtures) = all_golden_fixtures() else {
        eprintln!("failed to build golden fixtures");
        return ExitCode::FAILURE;
    };
    let Some(found) = fixtures.into_iter().find(|f| f.name == name) else {
        eprintln!("unknown scenario: {name}");
        return ExitCode::FAILURE;
    };
    match solve_trip(&found.input) {
        Ok(res) => match serde_json::to_string_pretty(res.stitched_plan.as_plan()) {
            Ok(s) => {
                println!("{s}");
                ExitCode::SUCCESS
            }
            Err(e) => {
                eprintln!("serialize error: {e}");
                ExitCode::FAILURE
            }
        },
        Err(e) => {
            eprintln!("solve_trip failed: {e}");
            ExitCode::FAILURE
        }
    }
}

/// Processes NDJSON `SolverInput` lines from stdin using `solve_trip` or `solve_trip_with_trace`.
fn cmd_stream_json(with_trace: bool) -> ExitCode {
    let stdin = io::stdin();
    let mut stdout = io::stdout().lock();
    for line_res in stdin.lock().lines() {
        let Ok(line) = line_res else {
            eprintln!("stdin read error");
            return ExitCode::FAILURE;
        };
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        match process_stream_line(trimmed, with_trace) {
            Ok(s) => {
                if !write_line_flush(&mut stdout, &s) {
                    return ExitCode::FAILURE;
                }
            }
            Err(e) => {
                eprintln!("serialize error: {e}");
                return ExitCode::FAILURE;
            }
        }
    }
    ExitCode::SUCCESS
}

/// Processes one trimmed NDJSON input line and returns the serialized response.
fn process_stream_line(trimmed: &str, with_trace: bool) -> Result<String, serde_json::Error> {
    let input: SolverInput = match serde_json::from_str(trimmed) {
        Ok(v) => v,
        Err(e) => return Ok(serde_json::json!({ "error": format!("parse: {e}") }).to_string()),
    };
    if with_trace {
        match solve_trip_with_trace(&input) {
            Ok((_, trace)) => serde_json::to_string(&trace),
            Err(e) => Ok(serde_json::json!({ "error": format!("{e}") }).to_string()),
        }
    } else {
        match solve_trip(&input) {
            Ok(res) => serde_json::to_string(res.stitched_plan.as_plan()),
            Err(e) => Ok(serde_json::json!({ "error": format!("{e}") }).to_string()),
        }
    }
}

/// Writes a line to `stdout` and flushes immediately.
fn write_line_flush(stdout: &mut impl Write, line: &str) -> bool {
    writeln!(stdout, "{line}").is_ok() && stdout.flush().is_ok()
}

/// Computes `canonical_json_sha256` for all 5 golden fixtures.
fn cmd_hash_goldens() -> ExitCode {
    let Ok(fixtures) = all_golden_fixtures() else {
        eprintln!("failed to build golden fixtures");
        return ExitCode::FAILURE;
    };
    let mut hashes = serde_json::Map::new();
    for f in &fixtures {
        let res = match solve_trip(&f.input) {
            Ok(p) => p,
            Err(e) => {
                eprintln!("solve_trip failed for {}: {e}", f.name);
                return ExitCode::FAILURE;
            }
        };
        let hash = match canonical_json_sha256(res.stitched_plan.as_plan()) {
            Ok(h) => h,
            Err(e) => {
                eprintln!("hash error for {}: {e}", f.name);
                return ExitCode::FAILURE;
            }
        };
        hashes.insert(f.name.to_owned(), serde_json::Value::String(hash));
    }
    match serde_json::to_string_pretty(&serde_json::Value::Object(hashes)) {
        Ok(s) => {
            println!("{s}");
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("serialize error: {e}");
            ExitCode::FAILURE
        }
    }
}

/// 24 hours in milliseconds, matching the Verus model's `MS_PER_24H`.
const MS_PER_24H_MS: i64 = 86_400_000;

/// Nanograms per milligram, matching the Verus model's `NG_PER_MG`.
const NG_PER_MG_F64: f64 = 1_000_000.0;

/// Basis points per unit multiplier (`1.0 = 10_000 bps`), matching the Verus model.
const BPS_PER_UNIT: f64 = 10_000.0;

/// Comparison tolerance around the caffeine cap, in milligrams.
///
/// The Verus model compares scaled integer nanograms with a strict
/// `> cap_ng + 1`, while the shipped validator compares milligrams with a
/// strict `> cap_mg + 1e-6`, so rows inside this band are not comparable.
const CAP_COMPARISON_EPS_MG: f64 = 1e-6;

/// Caffeine cap in milligrams for every generated caffeine row.
const CAFFEINE_CAP_MG: f64 = 400.0;

/// Caffeine dosing times (ms) enumerated by `verify-vectors`.
const CAFFEINE_TIMES_MS: [i64; 4] = [0, 86_399_999, 86_400_000, 172_800_000];

/// Caffeine doses (mg) enumerated by `verify-vectors`.
const CAFFEINE_DOSES_MG: [f64; 4] = [0.0, 100.0, 250.0, 300.0];

/// Ages (years) enumerated by the gate rows.
const GATE_AGES: [i32; 5] = [18, 35, 59, 60, 100];

/// Exclusive upper bound of the harness clinical mask (`0..128`).
const GATE_MASK_LIMIT: u32 = 128;

/// Maps the harness clinical mask to the Verus model's documented layout.
///
/// This intentionally duplicates `to_verus_mask` in
/// `packages/circadian_engine_rs/crates/ce-verify-verus/tests/vector_sync_test.rs`;
/// keep both copies in sync.
///
/// Harness bits: 1 light, 2 bipolar, 4 retinal, 8 photosensitizing,
/// 16 melatonin contraindications, 32 pregnant/nursing, 64 caffeine sensitive.
/// Verus bits (see `clinical_gate_evaluate` in
/// `packages/circadian_engine_rs/crates/ce-verify-verus/src/lib.rs`):
/// 1 light, 2 bipolar, 4 pregnancy, 8 ocular, 16 melatonin contraindications,
/// 32 caffeine sensitive.
const fn to_verus_mask(m: u32) -> u32 {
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

/// Builds the shipped `ClinicalScreen` encoded by harness `mask` bits.
const fn screen_from_mask(mask: u32) -> ClinicalScreen {
    ClinicalScreen {
        light_perception: mask & 1 != 0,
        bipolar_history: mask & 2 != 0,
        retinal_disease: mask & 4 != 0,
        photosensitizing_meds: mask & 8 != 0,
        melatonin_contraindications: mask & 16 != 0,
        pregnant_or_nursing: mask & 32 != 0,
        caffeine_sensitive: mask & 64 != 0,
    }
}

/// Converts a non-negative integral `f64` to `i64`.
///
/// Only exact values are passed in (caps are 200 or 400 mg times 1e6 ng).
#[allow(clippy::as_conversions, clippy::cast_possible_truncation)]
const fn f64_to_i64(value: f64) -> i64 {
    value as i64
}

/// Converts a non-negative integral `f64` to `u32`.
///
/// Only exact values are passed in (500/10 000 lux, 10 000/13 500 bps).
#[allow(
    clippy::as_conversions,
    clippy::cast_possible_truncation,
    clippy::cast_sign_loss
)]
const fn f64_to_u32(value: f64) -> u32 {
    value as u32
}

/// A zero-duration overlay `CaffeineOk` block carrying `mg` at `t_ms`.
const fn caffeine_block(t_ms: i64, mg: f64) -> ActionBlock {
    ActionBlock {
        start_utc_ms: t_ms,
        end_utc_ms: t_ms,
        action_type: ActionType::CaffeineOk,
        context_env: ContextEnv::GroundDay,
        guidance_code: String::new(),
        priority: 2,
        target_lux_min: None,
        target_lux_max: None,
        dose_mg_min: Some(mg),
        dose_mg_max: Some(mg),
        eyewear_mode: None,
        melatonin_mode: None,
        nap_tier: None,
    }
}

/// Runs the shipped caffeine validator over zero-duration marker blocks for `events`.
fn shipped_exceeded(events: &[(i64, f64)]) -> bool {
    let blocks: Vec<ActionBlock> = events
        .iter()
        .map(|&(t_ms, mg)| caffeine_block(t_ms, mg))
        .collect();
    let policy = CaffeineCapPolicy {
        fallback_dose_mg: 0.0,
        count_zero_duration_markers: true,
    };
    caffeine_rolling_cap_exceeded(&blocks, i64::MAX, CAFFEINE_CAP_MG, policy)
}

/// Whether any rolling 24 h window total of `events` is within
/// [`CAP_COMPARISON_EPS_MG`] of the cap.
fn window_near_cap(events: &[(i64, f64)]) -> bool {
    for (idx, &(t_curr, _)) in events.iter().enumerate() {
        let mut total = 0.0_f64;
        for &(t_prev, mg) in events.iter().take(idx.saturating_add(1)) {
            if t_curr.saturating_sub(t_prev) < MS_PER_24H_MS {
                total += mg;
            }
        }
        if (total - CAFFEINE_CAP_MG).abs() <= CAP_COMPARISON_EPS_MG {
            return true;
        }
    }
    false
}

/// Every `k`-element multiset (combination with repetition) of `items`.
fn multisets<T: Copy>(items: &[T], k: usize) -> Vec<Vec<T>> {
    if k == 0 {
        return vec![Vec::new()];
    }
    let mut out = Vec::new();
    if let Some((&first, rest)) = items.split_first() {
        for tail in multisets(items, k.saturating_sub(1)) {
            let mut row = vec![first];
            row.extend(tail);
            out.push(row);
        }
        out.extend(multisets(rest, k));
    }
    out
}

/// Writes one `gate` row for `mask`/`age`/`use_melatonin`.
fn write_gate_row(
    out: &mut impl Write,
    mask: u32,
    age: i32,
    use_melatonin: bool,
) -> io::Result<()> {
    let vmask = to_verus_mask(mask);
    let screen = screen_from_mask(mask);
    let core =
        evaluate_clinical_gates_core(&screen, CaffeineMetabolism::Normal, use_melatonin, age);
    let allow = core.allow_phase_advance_light;
    let lux = f64_to_u32(core.max_prescribed_lux);
    let mel = core.effective_use_melatonin;
    let cap_ng = f64_to_i64(core.daily_caffeine_cap_mg * NG_PER_MG_F64);
    let bps = f64_to_u32(core.photic_duration_multiplier * BPS_PER_UNIT);
    writeln!(
        out,
        "gate\t{vmask}\t{age}\t{use_melatonin}\t{allow}\t{lux}\t{mel}\t{cap_ng}\t{bps}"
    )
}

/// Writes every `gate` row: all masks in `0..128`, every age, both melatonin flags.
fn write_gate_rows(out: &mut impl Write) -> io::Result<()> {
    for mask in 0..GATE_MASK_LIMIT {
        for age in GATE_AGES {
            for use_melatonin in [false, true] {
                write_gate_row(out, mask, age, use_melatonin)?;
            }
        }
    }
    Ok(())
}

/// Writes one `caffeine` row for time-ordered `events`.
fn write_caffeine_row(
    out: &mut impl Write,
    events: &[(i64, f64)],
    exceeded: bool,
) -> io::Result<()> {
    write!(out, "caffeine\t{}", events.len())?;
    for &(t_ms, mg) in events {
        write!(out, "\t{t_ms}\t{mg}")?;
    }
    writeln!(out, "\t{CAFFEINE_CAP_MG}\t{exceeded}")
}

/// Writes every 2-dose and 3-dose `caffeine` row, returning how many were skipped.
///
/// A row is skipped when any rolling 24 h window total is within
/// [`CAP_COMPARISON_EPS_MG`] of the cap: the Verus model uses `+1 ng` while the
/// shipped code uses `+1e-6 mg`, so those rows cannot be compared.
fn write_caffeine_rows(out: &mut impl Write) -> io::Result<usize> {
    let mut skipped = 0usize;
    for n in [2usize, 3usize] {
        for times in multisets(&CAFFEINE_TIMES_MS, n) {
            for doses in multisets(&CAFFEINE_DOSES_MG, n) {
                let events: Vec<(i64, f64)> = times.iter().copied().zip(doses).collect();
                if window_near_cap(&events) {
                    skipped = skipped.saturating_add(1);
                    continue;
                }
                let exceeded = shipped_exceeded(&events);
                write_caffeine_row(out, &events, exceeded)?;
            }
        }
    }
    Ok(skipped)
}

/// Writes the complete Verus model-sync TSV.
fn write_verify_vectors(out: &mut impl Write) -> io::Result<()> {
    writeln!(
        out,
        "# gate  vmask  age  use_mel  allow  lux  mel  cap_ng  bps"
    )?;
    writeln!(
        out,
        "# caffeine  n  t1  mg1  [t2  mg2 ...]  cap_mg  exceeded"
    )?;
    writeln!(
        out,
        "# Skip rule: a caffeine row is skipped when any rolling 24 h window total is\n\
         # within {CAP_COMPARISON_EPS_MG} mg of the cap. The Verus model compares scaled integer\n\
         # nanograms with a strict `> cap_ng + 1`, while the shipped code compares milligrams\n\
         # with a strict `> cap_mg + 1e-6`; inside that band the two are not comparable."
    )?;
    write_gate_rows(out)?;
    let skipped = write_caffeine_rows(out)?;
    writeln!(
        out,
        "# skipped {skipped} caffeine rows within {CAP_COMPARISON_EPS_MG} mg of the cap"
    )
}

/// Writes the model-sync TSV to `out_path`.
fn cmd_verify_vectors(out_path: &str) -> ExitCode {
    let mut buf = Vec::new();
    if let Err(e) = write_verify_vectors(&mut buf) {
        eprintln!("render error: {e}");
        return ExitCode::FAILURE;
    }
    match std::fs::write(out_path, &buf) {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("cannot write {out_path}: {e}");
            ExitCode::FAILURE
        }
    }
}

/// Parses `--out <path>` for the `verify-vectors` subcommand.
fn parse_out_arg(mut args: impl Iterator<Item = String>) -> Result<String, String> {
    let mut out = None;
    while let Some(arg) = args.next() {
        if arg == "--out" {
            out = args.next();
        } else {
            return Err(format!("unknown verify-vectors argument: {arg}"));
        }
    }
    out.ok_or_else(|| "verify-vectors requires --out <path>".to_owned())
}

/// Parses `--out <path>` and runs the `verify-vectors` subcommand.
fn cmd_verify_vectors_from_args(args: impl Iterator<Item = String>) -> ExitCode {
    match parse_out_arg(args) {
        Ok(path) => cmd_verify_vectors(&path),
        Err(msg) => {
            eprintln!("{msg}");
            ExitCode::FAILURE
        }
    }
}

fn main() -> ExitCode {
    let mut args = std::env::args().skip(1);
    let Some(cmd) = args.next() else {
        print_usage();
        return ExitCode::FAILURE;
    };

    match cmd.as_str() {
        "golden" => cmd_golden(),
        "latency" => cmd_latency(),
        "scenario" => cmd_scenario_from_args(args),
        "solve-json" => cmd_stream_json(false),
        "trace-json" => cmd_stream_json(true),
        "hash-goldens" => cmd_hash_goldens(),
        "verify-vectors" => cmd_verify_vectors_from_args(args),
        other => {
            eprintln!("unknown subcommand: {other}");
            print_usage();
            ExitCode::FAILURE
        }
    }
}

#[cfg(test)]
mod tests {
    #![allow(clippy::expect_used)]

    use super::*;

    /// The app's Dart parser is correctly rounded, so the production
    /// `SolverInput` JSON path must not round floats to a neighboring double.
    #[test]
    fn solver_input_json_parsing_is_correctly_rounded() {
        let mut fixtures = all_golden_fixtures().expect("golden fixtures");
        let mut input = fixtures.remove(0).input;
        input.profile.body_weight_kg = 0.0;
        let text = serde_json::to_string(&input).expect("SolverInput JSON");
        // The literal text is what the app can send; the correctly rounded
        // value is the double 0x4317_d0c0_e030_9791, while serde_json's
        // default parser returns the neighbor 0x4317_d0c0_e030_9792.
        let adversarial = text.replace(
            "\"bodyWeightKg\":0.0",
            "\"bodyWeightKg\":1675862819481060.3",
        );
        assert_ne!(text, adversarial, "fixture must serialize the body weight");
        let parsed: SolverInput = serde_json::from_str(&adversarial).expect("SolverInput parses");
        assert_eq!(
            parsed.profile.body_weight_kg.to_bits(),
            0x4317_d0c0_e030_9791
        );
    }
}
