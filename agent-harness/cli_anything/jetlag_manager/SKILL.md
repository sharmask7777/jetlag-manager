---
name: cli-anything-jetlag-manager
description: >-
  Agent-native CLI-Anything harness for jetlag-manager inner-loop testing,
  canonical golden SHA-256 verification, Dart vs. Rust engine parity checks,
  repository quality/complexity gates, and formal-verification orchestration
  (Kani, Verus, Lean 4, dReal, diff-fuzz).
---

# `cli-anything-jetlag-manager`

Installed on `PATH` at `cli-anything-jetlag-manager`. Always pass `--json` when calling from agents so outputs are structured and deterministically assertable.

## Global Options

- `--json` — Emit machine-readable JSON output.
- `--session <path>` — Attach a locked stateful session JSON file (auto-records every test/diff/gate/verify run).
- `--dry-run` — Preview session mutations without writing to disk.
- `--repo-root <path>` — Override automatic upward discovery of the `jetlag-manager` root.

## Command Groups

| Group | Commands | Purpose |
|---|---|---|
| `repo` | `status` | Probe installed compilers/verifiers (`dart`, `flutter`, `rustc`, `cargo`, `cargo-llvm-cov`, `cargo-deny`, `cbindgen`, `cargo-kani`, `verus`, `rust-code-analysis-cli`, `lean`, `lake`, `dreal`, `z3`, `cvc5`) and workspace readiness. |
| `golden` | `list`, `inspect <name>`, `hash <file>`, `diff <expected> <actual> [--tol 1e-9]` | Inspect clinical sanity (sleep caps, `min r >= 0.45`), compute canonical finite-checked SHA-256 (sorted keys, `-0.0` → `+0.0`), and pinpoint the first discrete/float divergence between plans. |
| `engine` | `golden`, `latency`, `scenario <name>` (all accept `--backend dart\|rust\|both`) | Invoke the real Dart `tool/jetlag_engine_cli.dart` and/or Rust `ce-cli` binary headless. |
| `gate` | `run check\|packages\|complexity\|gate-tests\|rust` | Execute repository quality, coverage, complexity, and Rust strict-lint/rustdoc/`cargo-deny`/cyclomatic gates. |
| `verify` | `status`, `run kani\|verus\|lean\|dreal\|diff-fuzz` | Check readiness or run formal verification and differential fuzz targets. |
| `session` | `new --name <n> --out <p>`, `status`, `set-backend <b\>`, `note <text>`, `undo`, `redo` | Manage locked inner-loop testing sessions with exclusive file locking, auto-save, dry-run, and undo/redo history. |
| `repl` | `repl` | Interactive stateful prompt (`jetlag>`) over all command groups. |

## Standard Agent Inner-Loop Rules

1. Run `cli-anything-jetlag-manager --json repo status` once per session to confirm available tools (never assume a verifier is installed).
2. Create a scratch session outside the git tree (e.g., `/tmp/jetlag-inner-loop.json`) when running multi-step parity or verification iterations so every run receipt is auditable.
3. For golden/parity checks, always use `golden diff` (never eyeball raw JSON diffs) and treat any `discrete_diff_count > 0` or `float_diff_count > 0` (`tol = 1e-9`) as a hard investigation trigger.
4. For Rust workspace checks, `gate run rust` checks `fmt`, `clippy --all-targets -D warnings`, `test`, `RUSTDOCFLAGS="-D warnings" doc`, `cargo deny check`, and `rust-code-analysis-cli` cyclomatic complexity (`<= 10`).
