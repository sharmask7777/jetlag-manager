# Verification Binding & Gating - Design

**Date:** 2026-12-22
**Status:** Draft for approval
**Approach:** A (Bind & gate) - selected by the requester
**Scope:** `lusca/` (Rust workspace, formal artifacts, CI)

## Intent and why

The Rust circadian engine has four verification layers (Kani, Verus, Lean 4, dReal),
but an audit on 2026-12-22 found that they mostly verify *models of* the engine
rather than the engine itself, that several proofs never run in CI, and that the
Kani harnesses that do exist under-specify their targets. The result is a false
sense of assurance around safety-critical logic (clinical gates, caffeine caps,
sleep budgets, plan certification) while the app's plan-generation path runs an
unverified Dart twin.

This project makes the existing verification *trustworthy and enforceable* before
adding more of it: bind every artifact to shipped code, gate the pipeline so proofs
actually run, and make coverage gaps visible instead of invisible.

This design does **not** decide the Dart/Rust engine question (approach B) or push
the continuous-math proofs deeper (approach C). Both are noted as follow-ups.

## What the audit found (evidence)

| # | Finding | Where |
|---|---------|-------|
| 1 | App plan generation runs the pure-Dart engine; Rust is called via FFI only for two clinical-guard checks | `lusca/lib/core/plan_controller.dart:332`, `clinical_guard.dart:108,141` |
| 2 | Kani is effectively skipped on PRs: `contains(github.event.pull_request.changed_files, ...)` compares an integer count to a string | `.github/workflows/ci.yml:320-323` |
| 3 | Verus/Lean/dReal run only on schedule/dispatch/tags, and soft-skip with a warning when not installed | `ci.yml:336-371` |
| 4 | Kani harnesses compile only under `#[cfg(kani)]`, so normal builds never type-check them | `ce-verify/src/lib.rs:6` |
| 5 | `if let Ok(...)` makes two harnesses pass if the function always returns `Err` | `kani_proofs.rs:25,239` |
| 6 | Sleep-budget harness asserts inequalities, not the exact clamp; context harness proves only order independence | `kani_proofs.rs:19-36,172-209` |
| 7 | Caffeine cap harness uses exactly 2 zero-duration doses; the 2 h expansion loop and multi-dose windows are untested | `kani_proofs.rs:111-169` |
| 8 | `validate_plan_result` (the central certification gate) has no harness | `ce-verify/src/lib.rs:428-489` |
| 9 | `MelatoninPk.lean` claims a full-RK4 proof that the theorem does not contain; its `rhs` omits the synthesis term | `MelatoninPk.lean:20-23,90-174`, `melatonin_pk.rs:177-182` |
| 10 | `SleepCaffeine.effectiveAlertness` models a different formula than shipped `effective_alertness` | `SleepCaffeine.lean:194-200`, `sleep_caffeine.rs:384-393` |
| 11 | `PhaseEstimator.lean` / `SolarEphemeris.lean` prove clamp trivialities only (self-documented) | `PhaseEstimator.lean:11-12`, `SolarEphemeris.lean:10-11` |
| 12 | JFK oscillator RK4/step/derivative have no Lean theorem; only photoreceptor invariance is proven | `jfk_oscillator.rs:220-290` |
| 13 | Verus vector sync checks 2 fields, 20 vectors, all `use_melatonin=false`, with a mask layout that does not match the diff-harness layout | `ce-verify-verus/tests/vector_sync_test.rs:8-38`, `discrete_parity_test.rs:265-273` |
| 14 | Three inconsistent sleep-cap implementations (validator Sleep\|Nap, beam Sleep\|Nap, post_pass Sleep only); solver caffeine dosing lacks the validator's epsilon/fail-closed semantics | `ce-verify/src/lib.rs:667-706`, `beam.rs:448-473`, `post_pass.rs:68-88` |
| 15 | `relabel_strategy` rewraps certified plans without re-validation; segment slices are never re-validated | `quick_turnaround.rs:191-192`, `facade.rs:149-216` |
| 16 | `compliance_confirmed` is discarded; 90-min nap labelled `Recovery75Min`; stage0 silently falls back to `(0,0)` coords | `hierarchical.rs:71`, `post_pass.rs:451-459`, `stage0.rs:366-396` |
| 17 | ce-ffi (the only Rust the app calls) has no formal or UB-checked coverage; ce-types validators are unproven but assumed by every clinical proof | `ce-ffi/src/lib.rs`, `ce-types/src/lib.rs` |
| 18 | Design doc claims Tier-3 Kani proofs on `ce-solver` that do not exist; "10,000 differential fuzz cases" vs 200 rust-only in CI | `docs/superpowers/specs/2026-12-19-...-design.md:135-137,182-189`, `ci.yml:297-301` |

