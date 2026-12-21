# `circadian_engine` Agent Instructions

## Required Multi-Specialist Validation Crew

Before completing any change to `packages/circadian_engine/` (solver, PK/PD models, clinical gates, or golden fixtures), all validations **must** be performed by dispatching a specialist subagent crew (or equivalent parallel specialist roles) with independent PASS/FAIL verdicts:

1. **Circadian Rhythm Specialist**
   - Audit circadian biology and PK/PD soundness: Process S / Process C dynamics, melatonin and caffeine half-lives across phenotypes (`FAST`, `NORMAL`, `SLOW`, `CYP1A2_INHIBITED`, `PREGNANCY`), residual sleep-onset cutoffs, safety floors (12 h pregnancy/`CYP1A2_INHIBITED` floor, eastward `DLMO - 5 h` guard), and dose ranges (`doseMgMin`–`doseMgMax`).
   - Verify generated schedules in `test/fixtures/*.json` or CLI outputs reflect clinically valid durations and timing windows.

2. **Engine Code & Logic Specialist**
   - Inspect `lib/` diffs for rolling-cap invariants (`_validateCaffeineRollingCap`), `ContextEnv` / sleep-boundary splitting, and alignment between `HierarchicalCircadianSolver` and `PostPass`.
   - Run and verify all engine checks exit `0`:
     - `cd packages/circadian_engine && dart analyze` (`No issues found!`)
     - `cd packages/circadian_engine && dart test`
     - `dart run tool/jetlag_engine_cli.dart golden` (from repo root; `validator_ok=true`)

3. **App & UI Logic Specialist**
   - Verify downstream compatibility with `lib/core/clinical_guard.dart`, `lib/core/plan_controller.dart`, `lib/core/notifications/rolling_scheduler.dart`, and `lib/features/timeline/plan_visual.dart` / `block_detail_sheet.dart`.
   - Run from repo root and verify exit `0`:
     - `flutter test test/timeline/plan_visual_test.dart test/notifications/rolling_scheduler_test.dart test/timeline_test.dart`

## Formal-Verifier & Rust Gate Receipts

Local Kani setup (once):
- `cargo install --locked kani-verifier && cargo kani setup`

Inner-loop verification commands:
- `cd packages/circadian_engine_rs && cargo kani -p ce-verify --harness <name>`
- `cli-anything-jetlag-manager --json verify run kani` (and `verus`, `lean`, `dreal` when available)
- `cli-anything-jetlag-manager --json gate run rust` (runs `cargo fmt --check`, `cargo clippy`, `cargo doc`, `cargo deny check`, `cargo test --workspace`, `cargo llvm-cov --fail-under-lines 95`)
