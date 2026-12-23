# Verification Gap Closure Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Close the remaining verification and solver-correctness gaps left open by the 2026-12-22 "Verification Binding & Gating" project, raise mutation coverage to the spec's bar, and clear the review-ledger's cheap-win minors.

**Architecture:** Solver policy logic is de-duplicated into single `ce-core` functions that the Kani-proven validator also uses; certified plans are re-validated after every mutation; the remaining pure decision functions get exact Kani harnesses; the ledger checker and its consumers get the robustness fixes the reviews listed.

**Tech Stack:** Rust 1.100.0 workspace (`ce-*`), Kani 0.68.0 (isolated nightly), Verus (`ce-verify-verus`), Lean 4 v4.14.0 + Mathlib, Python 3.11+ (`tomllib`), pytest, GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-12-22-verification-binding-and-gating-design.md` (the binding authority). This plan also closes items recorded in the SDD ledger of the first plan; each task names its origin (`WS6`/`WS7` = design workstreams, `ledger:` = a deferred review minor).

## Global Constraints

- Rust stays pinned to `1.100.0`; Kani runs only in the Kani job; Verus only in `ce-verify-verus`.
- Lean stays on `v4.14.0`; the tree must build with `warningAsError`; no `sorry`.
- No `#[kani::stub]`, no edits to the frozen Dart oracle `tools/diff_harness/dart_ref/`.
- Every new Rust item needs rustdoc; `clippy -D warnings`; conventional commits.
- Ledger rule: the ledger never overstates - `proven_*` requires a real artifact, `proven_model` requires a `linked_by` entry.
- A certified `PlanResult` may only be mutated through a path that re-validates it, or the mutation must be documented as presentation-only.
- Files under `packages/circadian_engine_rs/crates/ce-verify-verus/target/` are tracked build artifacts - never commit changes to them.
- Work happens on branch `verification-gap-closure` in the `lusca` worktree.

## Review Focus

1. **A certified plan is never silently invalidated** (relabel/slice/merge paths): a reasonable user expects `CertifiedPlan` to mean "validated", so any post-certification mutation without re-validation - Tasks 3 and 6.
2. **The solver's internal cap checks agree with the validator's** (sleep windows count `Sleep|Nap`; caffeine uses the same epsilon/fail-closed rule): a plan the solver believes legal must not be one the validator rejects, and vice versa - Tasks 1 and 2.
3. **Boundary instants in the new harnesses** (18.0 h advance-zone edge, 24 h sleep-opportunity period, i64 wrap in `shortest_shift_delta_phi`, offset range ends): off-by-one on a boundary - Task 7, 8, 9.
09: **Degenerate inputs** (empty legs/blocks, count 0/1, index == count-1): typed result, never a panic - Tasks 7-9.
5. **Ledger honesty after the robustness changes** (unknown entries rejected, `linked_by` values real, Lean artifacts keyed by module path): no accepted-but-false entries - Task 11.

---

### Task 1: Shared sleep-cap counter (WS7)

**Files:**
- Modify: `packages/circadian_engine_rs/crates/ce-core/src/sleep_policy.rs`
- Modify: `packages/circadian_engine_rs/crates/ce-verify/src/lib.rs`
- Modify: `packages/circadian_engine_rs/crates/ce-solver/src/beam.rs`, `post_pass.rs`
- Modify: `packages/circadian_engine_rs/crates/ce-verify/src/kani_proofs.rs`
- Test: `packages/circadian_engine_rs/crates/ce-core/tests/sleep_caps_test.rs`

**Interfaces:**
- Consumes: `ce_types::ActionType` (`Sleep`, `Nap`).
- Produces:
  - `pub fn ce_core::sleep_policy::sleep_cap_violation(slot_actions: &[ActionType], max_continuous_slots: i32, max_rolling_24h_slots: i32) -> Option<SleepCapViolation>` where `pub enum SleepCapViolation { Continuous { at_index: usize, run_slots: i32 }, Rolling24h { at_index: usize, window_slots: i32 } }`
  - `pub const ce_core::sleep_policy::ROLLING_SLEEP_WINDOW_SLOTS: i32 = 96` (already exists).

- [ ] **Step 1: Write the failing test**

