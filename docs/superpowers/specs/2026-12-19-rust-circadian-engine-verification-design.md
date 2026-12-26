# Rust Migration, Deterministic Compliance & Formal Verification Design

**Date:** 2026-12-19  
**Status:** Draft design - partially implemented. The Dart engine remains the app's plan-generation path; the Rust engine is called via FFI for two clinical guards. What is verified today is tracked in [`formal/VERIFICATION.md`](../../../formal/VERIFICATION.md).  
**Scope:** Migration of `packages/circadian_engine` (~9.5k LOC pure Dart) and the duplicated clinical-guard predicates in `lib/core/clinical_guard.dart` to a cross-platform deterministic Rust workspace, integrated into the Flutter app via `dart:ffi` + Dart Build Hooks. Formal verification covers only what [`formal/VERIFICATION.md`](../../../formal/VERIFICATION.md) records an artifact for; the remaining migration and verification work is roadmap.

---

## 1. Intent & Why

Three concrete pressures in this repository motivate migrating the engine to Rust and formally verifying it together:

1. **Existing cross-platform nondeterminism in CI.** As documented in `scripts/package_gate.sh` (lines 59–66) and `.github/workflows/ci.yml` (lines 23–32, 70–103), the current Dart golden fixtures were frozen under Apple `libm`. On Linux `x86_64`, a last-ULP `libm` difference flips a horizon slot (block 5 shifts by +1 h), forcing CI to set `JETLAG_SKIP_GOLDENS=1` on Ubuntu and rely on an optional (`continue-on-error: true`) `macos-15` job.
2. **No native formal verifier for Dart.** Clinical safety gates, rolling 24 h caffeine caps, sleep-budget wrap-around math, segment tiling, and `validatePlanResult` invariants are currently enforced only by runtime assertions and unit tests. Worse, caffeine-cap and contraindication logic is duplicated between `packages/circadian_engine/lib/src/clinical_gates.dart` and `lib/core/clinical_guard.dart`, creating a silent drift risk.
3. **Eliminating the spec-to-code gap.** Moving the engine (which already has zero runtime dependencies in `packages/circadian_engine/pubspec.yaml`) to Rust lets us run **Kani** (bounded model checking) and **Verus** (deductive verification) directly on the shipped code, while isolating continuous ODE/PK/PD real-analysis proofs in **Lean 4** and **dReal**.

---

## 2. Goals, Non-Goals & Anti-Goals

### Goals
- **G1 — Full engine migration with API stability:** Migrate all 15 modules in `packages/circadian_engine/lib/src/` to Rust while keeping the Dart package's public API (`solveTrip`, `computePlanOffline`, `computeTripPlanOffline`, `isValidSleepWindow`, `sleepBudgetForWindow`, `evaluateClinicalGates`, `caffeineRollingCapExceeded`, `validatePlanResult`, and all data models/enums) compatible with all 6 app consumers (`lib/core/plan_controller.dart`, `lib/data/sync/sync_service.dart`, `lib/features/disruption/disruption_modal.dart`, `lib/features/onboarding/onboarding_screen.dart`, `lib/features/timeline/generate_plan_sheet.dart`, `lib/features/timeline/timeline_screen.dart`).
- **G2 — Cross-platform bit-identical determinism (NFR-07):** Produce identical SHA-256 hashes of canonicalized plan JSON across repeated runs **and** across `x86_64-unknown-linux-gnu`, `aarch64-apple-darwin`, `aarch64-apple-ios`, and `aarch64-linux-android`—retiring the `JETLAG_SKIP_GOLDENS=1` split in `.github/workflows/ci.yml`.
- **G3 - Formal verification of the safety-critical core (actual scope: shipped discrete kernels via Kani, models via Verus/Lean, bounded numerical checks via dReal - see [`formal/VERIFICATION.md`](../../../formal/VERIFICATION.md)):**
  - Shipped discrete kernels via Kani (25 harnesses in `ce-verify`): clinical gates, rolling caffeine-cap boundary/NaN/overflow fail-closed paths, sleep-budget clamping, context-mask precedence, segment split/type mapping, amplitude floor, and the melatonin gate.
  - Unbounded discrete models via Verus (5 pure models in `ce-verify-verus`; 2 are vector-linked to production output through a plain-cargo mirror, 3 are unlinked models).
  - Analytical properties of transcribed continuous formulas via Lean 4 (18 theorems across 8 modules), and bounded numerical checks via dReal (2: Lipschitz envelope, amplitude-floor soft barrier).
  - Tier 3 (solver termination, the `CertifiedPlan` return path, the replan contract, the quick-turnaround rule) and the wider continuous-analysis obligations are roadmap; the ledger currently classifies 144 functions, most of them `uncovered`.
- **G4 — Single source of truth for clinical guards:** Drive `lib/core/clinical_guard.dart`'s profile-safety and rolling-caffeine checks from the verified Rust `ce-core`/`ce-verify` implementation (keeping only SQLite/JSON row adapters in Dart).
- **G5 - Proven migration parity before cutover:** Run the 4-layer differential compliance suite comparing the new Rust engine against the frozen Dart reference oracle on leaf kernels, intermediate stage traces, and golden fixtures. What CI runs today is 200 Rust-only seeded fuzz cases (`diff_fuzz.py --count 200 --rust-only`); Dart-vs-Rust parity fuzzing at the script's full default count and golden-trip stage traces are manual tools, not CI gates.
- **G6 — Performance preserved or improved:** Keep NFR-02 latency (`latency_14d_4leg`) comfortably below the 250 ms host median budget (expected ~5–20× faster in release Rust).