## Goals

1. Every formal artifact is traceable to shipped code, and every shipped public
   function has an explicit verification status.
2. The verification pipeline runs on every change that can affect it and fails
   closed when a verifier is unavailable in a required context.
3. Kani harnesses are non-vacuous, pin exact specifications, and are demonstrated
   to catch semantic mutants.
4. Lean proofs state exactly what they prove; their constants are generated from
   Rust; claims in comments match theorem statements.
5. Solver-side policy logic has a single source of truth shared with the validator.
6. Documentation claims are generated from, or checked against, the artifacts.

## Non-goals

- Deciding whether the Dart or Rust engine is canonical (approach B).
- Proving the JFK ODE/RK4 numerics or other deep continuous-math results (approach C).
- A full IEEE-754 `f64` ↔ exact `ℝ` refinement theorem.
- Proving beam-search optimality or termination.
- Rewriting the Dart engine or the frozen Dart oracle.
- Changing the Rust `1.100.0` pin or the Lean `v4.14.0` toolchain.

## Anti-goals (would make this a failure even if it "works")

- A ledger that is generated but never enforced (another green badge).
- Harnesses that pass because assumptions are unsatisfiable.
- Lean theorems renamed to match claims without changing content.
- CI that goes green because a verifier silently skipped.
- Deduplicating solver logic by deleting the strict copy instead of the lax one.

## Constraints

- Kani harnesses stay in `ce-verify` (main workspace, pinned `rustc 1.100.0`);
  Kani's nightly is used only inside the Kani job.
- `ce-verify-verus` remains a separate workspace with the Verus-pinned toolchain.
- The frozen Dart oracle under `tools/diff_harness/dart_ref/` must not be edited
  (its `FROZEN.md` says editing invalidates every parity result).
- CI budget: Kani on PRs should stay under ~15 minutes; mutant runs are nightly.
- Python 3 is available for scripts; no new heavy dependencies.

## Approaches considered

- **A. Bind & gate (chosen):** fix enforcement and linkage first; close gaps
  second. Cheapest per unit of trust, compounds with every future proof.
- **B. One engine:** migrate the app to Rust or delete the Rust twin. Structurally
  removes the "proofs cover a twin" problem, but is a large migration and, if Dart
  wins, makes the Rust proofs irrelevant. Deferred: the ledger will make the
  split's cost visible, which informs B.
- **C. Deep-prove the core:** extend Lean/dReal to the coupled ODE/PK/PD.
  Highest mathematical value, slowest, and does nothing for the process gaps.
  Deferred to the kernels that survive B.

## Design

Workstreams are independent enough to land separately; each has an artifact and
an acceptance check. Phasing is at the end.

### Disagreement policy (decided)

When a new exact harness disagrees with shipped behavior:

- **Intent is clear** (documented spec, an invariant the sibling function already
  enforces, or a safety property): fix the shipped code in a separate reviewed
  commit, gated by the certification tests and the solver parity tests.
- **Intent is ambiguous**: encode current behavior in the harness with a
  `// KNOWN DEFECT:` note and file it; do not guess.
- Every disagreement found is listed in the final report whether fixed or recorded.

### WS1 - Gate the pipeline

**Changes**
- `ci.yml`: `rust-verify-fast` runs on **every** PR (drop the broken `if:`).
  Keep `-p ce-verify`. Pin the Kani version in the action inputs rather than
  floating (`kani-github-action` with an explicit `kani-version`).