`sleep_caps_test.rs`: for actions `[Sleep, Nap, Sleep, Neutral, Sleep × 100]` with `max_continuous = 2`, expect `Some(Continuous { at_index: 2, run_slots: 3 })` (Sleep+Nap+Sleep is one run because both are sleeping actions); with `max_rolling_24h = 6` expect `Some(Rolling24h { ... })`; with generous caps expect `None`; empty slice → `None`.

- [ ] **Step 2: Run it - RED**

Run: `cargo test -p ce-core --test sleep_caps_test -v`
Expected: FAIL - `sleep_cap_violation` not found.

- [ ] **Step 3: Implement `sleep_cap_violation`**

Single pass counting `is_sleeping_action` (Sleep|Nap) for continuous runs and a 96-slot trailing window (saturating arithmetic like the validator). Then replace the three copies:
- `ce-verify/src/lib.rs::validate_continuous_sleep_cap`/`validate_rolling_sleep_cap` → call the shared function and map the violation to `EngineError::InvalidArgument`.
- `ce-solver/src/beam.rs::can_sleep_within_budget` → use it for the cap checks (keep its arena walk for remaining-slot bookkeeping).
- `ce-solver/src/post_pass.rs::sleep_caps_satisfied` → `sleep_cap_violation(...).is_none()`.

- [ ] **Step 4: Add a Kani harness**

`proof_sleep_cap_violation_matches_spec`: symbolic `actions: [ActionType; 3]` (all 7 variants each) and caps `1..=3`; compare against an independent window-sum spec written in the harness; assert `None` iff every contiguous run ≤ cap and every 96-window ≤ rolling cap (for 3 slots the window is trivially the prefix, state that in a comment). Run: `cargo kani -p ce-verify --harness proof_sleep_cap_violation_matches_spec` → SUCCESSFUL.

- [ ] **Step 5: Full checks and commit**

Run: `cargo test -p ce-core -p ce-verify -p ce-solver` → all green.
```bash
git add packages/circadian_engine_rs/crates/ce-core packages/circadian_engine_rs/crates/ce-verify packages/circadian_engine_rs/crates/ce-solver
git commit -m "refactor(ce-core,ce-verify,ce-solver): single sleep-cap implementation"
```

---

### Task 2: Shared caffeine dosing check (WS7)

**Files:**
- Modify: `packages/circadian_engine_rs/crates/ce-core/src/sleep_caffeine.rs` (add the pure check) or `ce-verify/src/lib.rs` if it must stay with `ActionBlock`
- Modify: `packages/circadian_engine_rs/crates/ce-solver/src/beam.rs`
- Test: `packages/circadian_engine_rs/crates/ce-verify/tests/validator_test.rs`

**Interfaces:**
- Consumes: `rolling_two_doses_exceed_cap_core` (proven).
- Produces: `pub fn ce_verify::caffeine_dose_within_cap(at_h: f64, prior: &[(f64, f64)], dose_mg: f64, cap_mg: f64) -> bool` - returns `false` (does not exceed) iff all values are finite and non-negative and the 24 h window sum including `dose_mg` is `<= cap_mg + CAFFEINE_CAP_EPSILON_MG`; returns `true` on any non-finite/negative input (fail closed), reusing `rolling_two_doses_exceed_cap_core` per prior dose.

- [ ] **Step 1: Write the failing test**

In `validator_test.rs`: `caffeine_dose_within_cap(10.0, &[(1.0, 100.0)], 100.0, 200.0)` is `true`; with cap `199.0` it is `false`; with `dose_mg = f64::NAN` it is `false`; a prior dose 25 h older is excluded.

- [ ] **Step 2: RED** - `cargo test -p ce-verify --test validator_test -v` → FAIL (missing fn).

- [ ] **Step 3: Implement and use it in `beam.rs::update_caffeine_state`**

Replace the strict `rolling + dose_mg <= cap` sum with `if caffeine_dose_within_cap(at_h, &prior, dose_mg, cap)`.

- [ ] **Step 4: Kani harness** `proof_caffeine_dose_within_cap` - symbolic finite doses/times in a bounded range, assert it agrees with a two-element window spec and is monotone in `cap_mg`. Run → SUCCESSFUL.

- [ ] **Step 5: Commit**
```bash
git add packages/circadian_engine_rs/crates/ce-verify packages/circadian_engine_rs/crates/ce-solver
git commit -m "refactor(ce-verify,ce-solver): share the fail-closed caffeine dosing check"
```