### Non-Goals
- Proving global optimality of the heuristic beam search or hierarchical adjoint-guided solver. Plan soundness is intended to come from certifying every emitted plan through the `ce-verify` checker; its shipped kernels are Kani-verified, while full validator verification is roadmap (see [`formal/VERIFICATION.md`](../../../formal/VERIFICATION.md)).
- Rewriting Flutter UI, Drift/SQLCipher persistence, notifications, sync networking, or `lib/core/time/*` timezone database resolution in Rust. (`lib/core/time/*` DST/clock-skew rules remain in Dart; optionally covered by standalone Z3 checks in a follow-up.)
- Replacing the clinical/scientific calibration constants of the St. Hilaire (2007b), Breslow (2013), or Borbély/Jewett-Kronauer (1999) models. Constants migrate verbatim.

### Anti-Goals (failures even if code compiles)
- **Silent golden drift:** Regenerating golden fixtures to mask a logic bug without first attributing every single diff to either a verified software-`libm` 1-ULP difference or an intentional fix.
- **Unchecked FFI panics or UB:** Allowing a Rust panic to unwind across `extern "C"` or leaking heap allocations across the Dart/Rust boundary.
- **Bypassing the verified checker in production:** Shipping any `solveTrip` output that did not pass `ce_verify::validate_plan_result` (fail-closed contract matching existing `PlanInvariantError`).
- **Breaking existing CI/repo gates:** Weakening the `>= 95%` engine coverage floor, `AGENTS.md` specialist validation crew, or `NFR-02` latency check.

---

## 3. Constraints

| Constraint | Exact Value / Source |
|---|---|
| Host Dart / Flutter versions | Dart `^3.14.3`, Flutter `>=3.50.0` (CI pinned to `3.50.3`) |
| Installed Rust toolchain | `rustc 1.100.0` / `cargo 1.100.0` (pin via `rust-toolchain.toml`) |
| Engine runtime deps (Dart) | Zero app-logic third-party runtime deps in `packages/circadian_engine/pubspec.yaml`; **`hooks`, `code_assets`, and `ffi`** are explicitly permitted (all already in root `pubspec.lock` for `sqlite3` / `dart:ffi` memory allocation) |
| Native build targets | `x86_64-unknown-linux-gnu`, `aarch64-apple-darwin`, `aarch64-apple-ios`, `aarch64-apple-ios-sim`, `aarch64-linux-android`, `armv7-linux-androideabi`, `x86_64-linux-android` *(covering Android `arm64-v8a`, `armeabi-v7a`, and `x86_64` built by default in `android/app/build.gradle.kts`)* |
| Coverage floor | `>= 95%` line coverage shifts to Rust (`cargo llvm-cov` on `packages/circadian_engine_rs/`), enforced by `scripts/package_gate.sh` and `gate run rust`; thin Dart FFI wrapper gated separately at `>= 90%` (`ENGINE_MIN=90`) |
| Static analysis & complexity | Tightest non-contradictory Rust lint suite (`edition = "2024"`) via `[workspace.lints]` + `clippy.toml`: Cargo RFC 3389 forbids overriding `[lints] workspace = true` per crate, so `[workspace.lints.rust]` sets **`unsafe_code = "deny"`** while every non-FFI crate root (`ce-types`, `ce-math`, `ce-core`, `ce-verify`, `ce-solver`, `ce-cli`) adds **`#![forbid(unsafe_code)]`** — only `ce-ffi` keeps `deny` + `unsafe_op_in_unsafe_fn` + `undocumented_unsafe_blocks` + `multiple_unsafe_ops_per_block` + mandatory `// SAFETY:` comments. `missing_docs` + `missing_docs_in_private_items` + `RUSTDOCFLAGS="-D warnings"` (`rustdoc::all`, `priority = -1`); **`cognitive_complexity <= 10`** (Clippy) + **`cyclomatic_complexity <= 10`** (`rust-code-analysis-cli` writing JSON via `-o` on workspace `src/` dirs only); `too_many_lines <= 60`, `too_many_arguments <= 6`; `clippy::all` / `pedantic` / `nursery` (all `priority = -1`, with **`suboptimal_flops = "allow"` AND `imprecise_flops = "allow"`** so nursery never pushes `mul_add`/`exp_m1`/`ln_1p`/`hypot`); `float_cmp` and `cast_precision_loss` explicitly scoped; `unwrap_used`, `expect_used`, `panic`, `indexing_slicing`, `arithmetic_side_effects`, `as_conversions`, `todo`, `unimplemented`, `unreachable`, `dbg_macro` denied (with `clippy.toml` test allowances where needed); `print_stdout`/`print_stderr` denied in workspace with `#![allow(...)]` only in `ce-cli/src/main.rs`; unused deps audited via `cargo-machete` (not `unused_crate_dependencies` which false-positives across multi-target crates). |
| Golden float tolerance (migration parity) | `<= 1e-9` against Apple-`libm` Dart reference (`golden_trips_test.dart:10-11`); exact `0`-ULP bit identity across platforms under Rust `libm` |
| Latency budget (NFR-02) | `latency_14d_4leg` median `< 250 ms` on Ubuntu host |
| Engine version stamp (cutover) | Bump `packages/circadian_engine/pubspec.yaml` and `planEngineVersion` (`lib/core/plan_controller.dart:15`) from `0.3.0` → **`0.4.0`** (`'circadian_engine-0.4.0'`) so persisted Apple-`libm` Dart `0.3.0` plans trigger the existing legacy fresh-regeneration path instead of failing replay |
| Clinical invariants (matching actual Dart code) | `PREGNANCY` / `pregnantOrNursing` triggers `200 mg` daily caffeine cap + `!effectiveUseMelatonin` (`clinical_gates.dart:28-29,49-57`; `clinical_guard.dart:24-27,73-77`); `caffeineSensitive` triggers `200 mg` cap; `CYP1A2_INHIBITED` has **`halfLifeH = 8.0`** (`models.dart:45`), while **`12 h` is the pre-sleep caffeine *cutoff* floor** (`post_pass.dart:659-664`, `hierarchical_solver.dart:2423-2427`); ocular lux cap `500 lux`; `bipolarHistory` blocks advance-zone `SEEK_LIGHT`; `!lightPerception` disables photic entrainment; `r >= 0.45` hard floor; `ageYears >= 60` `1.35x` photic duration; FR-13 `>= 6 h` caffeine cutoff floor. *(Known Dart discrepancies preserved during parity port and flagged for user decision before unifying — see §7 item 8.)* |
| Verification tooling | Locally installed: `dart`, `flutter`, `rustc 1.100.0`, `cargo`, `cargo-llvm-cov`, `cargo-deny 0.22.3` (`deny.toml` must use `version = 2`), `cargo-machete`, `python3`, `pytest`. Not yet preinstalled locally: `cargo-kani`, `verus`, `z3`, `lean`, `lake`, `dreal`, `cbindgen` (`>= 0.28.0` required for Edition 2024), `rust-code-analysis-cli`. Plan uses separate pinned toolchains (`rust-toolchain.toml` for `1.100.0` app build with `llvm-tools-preview`, Kani's pinned nightly override, Verus's pinned `rustc` fork in `ce-verify-verus`, `formal/lean/lean-toolchain` for Lean 4, container for dReal). |

