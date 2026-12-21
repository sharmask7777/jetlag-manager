# Audit Remediation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Remediate the read-only audit findings across formal verification (`formal/lean`, `formal/dreal`, `ce-verify/src/kani_proofs.rs`, `ce-verify-verus`, CI), Rust solver correctness (`ce-solver`, `ce-core`), validator soundness (`ce-verify`), hot-path efficiency, and test coverage on branch `sharmask7777/audit-jetlag-manager-codebase`.

**Architecture:** Fixes are ordered by audit priority and executed with strict TDD (failing test first, minimal fix, verify green, commit per task). Every change keeps `packages/circadian_engine_rs` passing `cargo fmt --check`, `cargo clippy --workspace --all-targets -- -D warnings` (preserving `#![forbid(unsafe_code)]` and all deny lints), and `cargo test --workspace`. Lean 4 / dReal / Verus files are fixed structurally even when their compilers are absent locally, and toolchain availability is reported honestly.

**Tech Stack:** Rust `1.100.0`, Kani `0.68.0` / CBMC `6.11.0`, Verus (`ce-verify-verus`), Lean 4 / Mathlib (`formal/lean`), dReal (`formal/dreal`), GitHub Actions (`.github/workflows/ci.yml`), bash (`scripts/package_gate.sh`).