---

### Task 3: Re-validate certified plans after mutation (WS7)

**Files:**
- Modify: `packages/circadian_engine_rs/crates/ce-solver/src/quick_turnaround.rs`
- Modify: `packages/circadian_engine_rs/crates/ce-solver/src/facade.rs`
- Test: `packages/circadian_engine_rs/crates/ce-solver/tests/solver_parity_test.rs`

**Interfaces:**
- Consumes: `ce_verify::{validate_plan_result, CertifiedPlan}`.
- Produces: `QuickTurnaroundEvaluation`'s winning plan is re-certified; `facade::slice_segments` returns `Vec<(usize, CertifiedPlan)>` (or documented non-shippable `PlanResult`s - prefer `CertifiedPlan`).

- [ ] **Step 1: Failing test** - a quick-turnaround input where the relabelled strategy differs from the plan's original strategy: assert the returned plan's strategy is the relabel and that `validate_plan_result(plan.clone(), &input, Some(mode))` is `Ok` (i.e. the shipped path re-validates). For slices: assert each slice validates, or that the function's return type carries `CertifiedPlan`.

- [ ] **Step 2: RED** (`cargo test -p ce-solver --test solver_parity_test`), then implement:
  - In `quick_turnaround.rs`, after `relabel_strategy`, run `validate_plan_result` on the winner before returning; a failure is an `EngineError`.
  - In `facade.rs::slice_segments`, validate each derived slice and return certified ones; if a slice legitimately cannot validate (horizon mismatch), document it in the doc comment and filter it out rather than shipping it.

- [ ] **Step 3: GREEN**, then run the full solver tests and the certification tests.

- [ ] **Step 4: Commit**
```bash
git add packages/circadian_engine_rs/crates/ce-solver
git commit -m "fix(ce-solver): re-validate certified plans after relabel and slicing"
```

---

### Task 4: Nap tier single source of truth (WS7)

**Files:**
- Modify: `packages/circadian_engine_rs/crates/ce-types/src/lib.rs` (`NapTier`)
- Modify: `packages/circadian_engine_rs/crates/ce-solver/src/post_pass.rs`
- Modify: `packages/circadian_engine_rs/crates/ce-verify/src/lib.rs` (`validate_nap_tiers`)
- Test: `packages/circadian_engine_rs/crates/ce-verify/tests/validator_test.rs`

**Interfaces:**
- Produces: `impl NapTier { pub const fn duration_slots(self) -> usize }` (Power15Min → 2, Recovery75Min → 6) returning durations the validator accepts (30 / 90 min), plus a doc note that the enum names are legacy and the durations are authoritative (or rename with stable `db_value` if nothing persists them; check `db_value` first).

- [ ] **Step 1:** Check `NapTier::db_value` and its persistence; write the ruling in the commit message.
- [ ] **Step 2:** Failing test: `try_build_nap_overlay` output has `end - start == NapTier::duration_slots(tier) * 15 min` and the validator accepts it.
- [ ] **Step 3:** Implement `duration_slots`, use it in `post_pass.rs` (replace the 6/2 literals) and in `validate_nap_tiers` (replace the 30/90 checks).
- [ ] **Step 4:** `cargo test -p ce-types -p ce-verify -p ce-solver`; commit `fix(ce-types,ce-verify,ce-solver): one nap-tier duration source`.

---

### Task 5: stage0 coordinate fallback returns a typed error (WS7)

**Files:**
- Modify: `packages/circadian_engine_rs/crates/ce-solver/src/stage0.rs`
- Test: `packages/circadian_engine_rs/crates/ce-solver/tests/solver_parity_test.rs`

**Interfaces:**
- Produces: `fn active_lat_lon(input: &SolverInput, mid_ms: i64) -> Result<(f64, f64), EngineError>`; `build_stage0_context` propagates the error.

- [ ] **Step 1:** Failing test: `SolverInput::new` requires every leg's airports in the map, so the fallback is unreachable through the public API - test it in a `#[cfg(test)] mod tests` inside `stage0.rs` that calls the private fn with an input missing an airport entry, expecting `Err(EngineError::InvalidArgument)` (add the usual test lint allows).
- [ ] **Step 2:** Change the two `.map_or((0.0, 0.0), ...)`/`_ => (0.0,0.0)` sites to `Err(EngineError::InvalidArgument)` and propagate with `?`.
- [ ] **Step 3:** `cargo test -p ce-solver`; commit `fix(ce-solver): fail on missing airport coordinates instead of (0,0)`.