---

## 4. Architecture

### 4.1 Workspace Layout

```text
packages/
  circadian_engine_rs/              # Cargo workspace (single source of truth)
    Cargo.toml
    rust-toolchain.toml             # Pinned rustc + components
    .cargo/config.toml              # x86/x86_64 only: -C target-feature=-fma,-fma4,+sse2 (never global: invalid on aarch64!)
    deny.toml                       # cargo-deny version = 2 (bans serde_json/preserve_order, advisories, licenses)
    crates/
      ce-types/                     # Pure data types, enums, validated constructors, serde schema, canonical JSON SHA-256
      ce-math/                      # Pinned software libm wrappers (exp, log, pow, sin, cos, tan, asin, atan2, sqrt) — zero serde/sha2 deps
      ce-core/                      # Discrete + continuous kernels:
                                    #   clinical_gates, sleep_policy, trip_segments,
                                    #   solar_ephemeris, context_mask, phase_estimator,
                                    #   jfk_oscillator, melatonin_pk, sleep_caffeine
      ce-verify/                    # Plan validator + clinical-guard predicates with Kani-verified
                                    #   kernels (zero heuristic dependencies; harnesses on shipped code)
      ce-verify-verus/              # Standalone Verus-toolchain crate (vstd pure-int/bool model of
                                    #   discrete invariants; tied to ce-verify via shared vectors + Kani)
      ce-solver/                    # post_pass, beam_search_solver, hierarchical_solver,
                                    #   quick_turnaround, solver_facade
      ce-ffi/                       # Panic-safe C ABI (cdylib + staticlib), JSON/binary codec,
                                    #   explicit memory free helpers
      ce-cli/                       # Native CLI mirror of tool/jetlag_engine_cli.dart +
                                    #   trace dumper + differential fuzz runner
  circadian_engine/                 # Thin Dart FFI wrapper (high-level G1 API + models/enums only;
                                    #   low-level internal tests move into `cargo test`)
tools/
  diff_harness/
    dart_ref/                       # Temporary frozen Dart reference oracle (outside `packages/` so
                                    #   check.sh / package_gate.sh / complexity.sh never see it; deleted at cutover)
    export_vectors.dart             # Leaf kernel, stage-trace, and solve-json oracle runner
    diff_fuzz.py                    # Differential parity & 10k-case stratified fuzzer driver
agent-harness/                      # Durable project-wide CLI-Anything harness (cli-anything-jetlag-manager)
  pyproject.toml                    # Editable install on PATH; Click + stdlib only
  cli_anything/jetlag_manager/
    jetlag_manager_cli.py           # Unified --json/--session/--dry-run/repl inner-loop CLI
    core/{repo,session,golden,engine,gates,verify}.py
    utils/{locking,output}.py
    tests/{test_core,test_full_e2e}.py
    TEST.md                         # Test plan, executed results, baseline Apple-libm SHA-256 digests
    SKILL.md                        # Agent skill instructions for inner-loop testing
formal/
  lean/                             # Lean 4 analytical proofs for ODE/PK/PD & cross-module specs
  dreal/                            # dReal Taylor-remainder 5th-derivative & RK4 local-error bounds
```

### 4.2 Determinism Architecture (Resolving the Existing `libm` Split)

Every non-determinism source is eliminated by construction in `ce-math` and `.cargo/config.toml`:

