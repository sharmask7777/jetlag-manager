# Rust Circadian Engine Migration, Determinism & Formal Verification Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Migrate `packages/circadian_engine` (~9.5k LOC pure Dart) and the overlapping clinical predicates in `lib/core/clinical_guard.dart` to a cross-platform deterministic Rust Cargo workspace (`packages/circadian_engine_rs/`), formally verify discrete rules, ODE/PK/PD bounds, and the plan validator (`Kani`, `Verus`, `Lean 4`, `dReal`), prove parity against the frozen Dart oracle across 4 verification layers, and cut over via `dart:ffi` + Dart Build Hooks at engine version `0.4.0`.

**Architecture:** The workspace splits pure data + canonical JSON hashing (`ce-types`), pure software-`libm` math (`ce-math`), deterministic kernels (`ce-core`), the formally verified validator with a private-constructor `CertifiedPlan` newtype (`ce-verify`), a standalone unbounded `Verus` proof crate (`ce-verify-verus`), heuristic solvers (`ce-solver`), a panic-safe C ABI (`ce-ffi`), and a CLI/trace/fuzz binary (`ce-cli`). The frozen Dart reference oracle lives outside `packages/` at `tools/diff_harness/dart_ref/` so existing repo scripts never scan it. Analytical continuous proofs live in `formal/lean/` and `formal/dreal/`. `packages/circadian_engine` becomes a thin Dart FFI wrapper exposing only the high-level G1 API using Dart Build Hooks (`hook/build.dart`).

**Tech Stack:** Rust `1.100.0` (`libm`, `serde`, `serde_json`, `sha2`, `cbindgen`, `proptest`, `rand_chacha`, `cargo-llvm-cov`, `cargo-deny`, `rust-code-analysis-cli`), Kani (pinned nightly override), Verus (pinned fork in `ce-verify-verus`), Lean 4 / Lake, dReal, Dart `^3.14.3` / Flutter `>=3.50.0` (`3.50.3` in CI), `dart:ffi`, `hooks`, `code_assets`, `ffi`, `cli-anything-jetlag-manager` (`agent-harness/`, Python 3.12 + Click), GitHub Actions.