- Add per-harness `#[kani::unwind(N)]` attributes wherever a loop is reachable
  (caffeine expansion, rolling windows, slot loops) so unwinding is explicit
  and local, not a hidden default.
- `rust-verify-heavy`: install the tools instead of hoping for them.
  - Lean via `leanprover/lean-action` (reads `lean-toolchain`).
  - Verus from a pinned release, installed by `scripts/install_verus.sh`,
    version recorded in `formal/toolchain-versions.env`.
  - dReal via a pinned Docker image.
  - Remove the soft-skip branch: in the heavy job, a missing tool is a failure.
    Keep a separate `make verify-heavy-local` for developer machines that warns.
- Keep `rust-verify-heavy` on schedule/dispatch/tags (not every PR) because
  Lean `lake build` and Verus are slow, but make it **fail-closed**.
- Add `cargo miri test -p ce-ffi` on nightly (separate job) for the unsafe FFI
  boundary.

**Acceptance**
- A PR touching `lusca/` shows the Kani job running (not skipped).
- A scheduled heavy run executes Verus, Lean, and dReal - the log shows all three
  ran, and the job fails if any is missing or fails.
- `#[kani::unwind]` is present on every harness with a loop; documented in the
  ledger notes.

### WS2 - Verification ledger

**Artifacts**
- `lusca/formal/verification-ledger.toml` - one entry per shipped public function
  across `ce-types`, `ce-math`, `ce-core`, `ce-solver`, `ce-verify`, `ce-ffi`,
  `ce-cli` (and the `ce-verify-verus` model functions).
- `lusca/scripts/check_verification_ledger.py` - CI-enforced checker.
- `lusca/formal/VERIFICATION.md` - generated summary table (checked for freshness).

**Schema**
```toml
[[function]]
path = "ce-core::sleep_policy::sleep_budget_for_window"
status = "partial"            # proven_shipped | proven_model | partial | uncovered | not_applicable
artifacts = ["kani:proof_sleep_budget_bounds"]
linked_by = []                # equivalence tests for proven_model
notes = "bounds asserted, exact clamp not pinned"
```

**Checker behavior** (fails the build on any violation):
1. Enumerate shipped functions in each crate's `src/`: `pub fn`, `pub const fn`,
   `pub extern "C" fn`, and inherent methods on public types. Trait-impl methods
   are included when they contain non-trivial logic and may be marked
   `not_applicable` with a reason. ce-ffi's `extern "C"` exports must appear -
   they are the only Rust the app calls.
2. Enumerate Kani harness names (`#[kani::proof] fn NAME`), Lean theorem names
   (`theorem NAME`), and Verus `exec`/`spec` function names.
3. Every shipped public function must appear exactly once in the ledger.
4. Every artifact referenced must exist; `proven_*` requires at least one artifact;
   `proven_model` requires at least one `linked_by` entry.
5. Regenerate `VERIFICATION.md`; fail if it differs from what is committed.

**Seeding policy:** start every function as `uncovered`; assign `partial`/`proven_*`
only where the audit confirmed an artifact. The ledger is meant to be uncomfortable
at first - that is the point.

**Acceptance:** checker passes on the seeded ledger; adding a new `pub fn` without
a ledger entry fails CI (demonstrated by a test fixture); `VERIFICATION.md` is
fresh.

### WS3 - Harness quality (non-vacuity, exactness, mutants)

**Rules applied to every harness in `kani_proofs.rs`**
- No `if let Ok`/`if let Some` guarding assertions on inputs that must succeed:
  assert `Ok` for valid preconditions (e.g. `sleep_budget_for_window(0, 600).is_ok()`),
  or use `.expect()` with a comment.
- Assert exact specifications where the spec is exact:
  - `target_sleep_min == habitual.clamp(360, 570)`;
  - `max_continuous_sleep_slots == min(600, target+90)/15`;
  - `max_rolling_24h_sleep_slots == min(660, target+120)/15`;
  - `Err` iff `!is_valid_sleep_window`.
- Add `kani::cover!` for each major outcome (e.g. exceeded true and false,
  employment of each branch) so a harness cannot silently stop exploring.