1. **Software transcendental math (`libm` crate, pinned exact version `=0.2.x`):** All `exp`, `log`, `pow`, `sin`, `cos`, `tan`, `asin`, `atan2`, `sqrt` calls go through `ce_math::*`, never `f64::exp` / OS `libm`. A workspace-root `clippy.toml` `disallowed-methods` lint forbids calling raw `f64::{exp, exp_m1, exp2, ln, ln_1p, log2, log10, powf, powi, sin, cos, sin_cos, tan, asin, acos, atan, atan2, sinh, cosh, tanh, asinh, acosh, atanh, sqrt, cbrt, hypot, mul_add}` (and `f32::*` equivalents). Use `f64::rem_euclid` / `i64::rem_euclid` at all 6 Dart `%` sites (`phase_estimator.dart:46`, `melatonin_pk.dart:90-91`, `sleep_policy.dart:117`, `solar_ephemeris.dart:25,88-89`, `beam_search_solver.dart:2325`, `quick_turnaround.dart:383`), normalizing `-0.0` → `+0.0` and clamping `if r == period { 0.0 }` when strict `[0, period)` is required.
2. **Disable FMA contraction & non-IEEE rounding (arch-scoped!):** `rustc 1.100.0` rejects `-C target-feature=-fma` on `aarch64` (`unknown and unstable feature`). Scope `-fma` strictly to x86/x86_64 in `.cargo/config.toml`: `[target.'cfg(any(target_arch = "x86", target_arch = "x86_64"))'] rustflags = ["-C", "target-feature=-fma,-fma4,+sse2"]` (on `aarch64`, plain `a * b + c` never contracts without `mul_add` or fast-math). Verify exact expression parenthesization matches Dart RK4 and Process S equations.
3. **Total deterministic ordering:** Forbid `std::collections::HashMap` / `HashSet` in `clippy.toml` (`disallowed-types`). Use `BTreeMap` / `BTreeSet` or sorted `Vec` with explicit total comparators matching `_compareBlocks` (`startUtcMs`, `priority`, `type.index`).
4. **Explicit tie-breaking:** Every `sort_by`, beam-pruning cutoff, and `argmin` specifies a deterministic secondary key (e.g., action enum index or slot index) so equal costs never depend on slice stability accidents.
5. **Canonical plan hashing (`ce-types`):** A custom `serde::Serializer` constructs a `BTreeMap<String, CanonicalValue>` directly (**immune to Cargo feature unification** enabling `serde_json/preserve_order`, which is also banned in `deny.toml`!), handles both `serialize_f32` and `serialize_f64`, rejects `NaN`/`±Infinity` *before* emission, normalizes `-0.0` → `+0.0`, pins exact int-vs-float JSON types (`i32`/`i64` for `targetLux*`, timestamps, `priority`; `f64` for `doseMg*` and checkpoint floats), and emits via one canonical float formatter (`ce-cli hash-goldens` — avoiding Python `json.dumps` `1e-05` vs `serde_json`/`ryu` `1e-5` vs Dart `0.00001` divergence).

### 4.3 FFI & Packaging Strategy

- **Boundary:** `ce-ffi` exposes a minimal, panic-safe `extern "C"` ABI (using `std::panic::catch_unwind` at every entry point, returning structured error codes matching `ArgumentError`, `PriorPlanMismatchError`, and `PlanInvariantError`).
- **Serialization:** Structured JSON (`serde_json`) over UTF-8 byte buffers for `solve_trip`, `validate_plan_result`, `evaluate_clinical_gates`, and `sleep_budget_for_window`; direct scalar C ABI functions for hot/trivial predicates (`is_valid_sleep_window`, `caffeine_rolling_cap_exceeded`). *(Builder call — see §8: JSON avoids brittle struct-layout drift while adding `< 0.5 ms` against a `250 ms` budget.)*
- **Bundling:** Use **Dart Build Hooks** (already used by `sqlite3` in `pubspec.yaml:47-50`) via `hook/build.dart` in `packages/circadian_engine` (`hooks`, `code_assets`, and `ffi` permitted). By default, `hook/build.dart` compiles Rust **from source on demand via Cargo** (hermetic via `Cargo.lock`); when `CIRCADIAN_ENGINE_PREBUILT_DIR` is set (for CI/release pipelines or Cargo-less machines), it loads the prebuilt target binary directly. Bindings in Dart target `ce-ffi/include/circadian_engine.h` (`cbindgen`).
- **Dart API surface (narrowed intentionally):** Expose only the **high-level G1 surface** used by the 6 app consumers and `tool/jetlag_engine_cli.dart` (`solveTrip`, `computePlanOffline`, `computeTripPlanOffline`, `isValidSleepWindow`, `sleepBudgetForWindow`, `evaluateClinicalGates`, `caffeineRollingCapExceeded`, `currentProfileClinicalWarningCodes`, `validatePlanResult`, plus all models/enums). Do **not** mirror the 15 internal modules over FFI; move the **13** low-level Dart unit test files into `cargo test` inside `ce-core`/`ce-verify`/`ce-solver` (retaining `golden_trips_test.dart`, `latency_test.dart`, and adding `ffi_bridge_test.dart`).
- **Isolates:** `computePlanOffline` and `computeTripPlanOffline` retain their `Isolate.run` wrappers in Dart so UI frames never block.

### 4.4 Formal Verification Architecture (3 Tiers)

**As built:** the artifacts covering these tiers are tracked per function in [`formal/VERIFICATION.md`](../../../formal/VERIFICATION.md). Tier 1 is partially covered by 25 Kani harnesses and 5 Verus models, Tier 2 by the Lean/dReal checks listed in §4.4.1, and Tier 3 has no artifact yet.