---

### Task 6: Retry loop and compliance flag (WS7)

**Files:**
- Modify: `packages/circadian_engine_rs/crates/ce-solver/src/hierarchical.rs`
- Test: `packages/circadian_engine_rs/crates/ce-solver/tests/solver_parity_test.rs`

- [ ] **Step 1:** Decide with evidence: grep callers of `solve_with_trace` for `compliance_confirmed`. If none rely on it, delete the parameter and its `let _` (update callers); if they do, make it gate the retry (a non-confirmed compliance result must not be retried into a pass). Record the choice in the commit message.
- [ ] **Step 2:** Make `_relax` real or remove the loop: if the two retries run identical inputs, replace the loop with a single attempt; if a relaxed beam width/tolerance exists, thread `_relax` into `run_beam_search`.
- [ ] **Step 3:** Failing test first: assert one solve invocation per input when no relaxation exists (count via a test-only counter or by asserting the returned trace has one attempt).
- [ ] **Step 4:** `cargo test -p ce-solver`; commit `fix(ce-solver): remove the no-op retry loop and unused compliance flag`.

---

### Task 7: Kani harnesses for the validator's pure helpers (WS6)

**Files:**
- Modify: `packages/circadian_engine_rs/crates/ce-verify/src/kani_proofs.rs`
- Modify: `formal/verification-ledger.toml` (+ regenerate `formal/VERIFICATION.md`)

**Interfaces:**
- Consumes: the private helpers of `ce-verify` (add `#[cfg_attr(kani, kani::proof)]`-visible test entry points only if needed: prefer making the helpers `pub(crate)` and writing the harnesses inside the crate).

- [ ] **Step 1:** Add one harness per helper, each with an independent spec:
  - `proof_nap_tiers`: symbolic duration slots 0..=8 → accepted iff 2 or 6.
  - `proof_continuous_sleep_cap`: symbolic 4-slot action array + cap 1..=4 vs a contiguous-run spec.
  - `proof_rolling_sleep_cap`: 100-slot array is too big; use 4 slots + a `ROLLING_SLEEP_WINDOW_SLOTS` of 2 via a parameterized helper, or prove the shared Task 1 function instead and mark these `partial` with that artifact.
  - `proof_checkpoint_amplitude`: symbolic `(x, xc)` → `validate_checkpoints` Ok iff finite and `x²+xc² ≥ 0.45²`; empty → Err.
  - `proof_advance_zone_boundary`: symbolic phase → `has_checkpoint_in_advance_zone` true iff `h_until_cbt >= 18.0`; pin the exact boundary.
  - `proof_target_delta_bounded`: symbolic `t` → `|target_delta_at(t)| ≤ |delta_phi|`, `t >= ramp_end → delta_phi`, `t <= shift_start → 0`, and monotone for positive delta.
- [ ] **Step 2:** Run each: `cargo kani -p ce-verify --harness <name>` → SUCCESSFUL (30-min timeout each).
- [ ] **Step 3:** Update the ledger entries for the covered helpers to `proven_shipped` with the harness artifacts; regenerate the report; `--check`.
- [ ] **Step 4:** Commit `verify(kani): prove the validator helper contracts`.

---

### Task 8: Kani harnesses for ce-types constructors and delta-phi wrap (WS6)

**Files:**
- Modify: `packages/circadian_engine_rs/crates/ce-verify/src/kani_proofs.rs`
- Modify: `formal/verification-ledger.toml`

- [ ] **Step 1:** Harnesses:
  - `proof_action_block_new`: symbolic start/end → `Ok` iff `end >= start`, and the constructed block preserves both fields.
  - `proof_flight_leg_new`: symbolic times/offsets → `Ok` iff `arr > dep` and both offsets in `[-720, 840]`.
  - `proof_shortest_shift_delta_phi_wrap`: offsets in the valid range → result in `(-π, π]`, `delta(h,d) = -delta(d,h)` mod 2π, `delta(o,o) = 0`.
- [ ] **Step 2:** Run each harness → SUCCESSFUL; update the ledger; commit `verify(kani): prove constructor and delta-phi contracts`.