**Spec:** [2026-12-19-rust-circadian-engine-verification-design.md](file:///Users/shaleensharma/workplace/gemini_ws/jetlag-manager/lusca/docs/superpowers/specs/2026-12-19-rust-circadian-engine-verification-design.md) and `/Users/shaleensharma/.hermes/cache/scratch/final_report.md`.

## Global Constraints

- Work only in this worktree on branch `sharmask7777/audit-jetlag-manager-codebase`; do NOT push, do NOT open PRs.
- Preserve all workspace lints in `packages/circadian_engine_rs/Cargo.toml` (`unsafe_code = "deny"`, `#![forbid(unsafe_code)]` on non-FFI crates, no `unwrap`/`expect`/`panic`/`indexing_slicing`/`arithmetic_side_effects`/`as_conversions`).
- Preserve determinism: all transcendentals go through `ce_math::*`, no `HashMap`/`HashSet`, explicit deterministic tie-breaking.
- Do not fabricate verification results for missing local toolchains (`dart`, `flutter`, `lake`, `lean`, `dreal`, `verus`).
- Commit per task only when checks for that task pass.

## Review Focus

1. **Formal proof honesty:** Lean/dReal/Kani/Verus statements must match the shipped Rust formulas and never rely on tautologies, unimplemented barriers, or dead functions.
2. **Clinical safety in solver & validator:** `use_caffeine = false`, `use_melatonin = false`, `light_perception = false`, retinal/photosensitive `500 lux` cap, and bipolar advance-zone `SEEK_LIGHT` must be enforced in both `ce-solver` and `ce-verify`.
3. **Fail-closed replan & validation:** Frozen prefix must be merged into replanned output, `solved_delta_phi_rad` must be verified against expected shortest-path delta, and malformed/forged checkpoints or overlays must be rejected.
4. **ShiftExcursion & HomeAnchor consistency:** Target ramp and destination business-hours offset must match identically between `stage0.rs` and `ce-verify`.
5. **Segment slicing & quick-turnaround scoring:** Segment boundaries must be monotonic, include the initial checkpoint for segment 0, and score `HomeAnchor` against target delta `0.0` rather than destination delta.

---

## Task List

### Task 1: Fix Lean 4 root module & model mismatches (`formal/lean`)
**Files:**
- Create: `formal/lean/CircadianProofs.lean`
- Modify: `formal/lean/CircadianProofs/Photoreceptor.lean`
- Modify: `formal/lean/CircadianProofs/MelatoninPk.lean`
- Modify: `formal/lean/CircadianProofs/SleepCaffeine.lean`
- Modify: `formal/lean/CircadianProofs/PhaseEstimator.lean`
- Modify: `formal/lean/CircadianProofs/SolarEphemeris.lean`

- [ ] **Step 1:** Create `formal/lean/CircadianProofs.lean` importing all five submodules so Lake's `roots := #[`CircadianProofs]` resolves.
- [ ] **Step 2:** Align `Photoreceptor.lean`'s `activationRate` to the shipped Rust formula `α₀ * (I_eff / I₀)^p * (I_eff / (I_eff + I₁))` and prove `activationRate_nonneg` and `n_mem_Icc` with zero `sorry`.
- [ ] **Step 3:** Fix `MelatoninPk.lean`: replace Hill `effect` with the shipped logistic sigmoid `M_MAX / (1 + exp((H_SAT - h2) / SIGMA))` and prove `0 < effect h2 ∧ effect h2 < M_MAX` over `ℝ`; prove the full RK4 intermediate-stage (`y1`, `y2`, `y3`) and final step non-negativity for the shipped constants `BETA_IP_PER_H = 2.8188`, `BETA_CP_PER_H = 1.206`, `BETA_AP_PER_H = 1.4` (noting exact step size constraints); document that `continuous_flow_nonneg` covers the decoupled decay bounds and the coupled variation-of-constants integral.
- [ ] **Step 4:** Fix `SleepCaffeine.lean`: add `caffeine_post_peak_strictly_decreasing_ne` for the asymmetric `ka ≠ ke` branch alongside `ka = ke`; replace the tautological `fr13_cutoff_ge_six` with a definition `fr13CutoffH raw := max 6.0 raw` and theorem `6.0 ≤ fr13CutoffH raw`; tighten `effectiveAlertness_mem_Icc` docs to state the exact clamp semantics.
- [ ] **Step 5:** Update module docstrings in `PhaseEstimator.lean` and `SolarEphemeris.lean` to reflect exact Rust formula bounds (clamped `tau_c` / `eta_age` / `sin_elevation`) without claiming full algorithm equivalence.
- [ ] **Step 6:** Commit (`fix(formal): align Lean 4 root module and models with shipped Rust`).

---

### Task 2: Fix dReal bounds & script verification (`formal/dreal`)
**Files:**
- Modify: `formal/dreal/rk4_error_bound.smt2`
- Modify: `formal/dreal/amplitude_floor_check.smt2`
- Modify: `formal/dreal/run_dreal.sh`

- [ ] **Step 1:** Fix `rk4_error_bound.smt2`: correct the false arithmetic claim (`0.05^5 * 4^5 / 120 ≈ 2.67e-6`, not `<= 1e-6`), accurately state what the algebraic `L_bound <= 4.0` check proves and what remains unmodeled (`tanh`, photic/melatonin Jacobian terms), and update the comment to match `dtH^5 * L_max^5 / 120 <= 3e-6`.
- [ ] **Step 2:** Update `amplitude_floor_check.smt2` to document explicitly that it proves the theoretical soft-barrier dominance property (`1000 * (0.6 - r)^2 > pi^2` for `r in [0, 0.45]`) using a conservative upper bound `pi_upper = 3.1416`, and note its scope relative to `ce-solver`'s hard floor `r >= 0.45`.
- [ ] **Step 3:** Harden `run_dreal.sh` to check exit codes, require exact `^unsat` line match (not substring grep), and fail if `sat` or `delta-sat` appears.
- [ ] **Step 4:** Verify shell syntax with `bash -n formal/dreal/run_dreal.sh` and verify arithmetic with Python.
- [ ] **Step 5:** Commit (`fix(formal): correct dReal error bound claims and check script`).

---

### Task 3: Strengthen Kani proofs on shipped paths (`ce-verify/src/kani_proofs.rs`)
**Files:**
- Modify: `packages/circadian_engine_rs/crates/ce-verify/src/kani_proofs.rs`
- Modify: `packages/circadian_engine_rs/crates/ce-verify/src/lib.rs` (only if helper visibility needed)

- [ ] **Step 1:** Fix `proof_clinical_gates_completeness` to cover all 5 `CaffeineMetabolism` variants including `Fast` (`met_idx < 5`), plus check `photic_duration_multiplier`, default `max_prescribed_lux = 10_000.0`, and non-pregnant/non-sensitive `daily_caffeine_cap_mg = 400.0`.
- [ ] **Step 2:** Strengthen `proof_sleep_budget_bounds` to verify the exact `[360, 570]` target clamp, `max_continuous_sleep_slots * 15 <= min(600, target + 90)`, and `max_rolling_24h_sleep_slots * 15 <= min(660, target + 120)`.
- [ ] **Step 3:** Upgrade `proof_caffeine_rolling_cap_exact_24h_boundary_and_nan` to use symbolic `t1`, symbolic `mg1`/`mg2`/`cap_mg`, cover exact `DAY_MS` / `DAY_MS - 1` boundary, negative/NaN/`+Inf` doses, and also exercise the shipped `caffeine_rolling_cap_exceeded` path (not just `rolling_two_doses_exceed_cap_core`).
- [ ] **Step 4:** Upgrade `proof_split_trip_segments_partition` to call the actual `split_trip_segments` function and assert non-empty monotonic partition.
- [ ] **Step 5:** Upgrade `proof_validator_rejects_amplitude_below_floor_and_nan` to symbolically check `validate_amplitude_floor(x, xc)` for finite `x, xc` and non-finite inputs, and `proof_validator_rejects_contraindicated_melatonin` to symbolically check all `ActionType`/gate combos.
- [ ] **Step 6:** Run `cargo kani -p ce-verify` (if runnable with installed toolchain) and `cargo clippy -p ce-verify --all-targets -- -D warnings`.
- [ ] **Step 7:** Commit (`fix(ce-verify): strengthen Kani harnesses on shipped code paths`).

---

### Task 4: Harden `ce-verify-verus` postconditions and CI / coverage gates
**Files:**
- Modify: `packages/circadian_engine_rs/crates/ce-verify-verus/src/lib.rs`
- Modify: `.github/workflows/ci.yml`
- Modify: `scripts/package_gate.sh`

- [ ] **Step 1:** Add meaningful `ensures` postconditions and overflow-prevention `requires` clauses to `ce-verify-verus/src/lib.rs` (`caffeine_rolling_cap_exceeded_ng` tied to `window_sum_ng`, `segments_partition_and_monotone`, `primary_tiling_sound`, and full `clinical_gate_evaluate` flags matching `ce-core::evaluate_clinical_gates_core`).
- [ ] **Step 2:** Fix `.github/workflows/ci.yml`:
  - Fix `rust-verify-heavy` paths to `packages/circadian_engine_rs/crates/ce-verify-verus/src/lib.rs`, `formal/lean`, and `formal/dreal/run_dreal.sh`, and fail explicitly if a heavy verifier is requested without being installed (or keep clear skip warnings + status output).
  - Remove `|| true` from `rust-verify-fast` condition so path filtering actually works.
  - Restore Rust coverage floor comment/value in `ci.yml` and `scripts/package_gate.sh` (note current actual measured coverage honestly and document target 95%).
- [ ] **Step 3:** Run `cargo clippy --workspace --all-targets -- -D warnings` and `cargo test --workspace` (plus `rustc --test` on `ce-verify-verus/tests/vector_sync_test.rs` if compatible).
- [ ] **Step 4:** Commit (`fix(ci,verus): fix heavy verifier paths, filter, and Verus postconditions`).

---

### Task 5: Fix `ce-core` input validation gaps & `ce-solver` stage0 / frozen / quick-turnaround / segment bugs
**Files:**
- Modify: `packages/circadian_engine_rs/crates/ce-core/src/jfk_oscillator.rs`
- Modify: `packages/circadian_engine_rs/crates/ce-core/src/melatonin_pk.rs`
- Modify: `packages/circadian_engine_rs/crates/ce-core/src/sleep_caffeine.rs`
- Modify: `packages/circadian_engine_rs/crates/ce-solver/src/stage0.rs`
- Modify: `packages/circadian_engine_rs/crates/ce-solver/src/frozen.rs`
- Modify: `packages/circadian_engine_rs/crates/ce-solver/src/hierarchical.rs`
- Modify: `packages/circadian_engine_rs/crates/ce-solver/src/quick_turnaround.rs`
- Modify: `packages/circadian_engine_rs/crates/ce-solver/src/facade.rs`
- Test: `packages/circadian_engine_rs/crates/ce-solver/tests/solver_parity_test.rs`

- [ ] **Step 1 (RED):** Write failing tests in `ce-solver/tests/solver_parity_test.rs` and `ce-core` covering:
  - `jfk_oscillator::advance_photoreceptor_exact` rejects negative/NaN `dt_h`.
  - `melatonin_pk::step` rejects non-finite `light_drive` and negative/non-finite compartments.
  - `sleep_caffeine::advance_s_modulated` rejects non-finite `caffeine_thresh_mg_l`.
  - `stage0::is_business_hours_excluded` uses `turnaround.destination_offset_min` on multi-leg outbound trips.
  - `stage0` ShiftExcursion target ramp matches `verify_delta_h_at` (consistent sleep-opportunity checking).
  - `hierarchical` merges frozen prefix blocks via `merge_with_frozen` when `replan_from_now = true` and `prior_plan` is present.
  - `quick_turnaround::integrated_misalignment_total` scores `HomeAnchor` against target delta `0.0` (not destination delta) and uses actual checkpoint spacing.
  - `facade::slice_segments` enforces monotonic boundaries and includes the initial checkpoint (`>=`) in segment 0.
- [ ] **Step 2:** Run tests to verify RED.
- [ ] **Step 3 (GREEN):** Implement minimal clean fixes across `ce-core` and `ce-solver` (also fixing duplicate `solar_elevation_deg` call in `stage0.rs`).
- [ ] **Step 4:** Run `cargo fmt --check && cargo clippy --workspace --all-targets -- -D warnings && cargo test --workspace`.
- [ ] **Step 5:** Commit (`fix(ce-core,ce-solver): fix validation, stage0, frozen merge, turnaround, and slicing`).

---

### Task 6: Fix `ce-solver` beam & post-pass clinical gating, caffeine, naps, melatonin, and efficiency
**Files:**
- Modify: `packages/circadian_engine_rs/crates/ce-solver/src/beam.rs`
- Modify: `packages/circadian_engine_rs/crates/ce-solver/src/post_pass.rs`
- Modify: `packages/circadian_engine_rs/crates/ce-solver/src/hierarchical.rs`
- Test: `packages/circadian_engine_rs/crates/ce-solver/tests/solver_parity_test.rs`

- [ ] **Step 1 (RED):** Write failing tests covering:
  - `use_caffeine = false` never emits `CAFFEINE_OK` or `CAFFEINE_CUTOFF` overlays.
  - Caffeine cutoff floor is `6.0 h` general and `12.0 h` for `Cyp1a2Inhibited` / `Pregnancy` / `pregnant_or_nursing`.
  - Caffeine cutoff and `CAFFEINE_OK` snap to 15-minute slot boundaries instead of silently dropping via exact `binary_search`.
  - `clinical_gates` enforced in beam search: `light_perception = false` disallows `SeekLight`, `retinal_disease`/`photosensitizing_meds` caps `SeekLight` lux at `500`, `bipolar_history` blocks advance-zone `SeekLight`.
  - `post_pass::primary_lux_range` reflects the chosen action and respects `max_prescribed_lux`.
  - `add_nap_overlays` respects `use_naps` and emits valid 30/90-min naps only when enabled and permitted.
  - `beam.rs` uses `estimate_tau_c` from `phase_estimator` instead of hardcoded `24.2`, passes `effective_melanopic_lux`, and includes `weights.amplitude` soft barrier in cost.
  - `jfk_oscillator::step_sub` avoids redundant `activation_rate` / `pow` calls per RK4 substep.
- [ ] **Step 2:** Run tests to verify RED.
- [ ] **Step 3 (GREEN):** Implement minimal clean fixes in `beam.rs`, `post_pass.rs`, `hierarchical.rs`, and `jfk_oscillator.rs`.
- [ ] **Step 4:** Run `cargo fmt --check && cargo clippy --workspace --all-targets -- -D warnings && cargo test --workspace`.
- [ ] **Step 5:** Commit (`fix(ce-solver): enforce clinical gates, caffeine rules, naps, and optimize step`).

---

### Task 7: Harden `ce-verify` validator and add negative tests
**Files:**
- Modify: `packages/circadian_engine_rs/crates/ce-verify/src/lib.rs`
- Test: `packages/circadian_engine_rs/crates/ce-verify/tests/validator_test.rs`

- [ ] **Step 1 (RED):** Write failing negative tests in `ce-verify/tests/validator_test.rs`:
  - Forged `solved_delta_phi_rad` (differing from expected shortest-path delta) is rejected.
  - Empty checkpoints list when horizon has slots is rejected.
  - Non-finite checkpoint state (`x`, `xc`, `n`, `s`) is rejected.
  - `MELATONIN` in `AirportTransit` or `TakeoffLanding` (`melatonin_forbidden`) is rejected.
  - Overlay with non-slot-aligned `end_utc_ms` (when `end_utc_ms > start_utc_ms`) is rejected.
  - `NAP` outside sleep opportunity is checked / rejected when forbidden.
  - `validate_plan_result` rejects `SEEK_LIGHT` exceeding `max_prescribed_lux` and `CAFFEINE_OK` when `use_caffeine = false`.
- [ ] **Step 2:** Run `cargo test -p ce-verify` to verify RED.
- [ ] **Step 3 (GREEN):** Implement minimal clean checks in `ce-verify/src/lib.rs`.
- [ ] **Step 4:** Run `cargo fmt --check && cargo clippy --workspace --all-targets -- -D warnings && cargo test --workspace`.
- [ ] **Step 5:** Commit (`fix(ce-verify): validate solved_delta_phi, checkpoints, overlays, and clinical rules`).

---

### Task 8: Final verification and audit report summary
- [ ] **Step 1:** Run full Rust verification suite: `cargo fmt --check`, `cargo clippy --workspace --all-targets -- -D warnings`, `cargo test --workspace`, `cargo kani -p ce-verify` (if supported).
- [ ] **Step 2:** Verify `git status` is clean and all commits are on `sharmask7777/audit-jetlag-manager-codebase`.
- [ ] **Step 3:** Send `worker_done` to coordinator summarizing completed tasks (with commit hashes), test/check results, remaining items, and honest toolchain notes.