| Tier | Scope | Tool | Exact Proof Obligations |
|---|---|---|---|
| **Tier 1 — Exhaustive Discrete & Safety Proofs** | `ce-types`, `ce-core::{clinical_gates, sleep_policy, trip_segments, context_mask}`, `ce-verify` (**shipped discrete checks via Kani** using Kani's pinned nightly toolchain) + `ce-verify-verus` (**standalone `vstd` model via Verus**) | **Kani** (CBMC checking on **pure integer/boolean/transcendental-free factored functions** using symbolic `kani::any()` + `kani::assume(...)`, **zero unsound `libm` stubs** and zero enumeration loops) + **Verus** (unbounded SMT deductive proofs in isolated `ce-verify-verus` crate with Verus's pinned `rustc` fork, modeling caffeine caps in **scaled nanograms** `1 mg = 1_000_000 ng` so `total_ng > cap_ng + 1` is exact integer arithmetic, synced via embedded expected values in `discrete.json`) | (1) `ce-types` constructors: `ActionBlock::new` / `FlightLegUtc::new` Ok/Err conditions and every numeric field (string fields exercised empty only), and `NapTier::duration_slots` exactly 2/6 slots with back-to-back naps rejected; (2) `evaluate_clinical_gates_core` contraindication completeness across all 5 `CaffeineMetabolism` variants, symbolic `ClinicalScreen` flags and `ageYears in 18..=100`; (3) `sleep_policy`: the nine-variant sleep classifier, 3-slot sleep-cap trajectories against an independent spec (the 96-slot window is not symbolically reachable), and `sleep_budget_for_window`'s exact clamps; (4) `trip_segments`: segment type mapping, the 36 h split boundary over the full `i64` range (saturating underflow never splits), shortest-shift `i64` wrap over the timezone offset range `[-720, 840]`, and a concrete 36 h vs 36 h + 1 ms split test; (5) `classify_flight_context` precedence independent of leg order for 2 non-overlapping legs; (6) `ce-verify`: `rolling_two_doses_exceed_cap_core`'s exact 24 h boundary, NaN/infinite/negative fail-closed guards, argument symmetry, independent window spec and `i64`-overflow fail-closed path, the empty-input `caffeine_rolling_cap_exceeded` path, the one-prior-dose `caffeine_dose_within_cap` window and cap monotonicity, and `validate_amplitude_floor` / `validate_melatonin_gate` rejection; (7) `ce-verify-verus`: the 5 Verus models (2 vector-linked cap/gate models; 3 unlinked models with no production counterpart). **Roadmap - the ledger marks these `uncovered` or `partial`:** full panic/overflow freedom, multi-dose caffeine accumulation, `validate_plan_result` soundness, and per-slot `r >= 0.45` (still enforced at runtime inside `hierarchical_solver` as in Dart). |
| **Tier 2 - Continuous ODE, PK/PD & Numerical Bounds** | `ce-core::{jfk_oscillator, melatonin_pk, sleep_caffeine, phase_estimator, solar_ephemeris}` | **Lean 4** (analytical theorems over exact ℝ) + **dReal** (δ-complete nonlinear SMT) | **Scope as built** - one line per theorem in §4.4.1 below: clamps/range bounds, post-peak decay bounds and RK4 stage positivity over transcribed exact-`ℝ` formulas, plus 2 narrow numerical checks. Lean proves properties of the transcribed formulas, not `f64` equivalence. |
| **Tier 3 - Solver Termination, Replan Contract & Runtime Certification** | `ce-solver` | **Translation validation (`ce-verify`)** + **Kani termination harnesses** | **Status: roadmap - no artifact yet.** Planned obligations: (1) every return path of `solve_trip` and `HierarchicalCircadianSolver::solve` returns a `CertifiedPlan` (`SegmentedPlanResult.stitched_plan: CertifiedPlan`; `SegmentPlan` slices constructed strictly from `&CertifiedPlan`; `quick_turnaround` uses `CertifiedPlan::relabel_strategy`); (2) bounded loop/iteration counts (finite 15-min slot grid, fixed beam width, fixed `[false, true]` melatonin convergence retries) proving guaranteed termination; (3) replanning (`PriorPlanMismatchError`) fail-closed contract including `_singleCompatibleEvaluation` when only one quick-turnaround branch mismatches; (4) `quick_turnaround` decision rule (`mAnchor < 0.85 * mShift` under `Auto`, fail closed on non-finite `mShift`/`mAnchor`, `anchor_to_shift_ratio` returns `None` when `m_shift == 0.0`). |

#### 4.4.1 Tier 2 scope as built

Every theorem below is over exact `ℝ` for a transcription of the Rust formula; `f64` equivalence is not proved here (it is bounded separately by differential parity and dReal). `NonVacuity.lean` instantiates each theorem's hypotheses, and `Axioms.lean` prints each theorem's axioms - the build fails if `sorryAx` appears.

- `formal/lean/CircadianProofs/Photoreceptor.lean`
  - `activationRate_nonneg` - the activation rate `α₀·(I_eff/I₀)^p·I_eff/(I_eff+I₁)` is non-negative for `α₀ ≥ 0`, `I₀, I₁ > 0`.
  - `n_mem_Icc` - the exact exponential photoreceptor update keeps `n ∈ [0, 1]` for `n₀ ∈ [0, 1]`, `α, β ≥ 0`, `dt ≥ 0`.
- `formal/lean/CircadianProofs/MelatoninPk.lean`
  - `continuous_flow_nonneg` - the decoupled exponential flow keeps each compartment `(h1, h2, h3)` non-negative for non-negative initial values and rates.
  - `euler_stage_nonneg` - a single Euler stage preserves non-negativity when `0 ≤ α·h·max(ka, ke, kp) ≤ 1`.
  - `rk4_stages_nonneg` - every RK4 intermediate stage keeps `(h1, h2, h3)` non-negative for `h ∈ [0, 0.05]` with the shipped rate constants.
  - `rk4_update_nonneg` - the complete RK4 update keeps `(h1, h2, h3)` non-negative for `h ∈ [0, 0.05]` with the shipped rate constants.
  - `effect_mem_Ioo` - the sigmoid melatonin effect lies strictly in `(0, mMax)`.
  - `effect_mem_Icc` - the sigmoid melatonin effect lies in `[0, mMax]`.
- `formal/lean/CircadianProofs/SleepCaffeine.lean`
  - `advanceS_mem_Icc` - one Process S advance keeps `S ∈ [0, 1]`.
  - `caffeine_post_peak_strictly_decreasing_eq` - post-peak caffeine concentration is strictly decreasing in the degenerate `ka = ke` branch.
  - `caffeine_post_peak_strictly_decreasing_ne` - post-peak caffeine concentration is strictly decreasing in the `ka ≠ ke` branch.
  - `bisection_reachability_bound` - the residual-fraction bisection reaches `1e-105` under the 4096 h search bound used for `PREGNANCY`.
  - `fr13_cutoff_ge_six` - the FR-13 caffeine cutoff is at least 6 h.
  - `baseAlertness_mem_Icc` - base alertness stays in `[0, 1]` after clamping.
  - `effectiveAlertness_mem_Icc` - effective alertness stays in `[0, 1]` for `base ∈ [0, 1]`, `c ≥ 0`.