- Characterization, not just a property: e.g. context mask asserts the exact
  `ContextEnv` at window boundaries, not merely `fwd == rev`.

**Mutation testing (nightly)**
- `lusca/formal/mutants.toml`: list of `{ file, find, replace, harness }`.
- `lusca/scripts/kani_mutants.sh`: applies each mutant with `git apply`,
  runs `cargo kani -p ce-verify --harness <harness>`, expects FAILURE,
  reverts, and reports a kill matrix.
- Seed set (at least): sleep-budget clamp swap; remove `earlier_ms > cutoff_ms`
  branch; `DAY_MS` → `DAY_MS - 1`; invert bipolar gate; floor `0.45` → `0.44`;
  melatonin gate `!effective` → `effective`.
- **Acceptance:** every harness kills at least 2 mutants; the kill matrix is
  attached to the nightly run; a surviving mutant is treated as a bug in the
  harness (fix the harness or delete the claim).

**Lean non-vacuity and axiom hygiene**
- `formal/lean/CircadianProofs/NonVacuity.lean`: for each theorem with
  hypotheses, a concrete `example` instantiating them (proves the hypotheses are
  jointly satisfiable - a theorem with contradictory hypotheses cannot have one).
- `formal/lean/CircadianProofs/Axioms.lean`: `#print axioms` for every theorem;
  a CI grep fails on `sorryAx` (beyond the existing zero-`sorry` source scan).
- `lakefile.lean`: `warningAsError := true` so `sorry` and deprecated tricks fail
  the build.

### WS4 - Model ↔ code equivalence

**Verus**
- Fix the mask mapping: `vector_sync_test.rs` must map `discrete.json`'s mask bits
  to the Verus model's documented bit layout explicitly, with a comment per bit.
- Assert **all** result fields (phase-advance, lux, melatonin, caffeine cap, multiplier),
  not two.
- Include `use_melatonin = true` vectors.
- Add a generated vector file `tools/diff_harness/vectors/verus_model_sync.json`,
  produced by a new `ce-cli` subcommand from the **shipped production function each
  model claims to mirror** - wherever it lives (`ce-core::sleep_budget_for_window`,
  `ce-core::evaluate_clinical_gates`, `ce-verify`'s caffeine checker, the solver
  tiling checker), not just `ce-verify` exports. `ce-cli` owns the adapters
  (mg → ng conversion, typed structs → slices). A model whose production
  counterpart cannot be called through a faithful adapter is recorded in the
  ledger as `proven_model` with no `linked_by` entry - a known gap, never a pass.
  The file is consumed by `ce-verify-verus/tests/`; CI regenerates it and fails
  on drift.
- Document the modeling boundary for caffeine: the model uses integer nanograms,
  so equivalence holds only after explicit conversion `ng = round(mg * 1e6)`; the
  test must state and check that conversion's tolerance.

**Lean**
- Generate `CircadianProofs/Constants.lean` from the Rust constants
  (`scripts/gen_lean_constants.py`, checked in and regenerated in CI): each constant
  is a Lean `def` with the shipped literal.
- In each Lean module, add `example : (2.8188 : ℝ) = Constants.betaIp`-style
  bridge lemmas where a hard-coded numeral appears in a theorem statement. If Rust
  drifts, the bridge lemma stops compiling - without rewriting the `ring` proofs.
- `ce-core/tests/lean_model_parity_test.rs`: for each Lean `noncomputable def` that
  models a shipped function, a Rust transcription of the Lean definition compared
  against the shipped function over a grid of inputs (branch boundaries included).
  The transcription lives next to a comment pointing at the Lean definition; drift
  is caught by review plus the constant sync.
- Fix the `effectiveAlertness` model first (WS5) so parity can pass.

**Acceptance:** `cargo test -p ce-core --test lean_model_parity_test` and the Verus
sync test pass; a deliberate one-line change to a Rust constant breaks CI.

### WS5 - Lean honesty and completeness

**Changes**
- Rewrite each module header to state exactly what is proven, in the existing
  scope-note style, with Rust file:line references.
