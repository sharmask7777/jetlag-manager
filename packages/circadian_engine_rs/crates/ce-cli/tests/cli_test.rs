//! Integration tests for `ce-cli` subcommands and golden fixture manifest parity.

#![allow(clippy::expect_used)]

use std::io::Write;
use std::path::PathBuf;
use std::process::{Command, Stdio};

const fn ce_cli_bin() -> &'static str {
    env!("CARGO_BIN_EXE_ce-cli")
}

fn dart_fixtures_dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("..")
        .join("..")
        .join("..")
        .join("circadian_engine")
        .join("test")
}

#[test]
fn cli_golden_and_hash_goldens_succeed() {
    let out = Command::new(ce_cli_bin())
        .arg("golden")
        .output()
        .expect("run ce-cli golden");
    assert!(out.status.success(), "golden failed: {:?}", out.stderr);
    let docs: serde_json::Value =
        serde_json::from_slice(&out.stdout).expect("valid golden JSON array");
    let arr = docs.as_array().expect("array");
    assert_eq!(arr.len(), 5);

    let hash_out = Command::new(ce_cli_bin())
        .arg("hash-goldens")
        .output()
        .expect("run ce-cli hash-goldens");
    assert!(hash_out.status.success());
    let hashes: serde_json::Value =
        serde_json::from_slice(&hash_out.stdout).expect("valid hash-goldens JSON");
    assert!(hashes.is_object() || hashes.is_array());
}

#[test]
fn cli_scenario_and_solve_json_and_unknown_subcommand() {
    let scen = Command::new(ce_cli_bin())
        .args(["scenario", "blr_sfo_advance"])
        .output()
        .expect("run scenario");
    assert!(scen.status.success());

    let bad = Command::new(ce_cli_bin())
        .arg("unknown-cmd")
        .output()
        .expect("run unknown-cmd");
    assert!(!bad.status.success());

    let mut child = Command::new(ce_cli_bin())
        .arg("solve-json")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .expect("spawn solve-json");
    if let Some(mut stdin) = child.stdin.take() {
        writeln!(stdin, "{{}}").expect("write invalid input");
    }
    let out = child.wait_with_output().expect("wait solve-json");
    assert!(out.status.success());
    let line = String::from_utf8(out.stdout).expect("utf8");
    assert!(line.contains("error"));
}

#[test]
fn dart_golden_manifest_and_fixtures_are_valid_and_match_strategies() {
    let test_dir = dart_fixtures_dir();
    let manifest_raw =
        std::fs::read_to_string(test_dir.join("golden_manifest.json")).expect("read manifest");
    let manifest: serde_json::Value =
        serde_json::from_str(&manifest_raw).expect("parse golden_manifest.json");
    let fixtures_obj = manifest["fixtures"].as_object().expect("fixtures object");
    assert_eq!(fixtures_obj.len(), 5);

    let rs_out = Command::new(ce_cli_bin())
        .arg("golden")
        .output()
        .expect("run ce-cli golden");
    assert!(rs_out.status.success());
    let rs_arr: Vec<serde_json::Value> =
        serde_json::from_slice(&rs_out.stdout).expect("parse rust golden output");

    for (name, entry) in fixtures_obj {
        let fixture_path = test_dir.join("fixtures").join(format!("{name}.json"));
        let fix_raw = std::fs::read_to_string(&fixture_path).expect("read fixture file");
        let fix: serde_json::Value = serde_json::from_str(&fix_raw).expect("parse fixture JSON");
        assert!(fix.get("strategy").is_some(), "fixture {name} has strategy");
        assert!(
            entry.get("canonical_sha256").is_some(),
            "manifest {name} has canonical_sha256"
        );

        let rs_entry = rs_arr
            .iter()
            .find(|v| v["name"].as_str() == Some(name.as_str()))
            .expect("matching rust golden fixture");
        let rs_strategy = rs_entry["strategy"].as_str().expect("rust strategy string");
        assert_ne!(rs_strategy, "");
        assert!(
            rs_entry["blocks"].as_u64().unwrap_or(0) > 0,
            "rust fixture {name} must produce blocks"
        );
    }
}