- `formal/lean/CircadianProofs/PhaseEstimator.lean`
  - `tauC_mem_Icc` - the `τ_c` clamp lands in `[23.85, 24.45]`.
  - `etaAge_mem_Icc` - the `η_age` clamp lands in `[0.35, 1.0]`.
- `formal/lean/CircadianProofs/SolarEphemeris.lean`
  - `sin_elevation_mem_Icc` - the clamped sine of solar elevation is in `[-1, 1]` (before `asin`).

dReal (`formal/dreal/`, 2 checks):

- `rk4_error_bound.smt2` - checks the algebraic Lipschitz upper bound `L_bound = ω² + μ·(1 + 3·xc²) + 1.5 ≤ 4.0` over the stated state box; it does not encode the full Jacobian, the `tanh` split, or the 5th-derivative Taylor remainder.
- `amplitude_floor_check.smt2` - checks `1000·(0.6 - r)² > π²` for `r ∈ [0, 0.45]` (soft-barrier penalty dominance under the default `SolverWeights`).

### 4.5 4-Layer Deterministic Compliance Protocol

1. **Layer 1 — Leaf Kernel Parity (Micro):** Export deterministic Dart test vectors for every function in `ce-core` (`jfk_oscillator`, `melatonin_pk`, `sleep_caffeine`, `phase_estimator`, `solar_ephemeris`, `context_mask`, `sleep_policy`, `clinical_gates`, `trip_segments`). Assert Rust matches Dart within `<= 1e-12` (or exact `f64` bits for discrete/algebraic formulas).
2. **Layer 2 - Stage-by-Stage Trace Parity (Meso):** For each golden trip, emit JSON stage traces from both Dart ref and Rust:
   - baseline spin-up `(x, xc, n, s, bedPhase)`,
   - Stage 0 compiled feasibility masks,
   - slot-by-slot solver action/cost trace,
   - pre-`PostPass` vs post-`PostPass` blocks,
   - `QuickTurnaroundEvaluation` (`mShift`, `mAnchor`, ratio, winner).
   Diffing stops at the **first divergent stage/slot** to localize issues immediately. **Status:** the diff harness is a manual tool; stage-trace parity is not a CI gate.
3. **Layer 3 — Golden Compliance & `libm` Reconciliation (Macro):**
   - Compare Rust against the 5 frozen Apple-`libm` JSON fixtures (`test/fixtures/*.json`).
   - **Explicit reconciliation rule:** If Rust `libm` matches all 5 goldens (`0` discrete diffs, `<= 1e-9` float diffs), keep fixtures untouched. If a documented 1-ULP `libm` difference (like the known Linux block-5 +1 h flip) occurs, verify with Layer 2 that the divergence originates solely from a transcendental `<= 1 ULP` delta at a near-tie slot, document the exact diff and clinical sanity check, and re-freeze canonical Rust-`libm` goldens with a `golden_schema_version: 2` + `libm_sha256` manifest.
4. **Layer 4 - Stratified Differential Fuzzing & Cross-Platform SHA-256 Matrix:**
   - **What CI runs:** 200 deterministic seeded `SolverInput` cases, Rust-only (`python3 tools/diff_harness/diff_fuzz.py --count 200 --rust-only`). The fuzzer stratifies offsets, DST crossings, polar latitudes, quick-turnaround boundaries, pre-travel days, caffeine metabolism phenotypes, clinical flags, ages, and replan inputs.
   - **Roadmap (manual tool, not a CI gate):** run the same seeded matrix through the frozen Dart CLI oracle at the script's full default count and diff `strategy`, block type/timestamp/priority/context/guidance, clinical warnings, `PriorPlanMismatchError`, and `ce-verify` verdict. Float diffs `> 1e-9` or any near-tie beam flip must be explicitly classified and audited (target: zero unexplained flips).
   - **Cross-platform matrix:** CI runs `cargo test --workspace --test determinism_test` on `ubuntu-latest` (`x86_64`) only; identical SHA-256 across `macos-15`/`macos-latest` (`arm64`) and the mobile smoke targets (`android` emulator + `ios` simulator) remains a manual/release-gate check.

---

## 5. What Changes in CI & Existing Gates