- `MelatoninPk.lean`:
  - Include the synthesis term in `rhs` (`dh1 = -ka*h1 + synthesis`), with
    `0 ≤ synthesis` hypotheses in the theorems.
  - Prove the **full RK4 update** non-negativity (all four stages and the
    `h/6*(k1+2k2+2k3+k4)` combination), or delete the claim from the header.
    Preference: prove it.
- `SleepCaffeine.lean`: replace `effectiveAlertness` with the shipped formula
  `(base + (1-base) * (G_MAX*c / (c + IC50))).clamp(0,1)` and prove it stays in `[0,1]`
  for `c ≥ 0`, `base ∈ [0,1]`.
- Keep `PhaseEstimator`/`SolarEphemeris` as-is but rename nothing: their scope notes
  already say they prove clamps only; the ledger records them as `partial`.
- Do **not** attempt the JFK RK4 proof here (approach C).

**Acceptance:** `lake build` with warnings-as-errors; headers match statements
(reviewer check); non-vacuity and axiom files pass.

### WS6 - Close the top shipped-code gaps (Kani)

Ordered by risk. Each is a new harness with an exact property.

1. `proof_sleep_budget_exact` - replace the weak harness (see WS3).
2. `proof_is_valid_sleep_window_boundaries` - endpoints in `[0,1439]`; duration
   `240` and `720` inclusive; equal endpoints invalid; out-of-range rejected.
3. `proof_sleep_opportunity_membership` - periodicity in 24 h, window boundary
   exactly at `target_sleep_min`, shifted-window behavior for symbolic
   `target_delta_h`.
4. `proof_segment_split_boundary` - gap `36 h` does not split, `36 h + 1 ms` does;
   segment types Outbound/Homebound; indices and leg coverage exact.
5. `proof_context_mask_classification` - single leg: exact env at
   `dep-120m-1, dep-120m, dep-1, dep, dep+30m-1, dep+30m, arr-30m-1, arr-30m, arr-1,
   arr, arr+60m-1, arr+60m`; overlapping legs: precedence TakeoffLanding > InFlight >
   Transit; order independence with 3 legs.
6. `proof_caffeine_rolling_multi_dose` - 3 zero-duration doses with symbolic
   times/doses; compare `caffeine_rolling_cap_exceeded` against a mathematical
   spec (for each dose j, sum of doses in `[t_j - DAY_MS, t_j]`; exceeded iff
   `> cap + epsilon`), written independently of the implementation.
7. `proof_caffeine_dose_expansion` - one block of duration `4 h`, boundary past
   the end: with a cap just below `2*mg` it must exceed; just above, not - pinning
   that exactly `ceil(duration/2h)` doses were generated.
8. Validator helpers (each its own harness): `validate_nap_tiers`,
   `validate_continuous_sleep_cap`, `validate_rolling_sleep_cap`,
   `validate_checkpoints` (amplitude), `has_checkpoint_in_advance_zone`
   (`h_until_cbt == 18.0` boundary), `target_delta_at` (bounded by `delta_phi`,
   monotone for positive delta, `0` before ramp start, `delta_phi` after ramp end).
9. `proof_shortest_shift_delta_phi_wrap` - result in `(-π, π]`, antisymmetry mod
   `2π`, zero at equal offsets.
10. ce-types constructors: `ActionBlock::new` rejects inverted ranges;
    `FlightLegUtc::new` rejects `arr <= dep` and offsets outside `[-720, 840]`.
11. `canonical_json_sha256` is not a Kani target: add cross-language golden-hash
    tests (Dart and Rust produce identical hashes for shared fixtures) and a
    proptest round-trip.

**Acceptance:** each harness kills its seed mutant; ledger updated; Kani PR job
stays under budget (measure and record).

### WS7 - Solver shadow logic removal

**Changes**
- Move continuous/rolling sleep-cap counting into `ce-core` as one pure function
  (Sleep|Nap semantics matching the validator), used by `ce-verify`, `beam`, and
  `post_pass`. Delete the three copies. Add a Kani harness for the shared function.
- Move the caffeine-cap check used for dosing into a shared function with the
  validator's epsilon and fail-closed semantics; `beam` calls it.
