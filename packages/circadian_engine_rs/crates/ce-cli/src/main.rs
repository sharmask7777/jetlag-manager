//! CLI and differential-testing harness for the Rust circadian engine.

#![forbid(unsafe_code)]
#![allow(clippy::print_stdout, clippy::print_stderr)]

mod fixtures;

use std::io::{self, BufRead, Write};
use std::process::ExitCode;
use std::time::Instant;

use ce_solver::{solve_trip, solve_trip_with_trace};
use ce_types::{SolverInput, canonical_json_sha256};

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
         \thash-goldens    Print canonical_json_sha256 for all 5 golden fixtures"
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

fn main() -> ExitCode {
    let mut args = std::env::args().skip(1);
    let Some(cmd) = args.next() else {
        print_usage();
        return ExitCode::FAILURE;
    };

    match cmd.as_str() {
        "golden" => cmd_golden(),
        "latency" => cmd_latency(),
        "scenario" => {
            let Some(name) = args.next() else {
                eprintln!("missing scenario name");
                return ExitCode::FAILURE;
            };
            cmd_scenario(&name)
        }
        "solve-json" => cmd_stream_json(false),
        "trace-json" => cmd_stream_json(true),
        "hash-goldens" => cmd_hash_goldens(),
        other => {
            eprintln!("unknown subcommand: {other}");
            print_usage();
            ExitCode::FAILURE
        }
    }
}