---

### Task 9: Sleep-opportunity membership harness (WS6)

**Files:**
- Modify: `packages/circadian_engine_rs/crates/ce-verify/src/kani_proofs.rs`

- [ ] **Step 1:** `proof_sleep_opportunity_membership`: symbolic `slot_mid_ms` in a 2-day range, `home_offset_min` in `[-720, 840]`, `sleep_start_min`/`target_sleep_min` valid (240..=720 window), `target_delta_h` in `[-12, 12]`. Assert:
  - 24 h periodicity: `is_in_sleep_opportunity(t) == is_in_sleep_opportunity(t + DAY_MS)`;
  - exact boundary: the first instant outside the window is `start + target_sleep_min` minutes after local midnight in the shifted frame (compute the shifted local minute-of-day in i128 and compare with `elapsed < target`);
  - result `true` iff shifted local time in `[start, start + target)` mod 24 h.
- [ ] **Step 2:** Run → SUCCESSFUL; commit `verify(kani): pin sleep-opportunity membership`.

---

### Task 10: Canonical JSON golden hashes and round-trip (WS6)

**Files:**
- Create: `packages/circadian_engine_rs/crates/ce-types/tests/canonical_json_test.rs`
- Create: `tools/diff_harness/vectors/canonical_hashes.json` (generated from the Dart reference once, checked in)

- [ ] **Step 1:** Failing test: for each fixture, `canonical_json_sha256(&value)` equals the checked-in Dart-generated hash. Generate them with a NEW small Dart script under `tools/diff_harness/` (never inside the frozen `dart_ref/`) that serializes the same fixtures with the app's canonical serializer and prints the SHA-256. Fixtures: `-0.0` → `0.0`, integer-valued floats (`1.0`), large/small exponents, unicode escapes, sorted keys.
  **If Dart and Rust canonicalize differently, that is a finding, not a test to skip:** the app is the shipped reference. Record the difference, align the Rust canonicalizer to the Dart output (or rule the other way with evidence in the commit message), and note it in the ledger.
- [ ] **Step 2:** Add a `proptest` round-trip: serialize → parse → serialize is stable, and NaN/±Inf are rejected.
- [ ] **Step 3:** Run `cargo test -p ce-types`; commit `test(ce-types): pin canonical JSON against the Dart oracle`.

---

### Task 11: Ledger checker robustness (cheap wins)

**Files:**
- Modify: `scripts/check_verification_ledger.py`
- Modify: `scripts/tests/test_check_verification_ledger.py`
- Modify: `formal/verification-ledger.toml` (add the `[links]` registry; regenerate the report)

- [ ] **Step 1:** Add failing tests for:
  1. an entry for a function that does not exist → exit 1 `unknown function: demo::ghost`;
  2. `linked_by = ["nope"]` where `nope` is not a key of the `[links]` table → exit 1;
  3. a Lean artifact for `CircadianProofs/Foo.lean` is recorded as `lean:CircadianProofs.Foo.bar` (module path, not file stem) and a same-stem file in another directory does not collide;
  4. an `impl` header written across two lines does not leak its type onto later functions (`impl S\n{` fixture).
- [ ] **Step 2:** RED, implement, GREEN.
- [ ] **Step 3:** Add `[links]` to the ledger (`vector_sync = "packages/circadian_engine_rs/crates/ce-verify-verus/tests/vector_sync_test.rs"`), regenerate the report, `--check`.
- [ ] **Step 4:** Commit `fix(ledger): reject unknown entries, validate links, key Lean artifacts by module`.

---

### Task 12: Verus test guards and segment-mapping widening (cheap wins)

**Files:**
- Modify: `packages/circadian_engine_rs/crates/ce-verify-verus/tests/vector_sync_test.rs`
- Modify: `packages/circadian_engine_rs/crates/ce-verify/src/kani_proofs.rs`

- [ ] **Step 1:** `mg_to_ng`: assert the input is a whole number of milligrams before casting (`assert_eq!(mg.fract(), 0.0)`) so a future fractional dose fails closed.
- [ ] **Step 2:** Replace `assert!(rows > 0)` with exact counts (read them from the TSV header comment or assert every expected `vmask`/kind appears).
- [ ] **Step 3:** `proof_segment_type_mapping`: make `count` fully symbolic (`kani::assume(index < count && count >= 1)`), removing the `1..=8` cap.
- [ ] **Step 4:** Run `cargo test` in `ce-verify-verus`, `cargo kani -p ce-verify --harness proof_segment_type_mapping`; commit `test(verus,kani): harden vector guards and widen the segment mapping`.