- `relabel_strategy`: re-validate the relabelled plan in `quick_turnaround`
  (call `validate_plan_result` on the winning plan) or document the relabel as
  presentation-only with an assertion that the plan is unchanged. Preference:
  re-validate.
- `facade::slice_segments`: return `CertifiedPlan` per slice by re-validating, or
  stop exposing slices as shippable plans.
- `compliance_confirmed`: enforce it in the retry loop or delete the parameter.
- Nap tiers: one `NapTier::duration_slots()` used by `post_pass` and the validator;
  fix the `Recovery75Min` / 6-slot mismatch (rename or correct the span; keep DB
  strings stable if persisted, and document).
- `stage0::active_lat_lon`: return `Result` and propagate a missing airport
  instead of `(0.0, 0.0)`.
- The convergence retry loop: make `_relax` actually relax something, or remove it.

**Acceptance:** `grep` shows one implementation of each policy; solver parity tests
pass; Kani harness for the shared cap functions; a plan that used to fail
certification now either passes or is rejected with a documented reason.

### WS8 - Documentation truth

- Update `2026-12-19-rust-circadian-engine-verification-design.md`: mark Tier-3
  solver proofs as roadmap or delete them; correct the G3 "every algorithm class"
  claim; state the Dart/Rust runtime split; align the fuzz-case claim with CI.
- `formal/README.md`: the verification boundary (what each tool owns, what is a
  model, what is a proof about exact ℝ vs f64), linking to the generated ledger.
- Any remaining claim in docs must point to an artifact or be labelled roadmap.

**Acceptance:** the docs reviewer can trace every formal claim to a ledger entry.

## Phasing

- **Phase 0 (quick wins):** WS1 CI fix + unwind attributes; WS3 non-vacuity and
  exactness edits; WS5 header corrections; ledger checker skeleton.
- **Phase 1 (trust):** WS2 full ledger; WS4 Verus alignment + Lean constants;
  WS3 mutant script with a seed set; WS1 heavy-job installation.
- **Phase 2 (gaps):** WS6 harnesses in the order listed; WS7 solver dedupe and the
  certified-plan fixes.
- **Phase 3 (honesty):** WS8 docs; final generated report.

## Success criteria

- Kani runs on every PR; the heavy job runs all three tools nightly and fails closed.
- 100% of shipped public functions are classified in the ledger; the report is fresh.
- Every Kani harness kills ≥2 mutants and contains no unguarded `if let Ok`.
- Lean builds with warnings-as-errors, has no `sorryAx`, and every model constant is
  generated from Rust.
- The Verus sync test checks all fields on correctly mapped masks, including
  `use_melatonin = true`.
- One shared implementation of sleep/caffeine caps across validator and solver.
- No formal claim in the docs lacks an artifact.

## Risks

| Risk | Mitigation |
|------|------------|
| Kani runtime explodes on multi-dose/validator harnesses | Per-harness unwind bounds; cap symbolic dimensions (3 doses, 2 blocks); move heavyweight ones to nightly |
| Installing Verus/Lean in CI is flaky or slow | Pin versions in `formal/toolchain-versions.env`; cache elan/lake; fail-closed only in the heavy job |
| Ledger becomes stale bureaucracy | Generated report is checked; entries are required by the checker, not by hand |
| Mutant script is slow or flaky | Nightly only; deterministic seed set in `mutants.toml`; revert in a `trap` |
| Solver dedupe changes behavior | Parity tests + certification gate; land one extraction at a time |
| Lean constants generation breaks existing proofs | Bridge lemmas instead of rewriting statements |
| Scope creep into B/C | Non-goals are explicit; ledger makes B's cost visible for a later decision |

## What's left to the builder

- Exact Kani version pin and unwind values (measure per harness).
- Exact Verus release to pin and the install script details.
- Ledger entry statuses for the ~150 shipped functions (seeded from the audit,
  then reviewed).
- Which mutants to seed per harness beyond the listed minimum.
- Whether `NapTier` DB strings are persisted (decides rename vs fix span).
- Whether `compliance_confirmed` has callers that rely on it.
- Concrete CI job names, caches, and timeout values.
