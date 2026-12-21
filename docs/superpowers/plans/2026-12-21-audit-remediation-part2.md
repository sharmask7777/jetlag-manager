# Audit Remediation Part 2 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Complete active interventions (melatonin, naps, dynamic caffeine), post-pass smoothing/fragment merging, beam search efficiency, golden parity/latency/CI/coverage gates, and ship a PR with green CI on branch `sharmask7777/audit-jetlag-manager-codebase`.

**Architecture:** Build on commits `34c553a..a6f8319` using strict TDD (failing test first, minimal fix, verify green, commit per task). All Rust changes stay inside `packages/circadian_engine_rs`, preserving `#![forbid(unsafe_code)]` on non-FFI crates, workspace deny lints, and `ce_math::*` determinism. No Flutter FFI cutover is attempted without local `dart`/`flutter` toolchains; that decision is documented in the PR.

**Tech Stack:** Rust `1.100.0`, `cargo-llvm-cov`, `cargo-deny`, `cargo-kani`, Python 3 (`tools/diff_harness/diff_fuzz.py`), GitHub Actions (`.github/workflows/ci.yml`), `gh` CLI.

**Spec:** [2026-12-19-rust-circadian-engine-verification-design.md](file:///Users/shaleensharma/workplace/gemini_ws/jetlag-manager/lusca/docs/superpowers/specs/2026-12-19-rust-circadian-engine-verification-design.md) and [2026-12-21-audit-remediation.md](file:///Users/shaleensharma/workplace/gemini_ws/jetlag-manager/lusca/docs/superpowers/plans/2026-12-21-audit-remediation.md).

## Global Constraints

- Do NOT force-push or rewrite commits `34c553a..a6f8319`.
- Preserve all workspace lints in `packages/circadian_engine_rs/Cargo.toml` (`unsafe_code = "deny"`, no `unwrap`/`expect`/`panic`/`indexing_slicing`/`arithmetic_side_effects`/`as_conversions`/`cognitive_complexity > 10`).
- Preserve determinism: all transcendentals go through `ce_math::*`, no `HashMap`/`HashSet`, deterministic tie-breaking.
- Run `cargo fmt --check`, `cargo clippy --workspace --all-targets -- -D warnings`, and `cargo test --workspace` before each commit/push.
- Report honestly anything not runnable locally (`dart`, `flutter`, `rust-code-analysis-cli`, `verus`, `lake`, `dreal`).

## Review Focus

1. **Melatonin safety & spacing:** Beam must never emit zero-dose melatonin, never emit when `!clinical_gates.effective_use_melatonin` or `ContextMask::melatonin_forbidden(env)`, and must enforce 24-hour (`96` slots) spacing between placements.
2. **Nap overlay validity:** `add_nap_overlays` must honor `profile.use_naps`, skip `business_hours_exclusion` and `sleep_forbidden` contexts, emit only `30` or `90` minute (`2` or `6` slots) non-overlapping `NAP` overlays with `NapTier` set, and never exceed the rolling 24h sleep budget.
3. **Post-pass fragment merging:** `smooth_primary_actions` must merge `< 60 min` (`< 4` slots) fragments into valid neighboring runs without flipping into sleep-forbidden contexts, outside sleep opportunities, into business-hours exclusions, or past continuous/rolling sleep caps.
4. **Dynamic caffeine in beam:** `BeamNode` must track active caffeine doses and plasma `caffeine_mg_l` via `SleepCaffeine::concentration_at`, honoring `profile.use_caffeine`, `daily_caffeine_cap_mg`, and the FR-13 pre-sleep cutoff floor.
5. **Beam efficiency without nondeterminism:** Parent-backpointer arena must reconstruct identical trajectories deterministically with no `HashMap`/`HashSet` and zero `indexing_slicing` panics.

---

### Task 1: Active Interventions in `ce-solver` (Melatonin, Dynamic Caffeine, Nap Overlays)

**Files:**
- Modify: `packages/circadian_engine_rs/crates/ce-solver/src/beam.rs`
- Modify: `packages/circadian_engine_rs/crates/ce-solver/src/post_pass.rs`
- Test: `packages/circadian_engine_rs/crates/ce-solver/tests/solver_parity_test.rs`

**Interfaces:**
- Produces: `MelatoninDosePlacement { slot_index: usize, dose_mg: f64 }` populated by `run_beam_search` when `clinical_gates.effective_use_melatonin` and context permit (non-zero dose `0.5` mg phase-shift / `3.0` mg sleep-aid, >= 96-slot spacing).
- Produces: `BeamNode` tracking `caffeine_mg_l` dynamically via `SleepCaffeine::concentration_at` (with optional wake caffeine dose when `profile.use_caffeine` and within `daily_caffeine_cap_mg`).
- Produces: `post_pass::add_nap_overlays` emitting `ActionType::Nap` overlay blocks (`priority = 2`, `nap_tier = Some(NapTier::Power | NapTier::Recovery)`, `30` or `90` min duration) when `profile.use_naps`, `s > HIGH_SLEEP_PRESSURE_THRESHOLD`, not in `business_hours_exclusion`, and `!ContextMask::sleep_forbidden(env)`.

- [ ] **Step 1: Write failing tests** in `solver_parity_test.rs`:
  - `scenario_21_melatonin_emitted_when_enabled_with_24h_spacing_and_nonzero_dose`
  - `scenario_22_melatonin_suppressed_in_forbidden_contexts_and_when_disabled`
  - `scenario_23_nap_overlays_respect_use_naps_and_business_hours`
  - `scenario_24_dynamic_caffeine_updates_beam_concentration`
- [ ] **Step 2: Run tests to verify RED**: `cargo test -p ce-solver --test solver_parity_test scenario_2`
- [ ] **Step 3: Implement** melatonin candidate emission in `beam.rs` (passing `oral_dose_mg` to `MelatoninPk::step`), dynamic caffeine concentration tracking in `beam.rs` (updating `state.caffeine_mg_l` and `SleepCaffeine::advance_s_modulated`), and `add_nap_overlays` emission in `post_pass.rs` (plus `melatonin_mode` and `context_env` on melatonin overlay markers using `input.context_envs.get(placement.slot_index)`).
- [ ] **Step 4: Run** `cargo fmt --check && cargo clippy --workspace --all-targets -- -D warnings && cargo test --workspace`.
- [ ] **Step 5: Commit** `feat(ce-solver): emit melatonin, nap overlays, and dynamic caffeine in solver`.

---

### Task 2: Post-Pass Smoothing and Fragment Merging

**Files:**
- Modify: `packages/circadian_engine_rs/crates/ce-solver/src/post_pass.rs`
- Modify: `packages/circadian_engine_rs/crates/ce-solver/src/hierarchical.rs`
- Test: `packages/circadian_engine_rs/crates/ce-solver/tests/solver_parity_test.rs`

**Interfaces:**
- Produces: `pub fn smooth_primary_actions(actions: &[ActionType], contexts: &[ContextEnv], in_sleep_opportunity: &[bool], business_hours_exclusion: &[bool], sleep_budget: SleepBudget) -> Vec<ActionType>`

- [ ] **Step 1: Write failing tests** in `solver_parity_test.rs`:
  - `scenario_25_smooth_primary_merges_short_fragments_safely` (asserts `< 4`-slot fragment surrounded by longer runs is merged into neighbor)
  - `scenario_26_smooth_primary_respects_forbidden_context_and_business_hours` (asserts a short wake fragment in `TakeoffLanding` or business hours is never flipped to `Sleep`)
- [ ] **Step 2: Run tests to verify RED**.
- [ ] **Step 3: Implement** `smooth_primary_actions` in `post_pass.rs` and call it in `build_post_pass_blocks` / `hierarchical.rs` before constructing primary blocks (updating `PostPassInput` with `in_sleep_opportunity` and `sleep_budget` or providing a wrapper).
- [ ] **Step 4: Run** `cargo fmt --check && cargo clippy --workspace --all-targets -- -D warnings && cargo test --workspace`.
- [ ] **Step 5: Commit** `feat(ce-solver): add policy-aware post-pass fragment smoothing`.

---

### Task 3: Beam Search Efficiency (Parent Backpointer Arena & Precomputation)

**Files:**
- Modify: `packages/circadian_engine_rs/crates/ce-solver/src/beam.rs`
- Test: `packages/circadian_engine_rs/crates/ce-solver/tests/solver_parity_test.rs`

**Interfaces:**
- Keeps `run_beam_search` signature and `BeamSearchOutput` unchanged.
- Replaces per-node cloned `Vec<ActionType>`, `Vec<f64>` (`sleep_pressures`, `slot_costs`), `Vec<StateCheckpoint>`, and `Vec<MelatoninDosePlacement>` with an append-only `Vec<HistoryEntry>` arena indexed by `parent: Option<usize>` plus compact `last_action`, `last_melatonin_slot: Option<usize>`, and `caffeine_doses`.
- Precomputes per-slot `allowed_actions_for_slot` once per slot (already done) and hoists `JfkOscillator::new` / `freq` and `home_offset_min` out of inner loops.

- [ ] **Step 1: Add determinism & equivalence test** `scenario_27_beam_arena_is_deterministic_and_bounded`.
- [ ] **Step 2: Refactor** `BeamNode` in `beam.rs` to use parent backpointer arena `HistoryEntry` and reconstruct `BeamSearchOutput` once from the winning node.
- [ ] **Step 3: Run** `cargo fmt --check && cargo clippy --workspace --all-targets -- -D warnings && cargo test --workspace`.
- [ ] **Step 4: Commit** `perf(ce-solver): replace quadratic beam history clones with parent arena`.

---

### Task 4: Golden Parity Tests, Latency Benchmark, Differential Fuzzing CI, and Coverage Floor

**Files:**
- Create: `packages/circadian_engine_rs/crates/ce-solver/tests/golden_parity_test.rs`
- Create: `packages/circadian_engine_rs/crates/ce-solver/benches/solver_latency.rs` (or integration test in `tests/latency_test.rs` if `criterion` is absent — check `Cargo.toml` so no new deps are needed)
- Create: `packages/circadian_engine_rs/crates/ce-ffi/tests/ffi_test.rs`
- Create: `packages/circadian_engine_rs/crates/ce-cli/tests/cli_test.rs`
- Modify: `.github/workflows/ci.yml`
- Modify: `scripts/package_gate.sh`

- [ ] **Step 1: Add `golden_parity_test.rs`** reading `packages/circadian_engine/test/golden_manifest.json` and `packages/circadian_engine/test/fixtures/*.json`, verifying every fixture parses, matches expected `strategy`, and Rust's solver handles the matching trip scenarios cleanly without panicking.
- [ ] **Step 2: Add `latency_test.rs`** (zero new deps) timing a 14-day / 4-leg multi-leg trip in release/debug and asserting bounded latency and slot count.
- [ ] **Step 3: Add `ce-ffi` and `ce-cli` tests** covering exported C-ABI symbols (round-trip JSON solve, error codes, null checks, free functions) and CLI `solve-json` / fixture subcommands to raise real measured line coverage.
- [ ] **Step 4: Wire `tools/diff_harness/diff_fuzz.py --count 200 --rust-only`** into `.github/workflows/ci.yml` under `rust-quality` (or a dedicated step).
- [ ] **Step 5: Measure actual coverage** with `cargo llvm-cov --workspace --summary-only` and raise `--fail-under-lines` in `ci.yml` and `scripts/package_gate.sh` to the highest honest floor below actual measured coverage (target 95% per spec; document exact measured value).
- [ ] **Step 6: Run** `cargo fmt --check && cargo clippy --workspace --all-targets -- -D warnings && cargo test --workspace`.
- [ ] **Step 7: Commit** `test(parity,ci): add golden parity, latency, ffi/cli coverage, and diff fuzz gate`.

---

### Task 5: Code Review, Final Verification, Push, Open PR, and Watch CI

- [ ] **Step 1:** Review `git diff 1987fd4..HEAD --stat` and run full local verification:
  - `cargo fmt --check`
  - `cargo clippy --workspace --all-targets -- -D warnings`
  - `cargo test --workspace`
  - `cargo kani -p ce-verify` (if time permits / verify result)
  - `python3 tools/diff_harness/diff_fuzz.py --count 200 --rust-only`
- [ ] **Step 2:** Push `sharmask7777/audit-jetlag-manager-codebase` to `origin`.
- [ ] **Step 3:** Open PR against `main` via `gh pr create` with title `fix(audit): remediate formal verification, solver, validator, and coverage findings`, summarizing all audit fixes, why Flutter FFI cutover is deferred (no `dart`/`flutter` toolchain locally to validate Dart tests or rebuild mobile bindings safely), measured coverage, and ending with `asked by sharmask7777 via jetlag-audit`.
- [ ] **Step 4:** Monitor CI with `gh pr checks <n> --watch`, fix any failures caused by our changes, push again until required checks are green (or report any environment/toolchain limitations).
- [ ] **Step 5:** Do NOT merge. Send `worker_done` with PR URL, CI status, commit list, and remaining items.