---

### Task 13: Mutation coverage to the spec's bar (WS3 follow-up)

**Files:**
- Modify: `formal/mutants.toml`
- Modify: `formal/README.md` (remove the deviation note once met)

- [ ] **Step 1:** Add at least two mutants for each of the seven harnesses with none (`proof_caffeine_rolling_nan_fails_closed`, `proof_caffeine_rolling_argument_symmetry`, `proof_caffeine_rolling_window_spec`, `proof_caffeine_rolling_i64_overflow_fails_closed`, `proof_context_mask_precedence_overlapping`, `proof_context_mask_precedence_order_independent`, `proof_segment_type_mapping`), e.g.:
  - `rolling_two_doses_exceed_cap_core`: replace the argument swap branch with a non-swapping copy → killed by `_argument_symmetry`;
  - remove the `!cap_mg.is_finite()` guard → killed by `_nan_fails_closed`;
  - `checked_sub(DAY_MS)` → `wrapping_sub(DAY_MS)` → killed by `_i64_overflow_fails_closed`;
  - `DAY_MS` → `DAY_MS - 1` in the window compare → killed by `_window_spec`;
  - swap the takeoff and in-flight checks in `classify_flight_context` → killed by `_precedence_overlapping` and `_precedence_order_independent`;
  - `segment_type_for_core`: `index == 0` → `index == 1` → killed by `_segment_type_mapping`.
- [ ] **Step 2:** `python3 scripts/kani_mutants.py --dry-run` → all unique.
- [ ] **Step 3:** `python3 scripts/kani_mutants.py` → every mutant killed (may take ~10-20 min; 30-min timeout each).
- [ ] **Step 4:** Remove the deviation note from `formal/README.md`/`mutants.toml` header; commit `verify(kani): cover every harness with mutants`.

---

### Task 14: CI polish, docs truth, and the local hook fix (cheap wins)

**Files:**
- Modify: `.github/workflows/ci.yml`
- Modify: `docs/superpowers/specs/2026-12-19-rust-circadian-engine-verification-design.md`
- Modify: `formal/README.md`
- Modify: `.gitignore`
- Modify: `.githooks/pre-push`, `.githooks/pre-commit`

- [ ] **Step 1:** CI: run `cargo test` for `ce-verify-verus` in the PR Rust job (not only nightly); add `timeout-minutes: 120` to the mutants job; pass a narrow `args` to the Kani action in the mutants job (`args: -p ce-verify`).
- [ ] **Step 2:** Docs: correct the 2026-12-19 design's Tier 1 row to ledger-backed items only, change the §5 coverage claim from `>= 95%` to the enforced 84% with the TODO, and add a pointer for "killed all 14" to `formal/README.md`'s mutation section (or drop the sentence).
- [ ] **Step 3:** `.gitignore`: add `formal/lean/.lake/` and `formal/lean/lake-manifest.json` (verify with `git status` that they disappear).
- [ ] **Step 4:** Hook fix: in `.githooks/pre-push` and `pre-commit`, unset the git environment before invoking Flutter:
  ```bash
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX
  ```
  Then run `git push` once **without** `--no-verify` on a trivial commit to prove the gate passes locally (or run `./scripts/check.sh` with the same unset).
- [ ] **Step 5:** YAML parse; commit `ci,docs: gate the model tests per PR and fix the hook environment`.

---

## Self-Review Notes

- **Spec coverage:** WS6 → Tasks 7-10; WS7 → Tasks 1-6; mutation bar → Task 13; ledger robustness → Task 11; Verus/Kani guards → Task 12; docs/CI/hook hygiene → Task 14.
- **Out of scope (deferred by the engine decision):** the Dart/Rust canonical-engine question (approach B). Nothing here changes which engine the app runs.
- **Open to the builder:** exact helper visibility in Task 7, whether `NapTier` names may be renamed (Task 4 checks `db_value` persistence first), and whether `compliance_confirmed` has external callers (Task 6 greps first).