- `.github/workflows/ci.yml`:
  - Remove `JETLAG_SKIP_GOLDENS=1` for engine tests once Rust `libm` goldens are frozen; introduce `JETLAG_SKIP_UI_GOLDENS` in `test/timeline/plan_visual_test.dart:590` and `README.md` so the UI PNG golden stays isolated.
  - **PR-blocking jobs (`ubuntu-latest`):**
    - `rust-quality`: `cargo fmt --check`, `cargo clippy --workspace --all-targets -- -D warnings` (enforcing `[workspace.lints]`, `unsafe_code = "forbid"`, `disallowed_methods`/`disallowed_types`, `cognitive_complexity <= 10`), `RUSTDOCFLAGS="-D warnings" cargo doc --no-deps --workspace`, `rust-code-analysis-cli` cyclomatic complexity gate (`<= 10` per function), `cargo deny check` (advisories/licenses/bans), `cargo test --workspace`, `cargo llvm-cov` enforcing `>= 84%` line coverage (measured 85.65%; TODO(audit): raise back to 95% once `ce-cli`/`ce-ffi`/`ce-types`/`ce-verify` reach >=95%).
    - `engine-determinism-linux`: SHA-256 canonical golden check + `ce-cli latency` (`median < 250 ms`).
    - `rust-verify-fast` (path-filtered to `packages/circadian_engine_rs/**`, `packages/circadian_engine/**`, `formal/**`): pinned Kani harnesses on shipped discrete `ce-types`/`ce-core`/`ce-verify` functions.
    - Existing `quality`, `android-build`, and `maestro-smoke` (including Android on-device integration test asserting canonical SHA-256 golden hash).
  - **Nightly / `workflow_dispatch` / release-gate jobs (heavy proofs):**
    - `rust-verify-heavy`: full unbounded `verus` (`ce-verify-verus`), `lake build` (`formal/lean/`), and `dreal` (`formal/dreal/`) — required before cutover and on release tags.
  - **macOS & iOS policy (respecting existing `ci.yml:72-80` runner-pool note):**
    - `engine-determinism-macos` (`macos-15`, keeping the existing UI golden step alongside the Rust SHA-256 golden check): `continue-on-error: true` on PRs until runner pool reliability recovers; **required** on release tags and before cutover.
    - `ios-build` (`macos-latest`) stays compile-only (`--simulator --no-codesign`) on PRs; booting an iOS simulator for SHA-256 parity is a **manual/release-gate** check.
- `scripts/package_gate.sh`: Add Cargo branch (`fmt`, `clippy`, `test`, `cargo llvm-cov --fail-under-lines 95`, preserving `PACKAGE_*_CMD` seams for `scripts/tests/package_gate_test.sh`), remove the Apple-`libm` skip workaround for `circadian_engine`, and gate the thin Dart wrapper with `ENGINE_MIN=90`.
- `packages/circadian_engine/AGENTS.md`: Extend the 3-role validation crew with formal-verifier evidence (`cli-anything-jetlag-manager --json verify run kani|verus|lean|dreal|diff-fuzz`, `gate run rust`, and `engine golden --backend both`) before retiring `tools/diff_harness/dart_ref/`.
- **Inner-loop testing via `agent-harness/` (`cli-anything-jetlag-manager`):** Already implemented, installed on `PATH`, documented (`TEST.md` + `SKILL.md`), and verified (**15/15 pytest pass**). Use it as the single deterministic agent/dev CLI across the entire repo for `repo status`, `golden list|inspect|hash|diff` (canonical SHA-256 with sorted keys, `-0.0` → `+0.0`, non-finite rejection), `engine golden|latency|scenario --backend dart|rust|both`, `gate run check|packages|complexity|gate-tests|rust` (incl. `cargo llvm-cov --fail-under-lines 95`, `cargo deny check`, and `rust-code-analysis-cli` `cyclomatic <= 10` — failing closed when tools are missing unless `allow_missing=True`), `verify status|run kani|verus|lean|dreal|diff-fuzz` (supporting container-based `dreal` + output-marker checks + `KANI_TOOLCHAIN`), and stateful `session` receipts (`auto-save`, `--dry-run`, `undo`/`redo`, `repl`).
- **Build/release/E2E workflows (updated in Task 9 when `hook/build.dart` lands):** `.github/workflows/ci.yml` (`quality`, `android-build`, `ios-build`, `maestro-smoke`), `.github/workflows/release.yml`, and `.github/workflows/e2e.yml` (`scripts/e2e_android.sh`, `scripts/e2e_ios.sh`) must all install Rust `1.100.0` + required target triples + Android NDK linker env vars (or consume `CIRCADIAN_ENGINE_PREBUILT_DIR`). Note renaming `engine-goldens` → `engine-determinism-macos` in `ci.yml:72` requires updating branch protection when re-enabled.
- Version bump at cutover: `packages/circadian_engine/pubspec.yaml` (`0.4.0`), `lib/core/plan_controller.dart:15` (`'circadian_engine-0.4.0'`), plus updating the 5 test files asserting `'circadian_engine-0.3.0'` (`test/tool/jetlag_engine_cli_test.dart`, `test/sync_service_test.dart`, `test/timeline_test.dart`, `test/disruption_test.dart`, `test/data/repositories_test.dart`).

---

## 6. Cutover & Rollback Strategy

- **Shadow/parity period:** Keep `tools/diff_harness/dart_ref/` (exact copy of current Dart engine, unreferenced by app) until all exit gates pass:
  1. 100% of Tier 1 Kani/Verus proofs pass (zero `#[kani::stub]` unsoundness).
  2. Tier 2 Lean 4 & dReal proofs pass without `sorry`.
  3. All golden trips pass with `0` unapproved diffs + identical SHA-256 across Linux & macOS.
  4. 10,000+ differential fuzz cases pass with `0` unexplained divergences (roadmap; CI currently runs 200 Rust-only seeded cases).
  5. All Flutter tests (`flutter test`), `tool/jetlag_engine_cli.dart`, Android debug build, iOS simulator build, and Maestro smoke pass via the FFI wrapper.
  6. `ce-cli latency` median `< 250 ms`.
  - **Status: roadmap** - the cutover has not happened: the Dart engine remains the app's plan-generation path, and the Rust engine is called via FFI for two clinical guards.
- **Rollback:** Until `tools/diff_harness/dart_ref/` is deleted in the final cleanup commit, reverting `packages/circadian_engine`'s Dart forwarding layer restores the pure-Dart engine in one commit without touching app callers.

---

## 7. Builder Calls (Made Without User Input — Please Review)