**Spec:** [2026-12-19-rust-circadian-engine-verification-design.md](file:///Users/shaleensharma/.gemini/antigravity/worktrees/jetlag-manager/formal_verification_algorithm/docs/superpowers/specs/2026-12-19-rust-circadian-engine-verification-design.md)

---

## Global Constraints

- **Host toolchains:** Dart `^3.14.3`, Flutter `>=3.50.0` (CI `3.50.3`), Rust `1.100.0` (pinned in `rust-toolchain.toml`).
- **Inner-loop harness (pre-built & live):** Use the durable `cli-anything-jetlag-manager` CLI (`agent-harness/`, editable install on `PATH`, `TEST.md` + `SKILL.md` included, **13/13 tests passing**) with `--json` and a stateful `--session` file to record every migration, golden-diff, gate (`gate run rust` incl. `cargo deny check` + `cyclomatic <= 10`), and verification receipt cleanly. Baseline Apple-`libm` canonical SHA-256 digests are recorded in `agent-harness/cli_anything/jetlag_manager/TEST.md`.
- **Determinism:** All transcendentals go through `ce_math::*` (pinned exact `libm` version). Workspace-root `clippy.toml` `disallowed-methods` forbids raw `f64::{exp, exp_m1, exp2, ln, ln_1p, log2, log10, powf, powi, sin, cos, sin_cos, tan, asin, acos, atan, atan2, sinh, cosh, tanh, asinh, acosh, atanh, sqrt, cbrt, hypot, mul_add}` (plus `f32::*`), and `disallowed-types` forbids `std::collections::HashMap` / `HashSet`. **Scope `-C target-feature=-fma,-fma4,+sse2` strictly to `cfg(any(target_arch = "x86", target_arch = "x86_64"))` in `.cargo/config.toml`** (never globally — `rustc 1.100.0` rejects `-fma` on `aarch64`!). Use `f64::rem_euclid` / `i64::rem_euclid` at all 6 Dart `%` sites (`phase_estimator.dart:46`, `melatonin_pk.dart:90-91`, `sleep_policy.dart:117`, `solar_ephemeris.dart:25,88-89`, `beam_search_solver.dart:2325`, `quick_turnaround.dart:383`), normalizing `-0.0` → `+0.0` and clamping `r == period => 0.0`.
- **Rust lints (`edition = "2024"`), `unsafe` quarantine, docs & complexity:** Cargo RFC 3389 forbids overriding `[lints] workspace = true` per crate, so `[workspace.lints.rust]` sets **`unsafe_code = "deny"`** while every non-FFI crate root (`ce-types`, `ce-math`, `ce-core`, `ce-verify`, `ce-solver`, `ce-cli`) declares **`#![forbid(unsafe_code)]`** — only `ce-ffi` omits `forbid` and enforces `unsafe_op_in_unsafe_fn = "deny"`, `clippy::undocumented_unsafe_blocks = "deny"`, `clippy::multiple_unsafe_ops_per_block = "deny"`, and mandatory `// SAFETY:` comments. Lint groups (`clippy::all`, `pedantic`, `nursery`, `rust_2018_idioms`, `rustdoc::all`) all use **`priority = -1`**, with **`suboptimal_flops = "allow"` AND `imprecise_flops = "allow"`**. Explicitly scope `float_cmp` / `cast_precision_loss` and `clippy.toml` test allowances. Audit unused deps via **`cargo-machete`** (not `unused_crate_dependencies`). `missing_docs`, `missing_docs_in_private_items`, `missing_errors_doc`, `missing_panics_doc`, `missing_safety_doc`, `RUSTDOCFLAGS="-D warnings"`; `print_stdout`/`print_stderr` denied in workspace (`#![allow(...)]` only in `ce-cli/src/main.rs`). Complexity caps: `cognitive-complexity-threshold = 10` (Clippy), **`cyclomatic <= 10`** (`rust-code-analysis-cli` writing JSON via `-o` on workspace `src/` dirs only, excluding `ce-verify-verus`), `too-many-lines-threshold = 60`, `too-many-arguments-threshold = 6`, `type-complexity-threshold = 150`. Supply chain checked via `cargo deny check` (`deny.toml` **`version = 2`**, banning `serde_json/preserve_order`).
- **Runtime certification:** Every `Ok(PlanResult)` emitted by `ce-solver` must pass `ce_verify::validate_plan_result` returning a `CertifiedPlan` (`SegmentedPlanResult.stitched_plan: CertifiedPlan`; `SegmentPlan` slices constructed strictly from `&CertifiedPlan`; `quick_turnaround` relabels via `CertifiedPlan::relabel_strategy`). All `ce-verify` safety bounds fail closed on `NaN`, `±Infinity`, and overflow (`!sq.is_finite()`, `!total.is_finite()`, `!cap_mg.is_finite()`).
- **Parity clinical semantics (verbatim during port):** `CYP1A2_INHIBITED` has `halfLifeH = 8.0`; `12 h` is the pre-sleep caffeine *cutoff* floor (in `post_pass`/`hierarchical_solver`, not `SleepCaffeine`). `PREGNANCY` / `pregnantOrNursing` triggers the `200 mg` caffeine cap + `!effectiveUseMelatonin`; `caffeineSensitive` triggers the `200 mg` cap. The 4 existing Dart discrepancies (`post_pass.dart:659-660` omitting `pregnantOrNursing`, `clinical_guard.dart:121` unconditional `MELATONIN_CONTRAINDICATED`, the 3 rolling-caffeine fallback/zero-duration rules, and `beam_search_solver.dart:2295` omitting the `priority == 2` filter) are preserved verbatim per caller via explicit parameters and flagged for post-cutover decision.
- **Native targets:** `x86_64-unknown-linux-gnu`, `aarch64-apple-darwin`, `aarch64-apple-ios`, `aarch64-apple-ios-sim`, `aarch64-linux-android`, **`armv7-linux-androideabi`**, `x86_64-linux-android`.
- **FFI safety:** Pin `panic = "unwind"` in `[profile.release]`; `std::panic::catch_unwind(AssertUnwindSafe(...))` on every `extern "C"` fn (pointer writes outside); reject `len > MAX_FFI_PAYLOAD_BYTES` (16 MB); handle `len == 0` without calling `slice::from_raw_parts` on null; return `null_mut()`/`0` for empty buffers; guard `if ptr.is_null() || len == 0 { return; }` in `ce_free_buffer`; zero-init all `out_*` pointers on entry; `cbindgen >= 0.28.0` with `usize_is_size_t = true`.
- **Engine deps:** Zero app-logic third-party runtime deps in `packages/circadian_engine/pubspec.yaml`; only `hooks`, `code_assets`, and `ffi` (all already in root `pubspec.lock`) are added for Dart Build Hooks and `dart:ffi` allocation.
- **Coverage:** `>= 95%` line coverage enforced on `packages/circadian_engine_rs/` via `cargo llvm-cov` (`scripts/package_gate.sh`); thin Dart FFI wrapper gated separately with `ENGINE_MIN=90`.
- **Latency (NFR-02):** `ce-cli latency` (`latency_14d_4leg`) median `< 250 ms` on Ubuntu host.
- **Golden tolerance:** `<= 1e-9` float parity vs. frozen Apple-`libm` Dart goldens during migration; `0`-ULP exact SHA-256 identity across Linux/macOS/mobile under pinned Rust `libm`.
- **Version stamp:** Bump `packages/circadian_engine/pubspec.yaml` and `lib/core/plan_controller.dart:15` from `0.3.0` → `0.4.0` (`'circadian_engine-0.4.0'`) at cutover.
- **FFI safety:** Zero unwinding panics across `extern "C"` (`std::panic::catch_unwind` at every boundary); null-pointer checks before every `slice::from_raw_parts`; every Rust-allocated buffer (`Box::into_raw(vec.into_boxed_slice())`) freed exclusively by `ce_free_buffer(ptr, len)`.
- **CI tiers:** `rust-quality`, `engine-determinism-linux`, `rust-verify-fast` (Kani, path-filtered) PR-blocking on `ubuntu-latest`; `rust-verify-heavy` (Verus, Lean 4, dReal) nightly/`workflow_dispatch`/release-gate; `engine-determinism-macos` (`macos-15`, keeping UI PNG golden) `continue-on-error: true` on PRs (required on release tags/cutover); `ios-build` (`macos-latest`) stays compile-only on PRs.

## Review Focus

1. **Non-finite / degenerate FFI JSON inputs (`NaN`, `Infinity`, oversized payload, malformed UTF-8, negative `utcMs`):** must return typed `FfiStatus::InvalidArgument`, never panic or crash the Dart VM (pinned in **Task 9**).
2. **Rolling 24 h caffeine cap across exact `24 h` boundary (`t2 - t1 == 86_400_000 ms`) and zero-duration legacy markers:** dose at `t1` must *expire* at `t2`, and `count_zero_duration_markers` must distinguish `clinical_guard` / `clinical_gates` from `beam_search_solver` (pinned in **Task 4** & **Task 5**).
3. **Near-tie beam-branch flip under `libm` (`<= 1 ULP` delta between Apple `libm` and software `libm`):** Layer 2 trace must pinpoint the exact slot and verify delta `<= 1 ULP` before any golden re-freeze is approved (pinned in **Task 8**).
4. **Replan with persisted `0.3.0` Apple-`libm` plan after `0.4.0` cutover:** `PlanController` must trigger legacy fresh-regeneration cleanly instead of passing a mismatched prefix to Rust (pinned in **Task 10**).
5. **Quick-turnaround `mAnchor / mShift` right at `0.85` and `CYP1A2_INHIBITED` + `pregnantOrNursing` combination:** decision must match exact `< 0.85` strict inequality and preserve `halfLifeH = 8.0` vs. `12 h` cutoff floor behavior verbatim (pinned in **Task 7** & **Task 8**).

---

## File Map

```text
tools/diff_harness/dart_ref/          # Frozen copy of current Dart engine (outside packages/ so
                                        #   check.sh / package_gate.sh / complexity.sh skip it; deleted in Task 11)
agent-harness/                          # Durable CLI-Anything harness (already built & installed: cli-anything-jetlag-manager)
  pyproject.toml
  cli_anything/jetlag_manager/{jetlag_manager_cli.py,TEST.md,SKILL.md}
  cli_anything/jetlag_manager/core/{repo,session,golden,engine,gates,verify}.py
  cli_anything/jetlag_manager/utils/{locking,output}.py
  cli_anything/jetlag_manager/tests/{test_core,test_full_e2e}.py
packages/circadian_engine_rs/
  Cargo.toml                            # [workspace.lints] (forbid unsafe, pedantic+nursery, docs, restriction lints)
  deny.toml                             # cargo-deny advisories, licenses, duplicate-crate bans
  rust-toolchain.toml                   # 1.100.0 + rustfmt, clippy, llvm-tools-preview
  clippy.toml                           # complexity thresholds (10 / 60 lines / 6 args) + disallowed methods/types
  .cargo/config.toml
  crates/
    ce-types/src/lib.rs                 # All models, enums, runtime precondition checks, canonical JSON SHA-256
    ce-math/src/lib.rs                  # Pinned pure software libm wrappers (zero serde/sha2 deps)
    ce-core/src/
      lib.rs
      clinical_gates.rs
      sleep_policy.rs
      trip_segments.rs
      solar_ephemeris.rs
      context_mask.rs
      phase_estimator.rs
      jfk_oscillator.rs
      melatonin_pk.rs
      sleep_caffeine.rs
    ce-verify/src/
      lib.rs                            # CertifiedPlan, validate_plan_result, caffeine_rolling_cap_exceeded
      kani_proofs.rs                    # #[cfg(kani)] harnesses on shipped code
    ce-verify-verus/
      Cargo.toml
      rust-toolchain.toml               # Pinned Verus toolchain (isolated from workspace rustc)
      src/lib.rs                        # Unbounded Verus vstd proofs for discrete safety invariants
    ce-solver/src/
      lib.rs
      post_pass.rs
      stage0.rs
      frozen.rs
      beam.rs
      hierarchical.rs
      quick_turnaround.rs
      facade.rs                         # solve_trip, trace emitter
    ce-ffi/
      Cargo.toml
      build.rs                          # cbindgen -> include/circadian_engine.h
      include/circadian_engine.h
      src/lib.rs                        # extern "C" panic-safe ABI
    ce-cli/src/main.rs                  # golden, latency, scenario, trace, fuzz-eval commands
formal/
  lean/
    lean-toolchain
    lakefile.lean
    CircadianProofs/
      Photoreceptor.lean
      MelatoninPk.lean
      SleepCaffeine.lean
      PhaseEstimator.lean
      SolarEphemeris.lean
  dreal/
    rk4_error_bound.smt2
    amplitude_floor_check.smt2
    run_dreal.sh
tools/diff_harness/
  export_vectors.dart                   # Leaf kernel + stage trace exporter from Dart ref
  diff_fuzz.py                          # 10,000-case stratified fuzzer (Dart CLI vs ce-cli)
packages/circadian_engine/
  hook/build.dart                       # Dart Build Hooks (source Cargo + CIRCADIAN_ENGINE_PREBUILT_DIR)
  lib/circadian_engine.dart             # Narrowed G1 public API
  lib/src/ffi_bridge.dart               # dart:ffi bindings + error decoding
  lib/src/models.dart                   # Immutable Dart mirror models + JSON codecs
  test/ffi_bridge_test.dart             # Marshaling, error, isolate, malformed-input tests
  test/golden_manifest.json             # libm version + canonical SHA-256 digests
```

---

### Task 1: Freeze Dart Reference Oracle & Scaffold Deterministic Rust Workspace

**Files:**
- Create: `tools/diff_harness/dart_ref/` (exact copy of `packages/circadian_engine/` with renamed `pubspec.yaml` package name `circadian_engine_dart_ref` — lives **outside `packages/`** so `scripts/package_gate.sh`, `scripts/check.sh`, and `scripts/complexity.sh` never scan it)
- Create: `packages/circadian_engine_rs/Cargo.toml`
- Create: `packages/circadian_engine_rs/deny.toml`
- Create: `packages/circadian_engine_rs/rust-toolchain.toml`
- Create: `packages/circadian_engine_rs/.cargo/config.toml`
- Create: `packages/circadian_engine_rs/clippy.toml`
- Create: `packages/circadian_engine_rs/crates/ce-math/src/lib.rs`
- Create: `packages/circadian_engine_rs/crates/ce-types/src/lib.rs`
- Test: `packages/circadian_engine_rs/crates/ce-math/tests/determinism_test.rs`

**Interfaces:**
- Consumes (`ce-types` → `ce-math` for `EngineState::r` and `EngineState::phase_rad`).
- Produces (`ce-math`, zero `serde`/`sha2` deps): `pub fn exp(x: f64) -> f64`, `ln(x: f64) -> f64`, `pow(x: f64, y: f64) -> f64`, `sin(x: f64) -> f64`, `cos(x: f64) -> f64`, `tan(x: f64) -> f64`, `asin(x: f64) -> f64`, `atan2(y: f64, x: f64) -> f64`, `sqrt(x: f64) -> f64`.
- Produces (`ce-types`): Rust structs/enums matching every field & `dbValue` string in `packages/circadian_engine/lib/src/models.dart` and `beam_search_solver.dart`, **all `models.dart` `assert(...)` and `_validateSolverInput` checks ported as runtime constructors returning `Result<T, EngineError>`** (never `debug_assert!`), plus `pub fn canonical_json_sha256<T: serde::Serialize>(value: &T) -> Result<String, EngineError>` (custom `serde::Serializer` building `BTreeMap<String, CanonicalValue>` directly — **immune to `serde_json/preserve_order` feature unification** — handling both `serialize_f32` and `serialize_f64`, rejecting `NaN`/`±Infinity` before emission, normalizing `-0.0` → `+0.0`, pinning exact int-vs-float JSON types for `targetLux*`/timestamps/`priority` vs `doseMg*`/checkpoint floats, and returning lowercase hex SHA-256).

- [ ] **Step 1: Freeze `tools/diff_harness/dart_ref/`**
  Copy `packages/circadian_engine/` to `tools/diff_harness/dart_ref/`, rename `name: circadian_engine_dart_ref` in its `pubspec.yaml`, update internal imports inside the copy, and add a `FROZEN.md` banner forbidding edits. Verify `scripts/package_gate.sh` and root `pubspec.yaml` do not reference it.
- [ ] **Step 2: Write failing workspace tests for `ce-math` and `ce-types`**
  In `crates/ce-math/tests/determinism_test.rs`, assert:
  - `ce_math::exp(0.0) == 1.0`, `ce_math::ln(ce_math::exp(1.0))` within `1e-15` of `1.0`
  - `ce_types::canonical_json_sha256` sorts object keys regardless of struct field order, normalizes `-0.0` to `+0.0`, rejects `NaN`/`Infinity` with `EngineError::InvalidArgument`, and matches a pinned hex SHA-256 vector
  - `ce_types::ProfileSnapshot::new(...)` / `FlightLegUtc::new(...)` / `SolverInput::new(...)` return `Err(EngineError::InvalidArgument)` on out-of-range sleep mins, MEQ, age, non-positive weight, `arrUtcMs <= depUtcMs`, overlapping legs, missing airport elevations, or non-finite weights (even in `--release` builds)
  - `ce_types::CaffeineMetabolism::Cyp1a2Inhibited.half_life_h() == 8.0` and `Pregnancy.half_life_h() == 12.0`
  - `ce_types::ActionType::Melatonin.is_point_in_time() == true` and `Sleep.is_point_in_time() == false`
- [ ] **Step 3: Run `cargo test --workspace` to verify failure**
  Run: `cd packages/circadian_engine_rs && cargo test --workspace`
  Expected: FAIL (crates/functions not yet implemented).
- [ ] **Step 4: Create Cargo workspace (`edition = "2024"`, `[workspace.lints]`, `[profile.release] panic = "unwind"`), `deny.toml` (`version = 2`, banning `serde_json/preserve_order`), pin `rust-toolchain.toml` (`channel = "1.100.0"`, `components = ["rustfmt", "clippy", "llvm-tools-preview"]`), `.cargo/config.toml` (x86/x86_64-only: `[target.'cfg(any(target_arch = "x86", target_arch = "x86_64"))'] rustflags = ["-C", "target-feature=-fma,-fma4,+sse2"]`), `clippy.toml` (`cognitive-complexity-threshold = 10`, `too-many-lines-threshold = 60`, `too-many-arguments-threshold = 6`, `type-complexity-threshold = 150`, test allowances, `disallowed-methods` covering all 26 raw `f64`/`f32` transcendentals + `mul_add`, `disallowed-types` banning `HashMap`/`HashSet`), and implement `ce-math` + `ce-types`**
  Configure `[workspace.lints.rust]`: `unsafe_code = "deny"`, `missing_docs = "deny"`, `unreachable_pub = "deny"`, `rust_2018_idioms = { level = "deny", priority = -1 }` — and add `#![forbid(unsafe_code)]` at the crate root of every crate except `ce-ffi`. Configure `[workspace.lints.rustdoc]`: `all = { level = "deny", priority = -1 }`. Configure `[workspace.lints.clippy]`: `all = { level = "deny", priority = -1 }`, `pedantic = { level = "deny", priority = -1 }`, `nursery = { level = "deny", priority = -1 }`, `suboptimal_flops = "allow"`, `imprecise_flops = "allow"`, `cognitive_complexity = "deny"`, `too_many_lines = "deny"`, `too_many_arguments = "deny"`, `type_complexity = "deny"`, `unwrap_used = "deny"`, `expect_used = "deny"`, `panic = "deny"`, `indexing_slicing = "deny"`, `as_conversions = "deny"`, `cast_possible_truncation = "deny"`, `cast_sign_loss = "deny"`, `cast_possible_wrap = "deny"`, `shadow_unrelated = "deny"`, `string_slice = "deny"`, `let_underscore_must_use = "deny"`, `dbg_macro = "deny"`, `todo = "deny"`, `unimplemented = "deny"`, `unreachable = "deny"`, `print_stdout = "deny"`, `print_stderr = "deny"`, `missing_docs_in_private_items = "deny"`, `missing_errors_doc = "deny"`, `missing_panics_doc = "deny"`, `missing_safety_doc = "deny"`, `undocumented_unsafe_blocks = "deny"`, `multiple_unsafe_ops_per_block = "deny"`, `disallowed_methods = "deny"`, `disallowed_types = "deny"`, `arithmetic_side_effects = "deny"`. Audit unused deps via `cargo-machete` (not `unused_crate_dependencies`). Pin `libm` to an exact version (`"=0.2.x"` recorded in `Cargo.lock`). Use `BTreeMap` in `SolverInput::airport_locations`. Add `serde` rename attributes matching existing JSON keys (`startUtcMs`, `endUtcMs`, `dbValue` SCREAMING_SNAKE_CASE).
- [ ] **Step 5: Verify build, clippy, rustdoc, complexity, deny, and tests pass**
  Run: `cd packages/circadian_engine_rs && cargo fmt --check && cargo clippy --workspace --all-targets -- -D warnings && RUSTDOCFLAGS="-D warnings" cargo doc --no-deps --workspace && cargo test --workspace`
  Expected: PASS (0 warnings, all docs clean, all tests pass).
- [ ] **Step 6: Commit**
  ```bash
  git add tools/diff_harness/dart_ref packages/circadian_engine_rs
  git commit -m "chore: freeze dart oracle and scaffold deterministic rust workspace"
  ```

---

### Task 2: Port `ce-core` Discrete Modules + Layer 1 Vector Parity

**Files:**
- Create: `packages/circadian_engine_rs/crates/ce-core/Cargo.toml`
- Create: `packages/circadian_engine_rs/crates/ce-core/src/{lib,clinical_gates,sleep_policy,trip_segments,solar_ephemeris,context_mask,phase_estimator}.rs`
- Create: `tools/diff_harness/pubspec.yaml` (minimal standalone pubspec path-depending on `./dart_ref`)
- Create: `tools/diff_harness/export_vectors.dart` (discrete section)
- Test: `packages/circadian_engine_rs/crates/ce-core/tests/discrete_parity_test.rs`

**Interfaces:**
- Consumes: `ce-types`, `ce-math`.
- Produces (`ce-core`):
  - `evaluate_clinical_gates(&ProfileSnapshot) -> ClinicalGateResult`
  - `is_valid_sleep_window(sleep_start_min: i32, sleep_end_min: i32) -> bool`
  - `habitual_sleep_duration_min(sleep_start_min: i32, sleep_end_min: i32) -> i32`
  - `sleep_budget_for_window(sleep_start_min: i32, sleep_end_min: i32) -> Result<SleepBudget, EngineError>`
  - `is_in_sleep_opportunity(slot_mid_ms: i64, home_offset_min: i32, sleep_start_min: i32, target_sleep_min: i32, target_delta_h: f64) -> bool`
  - `split_trip_segments(&[FlightLegUtc]) -> Result<Vec<TripSegment>, EngineError>`
  - `shortest_shift_delta_phi(home_offset_min: i32, dest_offset_min: i32) -> f64`
  - `shift_strategy_for_delta_phi(delta_phi: f64) -> Strategy`
  - `cumulative_allowed_shift_h(t_ms: i64, start_ms: i64, departure_ms: i64) -> f64`
  - `describe_turnaround(&[FlightLegUtc]) -> Option<TurnaroundShape>`
  - `is_quick_turnaround_candidate(&[FlightLegUtc]) -> bool`
  - `solar_elevation_deg(lat_deg: f64, lon_deg: f64, utc_ms: i64) -> Result<f64, EngineError>`
  - `ContextMask::{for_slot, lux_bounds, sleep_forbidden, melatonin_forbidden, compile_slot}`
  - `compute_mctq(&ProfileSnapshot) -> MctqMetrics`
  - `estimate_tau_c(&ProfileSnapshot) -> f64`
  - `estimate_eta_age(age_years: i32) -> f64`
  - `estimate_baseline_phase(&ProfileSnapshot) -> BaselinePhaseEstimate`

- [ ] **Step 1: Generate Dart Layer 1 discrete parity vectors**
  Write `tools/diff_harness/export_vectors.dart` importing `circadian_engine_dart_ref` to emit `tools/diff_harness/vectors/discrete.json` covering all 128 `ClinicalScreen` combos, `ageYears ∈ {18, 35, 59, 60, 100}`, midnight-wrapping sleep windows (`23:00–07:00`, `02:00–02:00`, `00:00–04:00`, `00:00–12:00`), polar latitudes (`±70°`, `±89.5°`, `±90°`), overlapping/transit/in-flight/takeoff-landing slots, multi-stop round trips, and `phase_estimator` around the `15:00` branch cut.
- [ ] **Step 2: Write failing parity test `crates/ce-core/tests/discrete_parity_test.rs`**
  Load `discrete.json` and assert exact equality on booleans/ints/enums and `|rust - dart| <= 1e-12` on floats.
- [ ] **Step 3: Run `cargo test -p ce-core --test discrete_parity_test` (verify FAIL)**
- [ ] **Step 4: Implement all 6 discrete modules in `ce-core` matching Dart formulas and constants verbatim**
  Note: preserve exact `clinical_gates.dart:51` condition (`if profile.use_melatonin`) and `phase_estimator.dart:126` `15:00` branch cut. Use Euclidean modulo (`i64::rem_euclid` **and** `f64::rem_euclid`) matching Dart's `%` on negative integers and floats (`sleep_policy.dart:117`, `phase_estimator.dart:46`, `solar_ephemeris.dart:25,89`).
- [ ] **Step 5: Run parity tests + clippy**
  Run: `cd packages/circadian_engine_rs && cargo clippy -p ce-core -- -D warnings && cargo test -p ce-core --test discrete_parity_test`
  Expected: PASS (0 diffs beyond `1e-12`).
- [ ] **Step 6: Commit**
  ```bash
  git add packages/circadian_engine_rs/crates/ce-core tools/diff_harness
  git commit -m "feat(ce-core): port discrete modules with dart vector parity"
  ```

---

### Task 3: Port `ce-core` Continuous ODE & PK/PD Kernels + Layer 1 Vector Parity

**Files:**
- Create: `packages/circadian_engine_rs/crates/ce-core/src/{jfk_oscillator,melatonin_pk,sleep_caffeine}.rs`
- Modify: `tools/diff_harness/export_vectors.dart` (add continuous kernel vectors)
- Test: `packages/circadian_engine_rs/crates/ce-core/tests/continuous_parity_test.rs`

**Interfaces:**
- Consumes: `ce-types`, `ce-math`.
- Produces (`ce-core`):
  - `CircadianOscillator::{new(tau_xh: f64), effective_melanopic_lux, activation_rate, light_drive, advance_photoreceptor_exact, non_photic_drive, step}`
  - `MelatoninPk::{bolus_h3_pmol_per_l, endogenous_synthesis_pmol_per_l_per_h, effect, step}`
  - `SleepCaffeine::{advance_s, volume_of_distribution_l, elimination_rate_per_h, concentration_at, single_dose_peak_time_h, single_dose_peak_mg_l, hours_to_residual_fraction, fr13_cutoff_h, effective_sleep_pressure, recommended_dose_mg, recommended_min_dose_mg, advance_s_modulated, advance_sleep_inertia, circadian_alertness, base_alertness, effective_alertness}`

- [ ] **Step 1: Extend `export_vectors.dart` to emit `tools/diff_harness/vectors/continuous.json`**
  Include vectors for all 5 `CaffeineMetabolism` phenotypes, `dtH ∈ {0.0, 0.05, 0.15, 0.25}` plus invalid `dtH = 0.26` error check, `asleep ∈ {Some(true), Some(false), None}`, high-lux (`100000.0`) stiffness check, `_tanh` clamp extremes (`±50.0`), multi-dose caffeine superposition, and `fr13CutoffH` floor enforcement.
- [ ] **Step 2: Write failing `crates/ce-core/tests/continuous_parity_test.rs`**
  Assert `|rust - dart| <= 1e-12` on every scalar output, exact error rejection on invalid `dtH`/`oralDoseMg`/`doseMg`/`fraction`, and exact `>= 6.0` floor on `fr13_cutoff_h`.
- [ ] **Step 3: Run test to verify FAIL**
- [ ] **Step 4: Implement `jfk_oscillator.rs`, `melatonin_pk.rs`, `sleep_caffeine.rs`**
  Preserve exact evaluation order and parenthesization of RK4 stages `k1..k4`, St. Hilaire (2007b) / Breslow (2013) constants, and `1e-12` sub-step loop guards using only `ce_math::*`.
- [ ] **Step 5: Run parity tests + clippy**
  Run: `cd packages/circadian_engine_rs && cargo clippy -p ce-core -- -D warnings && cargo test -p ce-core`
  Expected: PASS.
- [ ] **Step 6: Commit**
  ```bash
  git add packages/circadian_engine_rs/crates/ce-core tools/diff_harness
  git commit -m "feat(ce-core): port oscillator and PK/PD kernels with parity vectors"
  ```

---

### Task 4: Implement `ce-verify` + `CertifiedPlan` + Shipped-Code Kani Proofs

**Files:**
- Create: `packages/circadian_engine_rs/crates/ce-verify/Cargo.toml`
- Create: `packages/circadian_engine_rs/crates/ce-verify/src/lib.rs`
- Create: `packages/circadian_engine_rs/crates/ce-verify/src/kani_proofs.rs`
- Test: `packages/circadian_engine_rs/crates/ce-verify/tests/validator_test.rs`

**Interfaces:**
- Consumes: `ce-types`, `ce-core`.
- Produces (`ce-verify`):
  - `pub struct CertifiedPlan(PlanResult)` (private inner field; `pub fn as_plan(&self) -> &PlanResult`, `pub fn relabel_strategy(self, strategy: Strategy) -> CertifiedPlan`, **no public `into_inner` escape** so `SegmentPlan` slices are built strictly from `&CertifiedPlan` inside `ce-verify`/`ce-solver`, constructed **only** via `validate_plan_result`)
  - `pub fn validate_amplitude_floor(x: f64, xc: f64) -> Result<(), EngineError>` (pure transcendental-free check: fails closed if `!x.is_finite() || !xc.is_finite() || { let sq = x * x + xc * xc; !sq.is_finite() || sq < 0.45 * 0.45 }`)
  - `pub fn classify_flight_context(slot_ms: i64, legs: &[FlightLegUtc]) -> Option<ContextEnv>` (pure integer precedence check, zero `libm` calls — used by both `ContextMask::for_slot` and Kani)
  - `pub fn validate_melatonin_gate(block: &ActionBlock, gates: &ClinicalGateResult) -> Result<(), EngineError>` (pure boolean predicate, zero `libm` calls — used by both `validate_plan_result` and Kani)
  - `pub fn validate_plan_result(plan: PlanResult, input: &SolverInput, override_mode: Option<SolverTargetMode>) -> Result<CertifiedPlan, EngineError>` (checks hourly checkpoints via `validate_amplitude_floor`, runs primary tiling before rolling caffeine cap)
  - `pub struct CaffeineCapPolicy { pub fallback_dose_mg: f64, pub count_zero_duration_markers: bool }`
  - `pub fn caffeine_rolling_cap_exceeded(blocks: &[ActionBlock], boundary_ms: i64, cap_mg: f64, policy: CaffeineCapPolicy) -> bool` (uses `checked_add`/`checked_sub`/`i128`; fails closed returning `true` on `!mg.is_finite() || mg < 0.0 || !cap_mg.is_finite() || cap_mg < 0.0 || !total.is_finite()`)
  - `pub fn current_profile_clinical_warning_codes(profile: &ProfileSnapshot, include_unconditional_melatonin: bool) -> Vec<&'static str>`

- [ ] **Step 1: Write failing unit tests in `crates/ce-verify/tests/validator_test.rs`**
  Cover:
  - **Review Focus #2:** Exact `24 h` rolling window expiration (`t2 - t1 == 86_400_000` must expire `t1`), `t2 - t1 == 86_399_999` must retain `t1`; zero-duration marker counted when `count_zero_duration_markers = true` (`clinical_gates`/`clinical_guard`) and ignored when `false` (`beam_search_solver`).
  - **Fail-closed `NaN` guards:** `r = NaN` (or `x = NaN`), `doseMg = NaN`, `capMg = NaN`, `fallbackDoseMg = NaN` must all **reject** (never silently pass `<` / `>` checks).
  - Validator rejection of: tiling gap/overlap, non-15-min duration, multi-context primary block, `SLEEP` outside opportunity (non-flight), `SLEEP`/`NAP` in forbidden context or Home-Anchor business hours, continuous/rolling sleep cap breach, `r < 0.45`, contraindicated `MELATONIN`, `SEEK_LIGHT > 500 lux` for ocular cap, bipolar advance-zone `SEEK_LIGHT`, over-cap rolling caffeine.
  - Exact parity of `current_profile_clinical_warning_codes` with both `clinical_gates.dart` (`include_unconditional_melatonin = false`) and `clinical_guard.dart` (`true`).
- [ ] **Step 2: Run `cargo test -p ce-verify` (verify FAIL)**
- [ ] **Step 3: Implement `ce-verify/src/lib.rs` (zero dependency on `ce-solver`)**
  Mirror `_validatePlanResultForMode` (`beam_search_solver.dart:2242-2500+`) and `clinical_gates.dart:80-124`. Keep `CertifiedPlan` constructor private to this module and expose `CertifiedPlan::relabel_strategy` so `quick_turnaround` never bypasses certification. Guard every float threshold fail-closed against `NaN`/`Infinity`.
- [ ] **Step 4: Write `ce-verify/src/kani_proofs.rs` (`#[cfg(kani)]`)**
  Target **only pure integer/boolean/transcendental-free factored functions** using **symbolic `kani::any()` + `kani::assume(...)`** (zero enumeration loops, zero `libm` calls, zero unsound stubs):
  - `proof_sleep_budget_bounds` (symbolic `sleep_start_min, sleep_end_min ∈ 0..=1439`)
  - `proof_clinical_gates_completeness` (symbolic flags + `CaffeineMetabolism` + `ageYears ∈ 18..=100`, `#[kani::unwind(8)]`)
  - `proof_caffeine_rolling_cap_exact_24h_boundary_and_nan` (bounded `end_ms - start_ms <= 24 * 3_600_000`, `<= 8` doses, symbolic finite/`NaN`/`+Inf` doses + `cap_mg` + `total` overflow check)
  - `proof_context_mask_precedence_order_independent` (calls factored `classify_flight_context`, NOT `ContextMask::for_slot`)
  - `proof_split_trip_segments_partition` (`<= 4` sorted non-overlapping legs with `dep_utc_ms >= 0`, `i128` layover subtraction)
  - `proof_validator_rejects_amplitude_below_floor_and_nan` (calls `validate_amplitude_floor(x, xc)` covering `NaN`, `1e200` overflow, and `< 0.45`)
  - `proof_validator_rejects_contraindicated_melatonin` (calls factored `validate_melatonin_gate`)
- [ ] **Step 5: Run unit tests + Kani harnesses using Kani's pinned nightly toolchain (NOT `rustc 1.100.0`)**
  Run: `cd packages/circadian_engine_rs && cargo test -p ce-verify && cli-anything-jetlag-manager --json verify run kani`
  *(Document the exact pinned toolchain tag installed by `cargo kani setup` in `packages/circadian_engine_rs/KANI_TOOLCHAIN`; `verify run kani` reads it automatically.)*
  Expected: All unit tests PASS; every Kani harness reports `VERIFICATION:- SUCCESSFUL` with zero stubs.
- [ ] **Step 6: Commit**
  ```bash
  git add packages/circadian_engine_rs/crates/ce-verify
  git commit -m "feat(ce-verify): add CertifiedPlan validator and Kani proofs"
  ```

---

### Task 5: Standalone Verus Deductive Verification Crate (`ce-verify-verus`)

**Files:**
- Create: `packages/circadian_engine_rs/crates/ce-verify-verus/Cargo.toml`
- Create: `packages/circadian_engine_rs/crates/ce-verify-verus/rust-toolchain.toml` (Verus-pinned `rustc`)
- Create: `packages/circadian_engine_rs/crates/ce-verify-verus/src/lib.rs`
- Test: `packages/circadian_engine_rs/crates/ce-verify-verus/tests/vector_sync_test.rs`

**Interfaces:**
- Consumes: shared JSON discrete vectors (`tools/diff_harness/vectors/discrete.json`).
- Produces: unbounded SMT-verified `vstd` proofs for sleep-budget bounds, clinical-gate completeness, rolling 24 h caffeine window invariants (for *arbitrary* `n` doses), segment partition/monotonicity, and primary-block tiling checker soundness. (Excluded from main `Cargo.toml` `[workspace.members]` so `rustc 1.100.0` is never blocked.)

- [ ] **Step 1: Pin Verus toolchain in `ce-verify-verus/rust-toolchain.toml` and write pure integer/bool `spec`/`proof`/`exec` specifications for the 5 discrete invariants**
  Model caffeine doses & caps in **scaled fixed-point nanograms** (`1 mg = 1_000_000 ng`, so `total_ng > cap_ng + 1`), explicitly documenting that `f64` finiteness/rounding is owned by Kani/`ce-verify` while unbounded window math is owned by Verus. Include explicit `requires`/`ensures` for exact `24 * 3_600_000` boundary expiration and `count_zero_duration_markers` flag matching `ce-verify`.
- [ ] **Step 2: Run Verus and confirm zero errors / zero `admit()`**
  Run: `cli-anything-jetlag-manager --json verify run verus`
  *(Invokes `verus --crate-type=lib src/lib.rs` inside `packages/circadian_engine_rs/crates/ce-verify-verus/`.)*
  Expected: `ok: true`, `verification results:: N verified, 0 errors`.
- [ ] **Step 3: Write `vector_sync_test.rs` (zero `serde_json` dep on Verus's pinned fork — use flat generated vector arrays) comparing Verus `exec` outputs against expected values from `tools/diff_harness/vectors/discrete.json`**
  Run explicitly with `rustc --test` / `cargo test` inside `ce-verify-verus/` (separate from `verus --crate-type=lib src/lib.rs`). Do **not** depend on `ce-verify` directly (incompatible `rustc` toolchains); `ce-verify` is checked against the same `discrete.json` in Task 4.
- [ ] **Step 4: Run `vector_sync_test.rs` (PASS) and commit**
  ```bash
  git add packages/circadian_engine_rs/crates/ce-verify-verus
  git commit -m "feat(verify): add standalone Verus deductive proofs for discrete invariants"
  ```

---

### Task 6: Continuous ODE & PK/PD Proofs in Lean 4 and dReal

**Files:**
- Create: `formal/lean/lean-toolchain`
- Create: `formal/lean/lakefile.lean`
- Create: `formal/lean/CircadianProofs/{Photoreceptor,MelatoninPk,SleepCaffeine,PhaseEstimator,SolarEphemeris}.lean`
- Create: `formal/dreal/{rk4_error_bound.smt2,amplitude_floor_check.smt2,run_dreal.sh}`

**Interfaces:**
- Consumes: exact mathematical constants copied verbatim from `ce-core`.
- Produces: machine-checked Lean 4 theorems (zero `sorry`) over exact ℝ + dReal δ-unsatisfiability proofs for nonlinear ODE/RK4 bounds.

- [ ] **Step 1: Initialize Lean 4 + Mathlib project (`lean-toolchain`, `lakefile.lean`) with pinned Mathlib commit**
- [ ] **Step 2: Prove exact-ℝ analytical theorems (zero `sorry`)**
  - `Photoreceptor.lean`: `n_mem_Icc` (`n ∈ [0,1] ∧ I_eff ≥ 0 ∧ dt ≥ 0 → advancePhotoreceptorExact n I_eff dt ∈ [0,1]`), `activationRate_nonneg`.
  - `MelatoninPk.lean`: (a) continuous-ODE flow positivity (`H1, H2, H3 ≥ 0`), (b) **full discrete RK4 matrix `R(hA)` and all 3 intermediate-stage (`y1, y2, y3`) positivity** for `h ∈ [0, 0.05]` (noting `dtH == 0` silently drops `oralDoseMg > 0` per `melatonin_pk.dart:132-134`), and (c) `effect_mem_Icc` (`0 < effect h2 < mMax` in ℝ; saturates to `0.0`/`mMax` in `f64`).
  - `SleepCaffeine.lean`: `advanceS_mem_Icc` (explicit precondition `s ∈ [0, 1]`), `caffeine_post_peak_strictly_decreasing` (**covering both `ka != ke` AND the degenerate `ka == ke` branch** `C(t) = (d/vd)*ka*t*exp(-ka*t)` at `sleep_caffeine.dart:123,135-138`), bisection reachability bound (`fraction >= 1e-105` for `PREGNANCY` under `maxResidualSearchH = 4096`), `fr13_cutoff_ge_six` (while the `12.0 h` cutoff floor lives in `post_pass`/`hierarchical_solver`), `baseAlertness_mem_Icc`, `effectiveAlertness_mem_Icc` (explicit precondition `base_alertness ∈ [0, 1]`).
  - `PhaseEstimator.lean`: `tauC_mem_Icc` (`[23.85, 24.45]`), `etaAge_mem_Icc` (`[0.35, 1.0]`).
  - `SolarEphemeris.lean`: `sin_elevation_mem_Icc` (`[-1, 1]` clamped before **`asin`** — never `acos` — across `lat ∈ [-90, 90]`, `lon ∈ [-180, 180]`).
- [ ] **Step 3: Write `formal/dreal/*.smt2` and `run_dreal.sh`**
  Prove via δ-complete SMT (`δ = 1e-4`, containerized pinned digest):
  - `rk4_error_bound.smt2`: supremum bound on the JFK ODE right-hand side Jacobian / Lipschitz constant and 5th-derivative Taylor-remainder envelope over the **complete** state box (`tauXh ∈ [23.85, 24.45]`, `x, xc ∈ [-2, 2]`, `n ∈ [0, 1]`, `I_eff ∈ [0, 10000]` conditioned on `ContextMask::luxBounds` & `eta* <= 1.0`, `melatoninEffect ∈ [0, mMax]`, all three `asleep ∈ {true, false, none}` branches, **interval-split around `xc = 0` and `_tanh` clamp corner `xc = ±2.0`**), yielding an analytical upper bound on local RK4 truncation error at `dtH = 0.05 h`.
  - `amplitude_floor_check.smt2`: verify soft-barrier penalty dominance (`1000 * (0.6 - r)^2 > pi^2` for `r <= 0.45`) **explicitly for default `SolverWeights { phase: 1.0, amplitude: 1000.0 }`** (runtime hard enforcement of hourly-checkpoint `r >= 0.45` lives in `ce-verify::validate_amplitude_floor`).
- [ ] **Step 4: Run Lean 4 and dReal via the CLI-Anything harness**
  Run: `cli-anything-jetlag-manager --json verify run lean && cli-anything-jetlag-manager --json verify run dreal`
  Expected: Both return `ok: true` (`lake build` exits `0` with zero `sorry`/warnings; `run_dreal.sh` exits `0`, `unsat` for error-bound negation).
- [ ] **Step 5: Commit**
  ```bash
  git add formal/
  git commit -m "feat(formal): add Lean 4 ODE/PK/PD theorems and dReal RK4 bounds"
  ```

---

### Task 7: Port `ce-solver` Returning `CertifiedPlan` + Stage-Trace Emitter

**Files:**
- Create: `packages/circadian_engine_rs/crates/ce-solver/Cargo.toml`
- Create: `packages/circadian_engine_rs/crates/ce-solver/src/{lib,post_pass,stage0,frozen,beam,hierarchical,quick_turnaround,facade}.rs`
- Test: `packages/circadian_engine_rs/crates/ce-solver/tests/solver_parity_test.rs`

**Interfaces:**
- Consumes: `ce-types`, `ce-math`, `ce-core`, `ce-verify`.
- Produces (`ce-solver`):
  - `pub fn solve_trip(input: &SolverInput) -> Result<SegmentedPlanResult, EngineError>` (internal whole-trip solve returns `CertifiedPlan` before slicing)
  - `pub fn solve_trip_with_trace(input: &SolverInput) -> Result<(SegmentedPlanResult, SolveTrace), EngineError>` (Layer 2 diagnostic trace: spin-up state, Stage 0 masks, slot actions/costs, pre/post `PostPass`, `QuickTurnaroundEvaluation`)
  - `pub fn compare_quick_turnaround(input: &SolverInput, override_opt: Option<QuickTurnaroundOverride>) -> Result<QuickTurnaroundEvaluation, EngineError>`
  - `pub fn integrated_misalignment_total(plan: &PlanResult, input: &SolverInput) -> f64`
  - `pub struct HierarchicalCircadianSolver` with `solve(&self, input, override_mode, compliance_confirmed) -> Result<CertifiedPlan, EngineError>` and `try_solve(...)`

- [ ] **Step 1: Write failing tests in `crates/ce-solver/tests/solver_parity_test.rs`**
  Cover:
  - All **13** migrated low-level behavioral test scenarios (from `packages/circadian_engine/test/*_test.dart` excluding `golden_trips_test.dart` and `latency_test.dart`: short-notice, quick-turnaround, sleep-architecture, v1-evolution, v1-remediation, solver-facade, beam-search, etc.).
  - **Review Focus #5:** `quick_turnaround` strict inequality right at `mAnchor == 0.85 * mShift` (must pick **Shift**, not Anchor) vs `0.8499999 * mShift` (must pick **Anchor**), plus `CYP1A2_INHIBITED` + `pregnantOrNursing` (`halfLifeH = 8.0`, `12 h` cutoff floor).
  - Verbatim preservation of `post_pass.dart:659-660` vs `hierarchical_solver.dart:2426` cutoff behavior during parity.
  - Bounded termination assertions (slot count finite, `[false, true]` convergence retries capped at 2).
- [ ] **Step 2: Run `cargo test -p ce-solver` (verify FAIL)**
- [ ] **Step 3: Port `post_pass.rs`, `stage0.rs`, `frozen.rs`, `beam.rs`, `hierarchical.rs`, `quick_turnaround.rs`, and `facade.rs`**
  Use explicit secondary tie-break keys in every sort/prune/argmin. Zero `HashMap`/`HashSet`, zero raw `f64` transcendentals or `mul_add`. Return `CertifiedPlan` from every public solve path and use `CertifiedPlan::relabel_strategy` inside `quick_turnaround` so `ce-solver` cannot return an uncertified `PlanResult` (and document that `SegmentPlan` slices come strictly from a single `CertifiedPlan`).
- [ ] **Step 4: Run `cargo clippy -p ce-solver -- -D warnings && cargo test -p ce-solver`**
  Expected: PASS.
- [ ] **Step 5: Commit**
  ```bash
  git add packages/circadian_engine_rs/crates/ce-solver
  git commit -m "feat(ce-solver): port beam/hierarchical solvers returning CertifiedPlan"
  ```

---

### Task 8: `ce-cli` + Layers 2–4 Deterministic Compliance & `libm` Reconciliation

**Files:**
- Create: `packages/circadian_engine_rs/crates/ce-cli/Cargo.toml`
- Create: `packages/circadian_engine_rs/crates/ce-cli/src/main.rs`
- Modify: `tools/diff_harness/export_vectors.dart` (add stage-trace mode)
- Create: `tools/diff_harness/diff_fuzz.py`
- Create: `packages/circadian_engine/test/golden_manifest.json`
- Test: `packages/circadian_engine_rs/crates/ce-cli/tests/golden_and_latency_test.rs`

**Interfaces:**
- Consumes: `ce-solver`, `ce-verify`, `ce-types::canonical_json_sha256`.
- Produces (`ce-cli` subcommands): `golden`, `latency`, `scenario <name>`, `solve-json` (stdin→stdout), `trace-json` (stdin→stdout), `hash-goldens`.

- [ ] **Step 1: Implement `ce-cli` mirroring `tool/jetlag_engine_cli.dart` exit codes (`0`/`1`/`2`) and JSON output schema, plus `solve-json`, `trace-json`, `hash-goldens` — embedding all 5 `goldenFixtures` definitions from `packages/circadian_engine/test/golden_fixtures.dart` (note `tool/jetlag_engine_cli.dart golden` only runs 2 scenarios)**
- [ ] **Step 1b: Add persistent NDJSON batch `solve-json` worker mode to `tools/diff_harness/export_vectors.dart` (importing `circadian_engine_dart_ref`) so `diff_fuzz.py` feeds 10,000 cases through one warm Dart VM instead of spawning 10,000 cold JIT processes; record host OS + `libm` provenance in the fuzz report**
- [ ] **Step 2: Run Layer 2 stage-trace parity on all 5 golden fixtures**
  Run Dart ref exporter vs `ce-cli trace-json`. Confirm exact match on spin-up, Stage 0 masks, slot actions, `PostPass`, and `QuickTurnaroundEvaluation` (incl. fail-closed handling on non-finite `mShift`/`mAnchor`, `anchor_to_shift_ratio: None` when `m_shift == 0.0`, and `_singleCompatibleEvaluation` when one branch mismatches).
- [ ] **Step 3: Run Layer 3 golden compliance & `libm` reconciliation (**Review Focus #3**)**
  Compare `ce-cli` against `packages/circadian_engine/test/fixtures/*.json` using `cli-anything-jetlag-manager --json golden diff <fixture.json> <actual.json> --tol 1e-9` and `ce-cli hash-goldens` (single canonical float emitter — avoiding Python `1e-05` vs `serde_json` `1e-5` vs Dart `0.00001` formatting mismatch). Note `engine golden --backend both` runs only the 2 shared scenarios in Dart `tool/jetlag_engine_cli.dart` vs 5 in Rust `ce-cli` — compare per-fixture JSON files explicitly!
  - If all 5 match (`0` discrete diffs, `<= 1e-9` floats): record canonical SHA-256 + `libm` version in `golden_manifest.json`.
  - If any fixture diverges due to Apple `libm` vs software `libm`: prove via Layer 2 trace that the *first* divergent slot originates purely from a `<= 1 ULP` transcendental diff, log the clinical check report, and re-freeze canonical Rust-`libm` fixtures (`golden_schema_version: 2`) with `golden_manifest.json`.
- [ ] **Step 4: Write & run `tools/diff_harness/diff_fuzz.py` (10,000+ stratified seeded cases) via `cli-anything-jetlag-manager --json verify run diff-fuzz`**
  Stratify across: `±12 h`/`±14 h` offsets, DST transitions, polar latitudes, quick turnarounds near `0.85`, `preTravelDays ∈ {0..3}`, all 5 `CaffeineMetabolism` phenotypes, all `ClinicalScreen` combos, `ageYears ∈ {18, 35, 59, 60, 100}`, short-notice clamped horizons, and valid/stale/corrupted `priorPlan`.
  Assert: `0` unapproved discrete/error/warning/validator mismatches; log and audit any near-tie `<= 1 ULP` flip.
- [ ] **Step 5: Run `ce-cli latency` and confirm median `< 250 ms` + two-run bit-identical SHA-256**
  Run: `cd packages/circadian_engine_rs && cargo run --release -p ce-cli -- latency && cargo test --release -p ce-cli`
  Expected: `PASS`, median well below `250 ms`.
- [ ] **Step 6: Commit**
  ```bash
  git add packages/circadian_engine_rs/crates/ce-cli tools/diff_harness packages/circadian_engine/test/golden_manifest.json
  git commit -m "feat(ce-cli): add deterministic compliance, trace diff, and 10k fuzzer"
  ```

---

### Task 9: `ce-ffi` Panic-Safe C ABI & Thin Dart Build Hooks FFI Wrapper

**Files:**
- Create: `packages/circadian_engine_rs/crates/ce-ffi/{Cargo.toml,build.rs,src/lib.rs}`
- Create: `packages/circadian_engine_rs/crates/ce-ffi/include/circadian_engine.h` (via `cbindgen`)
- Create: `packages/circadian_engine/hook/build.dart`
- Modify: `packages/circadian_engine/pubspec.yaml` (add `hooks`, `code_assets`, `ffi`; keep zero app-logic runtime deps)
- Create: `packages/circadian_engine/lib/src/ffi_bridge.dart`
- Modify: `packages/circadian_engine/lib/circadian_engine.dart` (export high-level G1 API + models/enums only)
- Delete: the exact 13 migrated low-level Dart test files under `packages/circadian_engine/test/`: `beam_search_solver_test.dart`, `jfk_oscillator_test.dart`, `melatonin_pk_test.dart`, `models_test.dart`, `quick_turnaround_test.dart`, `short_notice_test.dart`, `sleep_architecture_test.dart`, `sleep_caffeine_test.dart`, `sleep_policy_test.dart`, `solar_context_test.dart`, `solver_facade_test.dart`, `v1_evolution_test.dart`, `v1_remediation_test.dart` (explicitly keep `golden_fixtures.dart`, `golden_trips_test.dart`, `latency_test.dart`, and `packages/circadian_engine/tool/generate_goldens.dart`)
- Modify: `.github/workflows/ci.yml` (`quality`, `android-build`, `ios-build`, `maestro-smoke`), `.github/workflows/release.yml`, and `.github/workflows/e2e.yml` (`scripts/e2e_android.sh`, `scripts/e2e_ios.sh`) — add Rust `1.100.0`, targets (incl. `armv7-linux-androideabi`), and NDK setup *in this task* so PRs stay green as soon as `hook/build.dart` lands
- Test: `packages/circadian_engine/test/ffi_bridge_test.dart`

**Interfaces:**
- Consumes: `ce-types`, `ce-core`, `ce-verify`, `ce-solver`.
- Produces (`ce-ffi` C ABI — **`panic = "unwind"`, `catch_unwind(AssertUnwindSafe(...))` on every `extern "C"` fn with raw pointer writes outside, reject `len > MAX_FFI_PAYLOAD_BYTES` (16 MB), handle `len == 0` without calling `slice::from_raw_parts` on null, empty buffers return `null_mut()`/`0`, zero-init all `out_*` pointers on entry, `cbindgen >= 0.28.0` with `usize_is_size_t = true`, error statuses `1..=5` write UTF-8 messages to `out_ptr`/`out_len` (or `out_err_ptr`/`out_err_len` for `ce_caffeine_rolling_cap_exceeded_json`) freed by `ce_free_buffer`**):
  - `int32_t ce_is_valid_sleep_window(int32_t start_min, int32_t end_min);` (returns `1` = valid, `0` = invalid)
  - `int32_t ce_caffeine_rolling_cap_exceeded_json(const uint8_t* ptr, size_t len, uint8_t* out_bool, uint8_t** out_err_ptr, size_t* out_err_len);`
  - `int32_t ce_current_profile_clinical_warning_codes_json(const uint8_t* req_ptr, size_t req_len, uint8_t** out_ptr, size_t* out_len);`
  - `int32_t ce_solve_trip_json(const uint8_t* req_ptr, size_t req_len, uint8_t** out_ptr, size_t* out_len);`
  - `int32_t ce_validate_plan_json(const uint8_t* req_ptr, size_t req_len, uint8_t** out_ptr, size_t* out_len);`
  - `int32_t ce_evaluate_clinical_gates_json(const uint8_t* req_ptr, size_t req_len, uint8_t** out_ptr, size_t* out_len);`
  - `int32_t ce_sleep_budget_json(int32_t start_min, int32_t end_min, uint8_t** out_ptr, size_t* out_len);`
  - `void ce_free_buffer(uint8_t* ptr, size_t len);` (no-op if `ptr == null`)
  - Status codes: `0 = OK`, `1 = INVALID_ARGUMENT`, `2 = PRIOR_PLAN_MISMATCH`, `3 = PLAN_INVARIANT`, `4 = INTERNAL_PANIC`, `5 = CODEC_ERROR`.
- Produces (Dart `circadian_engine`): `solveTrip`, `computePlanOffline`, `computeTripPlanOffline`, `isValidSleepWindow`, `sleepBudgetForWindow`, `evaluateClinicalGates`, `class CaffeineCapPolicy { const CaffeineCapPolicy({required this.fallbackDoseMg, required this.countZeroDurationMarkers}); }`, `caffeineRollingCapExceeded({required List<ActionBlock> blocks, required int boundaryMs, required double capMg, CaffeineCapPolicy policy})`, `currentProfileClinicalWarningCodes(ProfileSnapshot profile, {bool includeUnconditionalMelatonin = false})`, `validatePlanResult`, plus all models/enums & typed errors (`PriorPlanMismatchError`, `PlanInvariantError`, `ArgumentError`).

- [ ] **Step 1: Write failing `packages/circadian_engine/test/ffi_bridge_test.dart`**
  Include **Review Focus #1** cases: null pointers (direct FFI smoke), malformed JSON, invalid UTF-8 bytes, `NaN`/`Infinity` tokens, oversized (>16 MB) payload, negative/boundary `utcMs`, `PriorPlanMismatchError` round-trip, `PlanInvariantError` round-trip, `Isolate.run` via `computeTripPlanOffline`, `currentProfileClinicalWarningCodes` parity, and golden-fixture SHA-256 check through Dart FFI.
- [ ] **Step 2: Run `cd packages/circadian_engine && dart test test/ffi_bridge_test.dart` (verify FAIL)**
- [ ] **Step 3: Implement `ce-ffi` (`cbindgen >= 0.28.0` with `usize_is_size_t = true`, `panic = "unwind"`, `ce_is_valid_sleep_window` checking `[0, 1439]` before subtraction, `ce_free_buffer` guarding `ptr.is_null() || len == 0`, `unsafe_op_in_unsafe_fn = "deny"` + mandatory `// SAFETY:` comments; every other crate keeps `#![forbid(unsafe_code)]`), `hook/build.dart` (`DynamicLoadingBundled()` `cdylib`, `output.dependencies.addAll(...)` on `../circadian_engine_rs/{Cargo.toml,Cargo.lock,crates/**/src/*.rs}`, `CARGO_TARGET_DIR` inside `input.outputDirectoryShared`, Android NDK `CARGO_TARGET_*_LINKER` + `AR_*` wired from `input.config.code.cCompiler`, targets `x86_64-unknown-linux-gnu`, `aarch64-apple-darwin`, `aarch64-apple-ios`, `aarch64-apple-ios-sim`, `aarch64-linux-android`, **`armv7-linux-androideabi`**, `x86_64-linux-android` + `CIRCADIAN_ENGINE_PREBUILT_DIR` override), `ffi_bridge.dart` (copying UTF-8 via `utf8.decode(outPtr.asTypedList(outLen))` and calling `ce_free_buffer` in `finally` on all statuses including `1..=5`), narrowed `circadian_engine.dart`; delete the 13 listed test files; update `ci.yml`, `release.yml`, and `e2e.yml` with Rust + targets + NDK setup**
- [ ] **Step 4: Run `cd packages/circadian_engine && dart analyze --fatal-infos && dart test` (verify PASS) + verify cross-compile `cargo check` for available mobile targets**
- [ ] **Step 5: Commit**
  ```bash
  git add packages/circadian_engine_rs/crates/ce-ffi packages/circadian_engine
  git commit -m "feat(ffi): expose panic-safe C ABI and Dart Build Hooks wrapper"
  ```

---

### Task 10: Unify `lib/core/clinical_guard.dart` & Bump Engine Version to `0.4.0`

**Files:**
- Modify: `lib/core/clinical_guard.dart` (add Drift-row `ActionBlock` → `eng.ActionBlock` adapter; preserve fail-closed `hasMelatoninContraindications` JSON parsing; delegate `exceedsDailyCaffeineCap` to `eng.caffeineRollingCapExceeded(..., policy: const eng.CaffeineCapPolicy(fallbackDoseMg: 0.0, countZeroDurationMarkers: true))`, delegate `currentProfileClinicalWarningCodes` with `includeUnconditionalMelatonin: true`, and keep the 4 boolean helper predicates consistent with `eng.evaluateClinicalGates`)
- Modify: `packages/circadian_engine/pubspec.yaml` (`version: 0.4.0`)
- Modify: `lib/core/plan_controller.dart:15` (`planEngineVersion = 'circadian_engine-0.4.0'`)
- Modify: `test/tool/jetlag_engine_cli_test.dart`, `test/sync_service_test.dart`, `test/timeline_test.dart` (incl. test description at L1877), `test/disruption_test.dart`, `test/data/repositories_test.dart` (update `'circadian_engine-0.3.0'` → `'circadian_engine-0.4.0'`); also refresh version mentions in `README.md` and `jetlag-manager-specs.md` (`pubspec.lock` updates via `flutter pub get`)
- Test: `test/timeline_test.dart` (add **Review Focus #4** legacy `0.3.0` persisted-plan regeneration tests for both `freshSolveOnMismatch` branches)

**Interfaces:**
- Consumes: `caffeineRollingCapExceeded`, `CaffeineCapPolicy`, `currentProfileClinicalWarningCodes`, `evaluateClinicalGates` from `package:circadian_engine`.
- Produces: unchanged public API of `lib/core/clinical_guard.dart` backed by verified Rust logic; `planEngineVersion == 'circadian_engine-0.4.0'`.

- [ ] **Step 1: Add failing tests in `test/timeline_test.dart` pinning Review Focus #4**
  Seed a persisted plan stamped `'circadian_engine-0.3.0'` and assert:
  - with `freshSolveOnMismatch: false`, `PlanController` throws `PriorPlanMismatchError` without calling `solve`;
  - with `freshSolveOnMismatch: true`, `PlanController` calls `solve` with `replanFromNow: false` and `priorPlan: null` instead of passing a stale Apple-`libm` prefix into Rust replay.
- [ ] **Step 2: Run `flutter test test/timeline_test.dart` (verify FAIL on version mismatch)**
- [ ] **Step 3: Refactor `lib/core/clinical_guard.dart` to call verified `circadian_engine` predicates; bump `pubspec.yaml` & `planEngineVersion` to `0.4.0`; update the 5 test files**
- [ ] **Step 4: Run required app/UI checks per `packages/circadian_engine/AGENTS.md` + `tool/jetlag_engine_cli.dart`**
  Run:
  ```bash
  flutter test test/timeline/plan_visual_test.dart test/notifications/rolling_scheduler_test.dart test/timeline_test.dart test/disruption_test.dart test/sync_service_test.dart test/tool/jetlag_engine_cli_test.dart test/data/repositories_test.dart
  dart run tool/jetlag_engine_cli.dart golden
  dart run tool/jetlag_engine_cli.dart latency
  ```
  Expected: All exit `0`, `validator_ok=true`, `median < 250ms`.
- [ ] **Step 5: Commit**
  ```bash
  git add lib/core/clinical_guard.dart lib/core/plan_controller.dart packages/circadian_engine/pubspec.yaml test/
  git commit -m "feat(app): delegate clinical_guard to verified Rust engine and bump to 0.4.0"
  ```

---

### Task 11: CI Gates, Coverage Refactor, `AGENTS.md` & Cutover Checklist

**Files:**
- Modify: `scripts/package_gate.sh` (add Cargo branch running only when `${PACKAGES_DIR}/circadian_engine_rs/Cargo.toml` exists — preserving `PACKAGE_*_CMD` seams for `scripts/tests/package_gate_test.sh` — running `cargo fmt --check`, `cargo clippy --workspace --all-targets -- -D warnings`, `RUSTDOCFLAGS="-D warnings" cargo doc --no-deps --workspace`, `rust-code-analysis-cli` cyclomatic `<= 10` on workspace `src/` dirs, `cargo deny check`, `cargo-machete`, `cargo test --workspace`, `cargo llvm-cov --fail-under-lines 95`; remove Apple-`libm` `JETLAG_SKIP_GOLDENS` bypass for `circadian_engine`; pass `ENGINE_MIN=90` when gating the thin Dart wrapper)
- Modify: `scripts/complexity.sh` (add Rust cyclomatic `<= 10` check via `rust-code-analysis-cli` on `packages/circadian_engine_rs/crates/` alongside existing Dart check)
- Modify: `test/timeline/plan_visual_test.dart:590` and `README.md` (switch UI PNG golden guard from `JETLAG_SKIP_GOLDENS` → `JETLAG_SKIP_UI_GOLDENS`)
- Modify: `.github/workflows/ci.yml` (add PR-blocking `rust-quality` incl. rustdoc, cyclomatic `<= 10`, `cargo deny check`, `engine-determinism-linux`, path-filtered `rust-verify-fast`; add nightly/`workflow_dispatch`/release `rust-verify-heavy` for Verus + Lean 4 + dReal; run `engine-determinism-macos` on `macos-15` keeping the UI PNG golden step, `continue-on-error: true` on PRs / required on release tags; keep `ios-build` on `macos-latest` compile-only)
- Modify: `scripts/e2e_android.sh` (add Android emulator SHA-256 golden smoke check via `integration_test/` inside `maestro-smoke`)
- Modify: `packages/circadian_engine/AGENTS.md` (require formal-verifier receipts alongside existing 3-role crew)
- Delete (only **after** all cutover criteria pass): `tools/diff_harness/dart_ref/`

**Interfaces:**
- Consumes: all previous tasks passing cleanly.
- Produces: enforced CI verification & cross-platform determinism pipeline.

- [ ] **Step 1: Update `scripts/package_gate.sh`, `test/timeline/plan_visual_test.dart`, `README.md`, `scripts/e2e_android.sh`, and `.github/workflows/ci.yml`**
  Pin tool versions in CI (`rust 1.100.0`, `cbindgen`, Kani pinned nightly, `verus`, `lean`, `dreal` container digest). Keep `JETLAG_SKIP_UI_GOLDENS` independent of engine goldens.
- [ ] **Step 2: Run full local gate check**
  Run: `cli-anything-jetlag-manager --json gate run check && cli-anything-jetlag-manager --json gate run rust && bash scripts/tests/package_gate_test.sh && pytest -v agent-harness/cli_anything/jetlag_manager/tests/`
  Expected: All exit `0`; Rust engine coverage `>= 95%`; Dart wrapper coverage `>= 90%`; CLI-Anything harness tests pass.
- [ ] **Step 3: Update `packages/circadian_engine/AGENTS.md` with verifier & fuzz gate instructions (referencing `cli-anything-jetlag-manager`)**
- [ ] **Step 4: Run cutover checklist before deleting `tools/diff_harness/dart_ref/`**
  Confirm:
  - Kani: 100% pass, 0 unsound stubs (transcendental-free shipped functions)
  - Verus: 100% pass (`--crate-type=lib`), 0 `admit()`
  - Lean 4: `lake build` pass, 0 `sorry`
  - dReal: all `.smt2` checks pass (`unsat` for error-bound negation)
  - Layer 3 & 4: 5/5 goldens match `golden_manifest.json` + identical SHA-256 on Linux, macOS (`macos-15`), & Android emulator + 10,000+ fuzz cases with 0 unexplained divergences
  - Android debug build, iOS simulator build, Maestro smoke pass
  Delete `tools/diff_harness/dart_ref/` in a dedicated final commit once confirmed.
- [ ] **Step 5: Commit**
  ```bash
  git add scripts/package_gate.sh scripts/complexity.sh scripts/e2e_android.sh test/timeline/plan_visual_test.dart README.md .github/workflows/ci.yml packages/circadian_engine/AGENTS.md
  git commit -m "ci: enforce Rust coverage, Kani/Verus/Lean/dReal, and cross-platform SHA-256 gates"
  ```