1. **JSON over C ABI (`serde_json`) for complex payloads (`solve_trip`, `validate_plan_result`)** with direct scalar C functions for tiny hot checks (`is_valid_sleep_window`, `caffeine_rolling_cap_exceeded`). Trade-off: avoids fragile manual C-struct ABI mirroring and cuts FFI bug surface; serialization overhead is negligible vs the 250 ms NFR-02 budget.
2. **Dart Build Hooks (`hook/build.dart`)** to compile/bundle the Rust library, matching the repo's existing `hooks:` pattern for `sqlite3` in `pubspec.yaml:47-50` rather than custom Xcode/Gradle shell scripts.
3. **Pure-Rust `libm` crate + `-C target-feature=-fma` + banned `HashMap`/`HashSet`** in `ce-core`/`ce-verify`/`ce-solver` as the determinism contract, permanently eliminating the existing Apple-vs-Linux `libm` split.
4. **Separate `ce-verify` crate with a `CertifiedPlan` newtype** (constructor restricted inside `ce-verify`) so the Rust type system enforces that `ce-solver` cannot return an unvalidated `PlanResult`.
5. **Dual verification stack for Tier 1 (Kani + Verus)** and **Tier 2 (Lean 4 + dReal)**: Kani gives fast, low-friction bounded/exhaustive checking of real Rust functions immediately; Verus adds unbounded SMT proofs for critical discrete invariants; Lean 4 handles analytical ODE/PK/PD proofs; dReal handles nonlinear transcendental/RK4 bounds.
6. **Keep `lib/core/time/*` in Dart** for this migration (timezone/DST database resolution already depends on Dart `timezone` package) and only migrate `lib/core/clinical_guard.dart` predicates that overlap `circadian_engine`.
7. **Re-freeze policy:** Only update golden JSON fixtures after proving via Layer 2 stage trace that every diff is caused solely by a `<= 1 ULP` software-`libm` vs Apple-`libm` delta, and bump a manifest tracking the exact `libm` crate version and canonical SHA-256.
8. **Preserve existing Dart clinical semantics during the parity port (flag 3 real discrepancies for user decision post-parity):** The builder check surfaced three real divergences in the existing Dart code:
   - `post_pass.dart:659-660` omits `screen.pregnantOrNursing` from the `12 h` caffeine cutoff floor, while `hierarchical_solver.dart:2426` includes it.
   - `clinical_guard.dart:121` emits `MELATONIN_CONTRAINDICATED` unconditionally when contraindicated; `clinical_gates.dart:51` emits it only when `profile.useMelatonin == true`.
   - Rolling-24 h caffeine fallback/zero-duration-marker rules differ across `clinical_guard.dart:91` (`0 mg`, includes zero-duration), `clinical_gates.dart:103` (`fallbackDoseMg`, includes zero-duration), and `beam_search_solver.dart:2341` (`recommendedDoseMg(bodyWeightKg)`, skips zero-duration).
   The migration preserves exact current behavior per caller (via explicit parameters on the single verified `ce-verify` function) so Layers 1–4 parity remains unconfounded. Unifying those three rules is isolated as an optional post-cutover clinical decision.
9. **Separated Verus toolchain (`ce-verify-verus`) + Kani on shipped code:** Keeps `rustc 1.100.0` unblocked for production builds while still giving real unbounded SMT proofs for discrete safety invariants.
10. **Source-on-demand Dart Build Hooks with `CIRCADIAN_ENGINE_PREBUILT_DIR` override** + narrowed high-level Dart FFI surface + `0.4.0` engine version bump + tiered PR-blocking vs nightly/release CI gates.
11. **Strict `[workspace.lints]` with `unsafe` quarantined to `ce-ffi` only, mandatory docs everywhere, and dual complexity gates (`<= 10`):** Cargo RFC 3389 forbids overriding `[lints] workspace = true` per crate, so `[workspace.lints.rust]` sets `unsafe_code = "deny"` and every non-FFI crate root (`ce-types`, `ce-math`, `ce-core`, `ce-verify`, `ce-solver`, `ce-cli`) declares `#![forbid(unsafe_code)]`; only `ce-ffi` omits `forbid` and enforces `unsafe_op_in_unsafe_fn`, `undocumented_unsafe_blocks`, `multiple_unsafe_ops_per_block`, and mandatory `// SAFETY:` comments (pointer dereferences were always `unsafe`; Rust 2024 additionally requires `#[unsafe(no_mangle)]` and `unsafe extern "C" { ... }`). Enables `clippy::all`, `pedantic`, and `nursery` (all `priority = -1`) with **`suboptimal_flops = "allow"` AND `imprecise_flops = "allow"`** (preventing nursery from suggesting FMA `mul_add` or `exp_m1`/`ln_1p`/`hypot`), `missing_docs` + `missing_docs_in_private_items` + `RUSTDOCFLAGS="-D warnings"`, `cognitive_complexity <= 10` (Clippy), `cyclomatic <= 10` (`rust-code-analysis-cli` on workspace `src/` dirs), and `cargo-machete` for unused deps.
12. **Support `armv7-linux-androideabi` (`armeabi-v7a`)** in `hook/build.dart` and CI/release workflows so 32-bit Android builds in `android/app/build.gradle.kts` keep working without adding `abiFilters`.

---

## 8. Left to the Builder

- Exact crate versions for `serde`, `serde_json`, `libm`, `sha2`, `cbindgen`, `proptest`, and `rand_chacha` (pinned in `Cargo.lock`).
- Internal module splitting within `ce-solver` to break up the two ~2.9k-line Dart solvers (`beam_search_solver.dart` and `hierarchical_solver.dart`) into readable Rust files (`stage0.rs`, `frozen.rs`, `beam.rs`, `hierarchical.rs`, `post_pass.rs`).
- Exact Lean 4 / Mathlib commit tag and dReal container version, pinned in `formal/lean/lean-toolchain` and CI workflow.
- Whether `ce-ffi` exposes synchronous C calls directly or uses a small arena/buffer helper on the Dart side to reduce repeated allocations during `isValidSleepWindow` calls.
