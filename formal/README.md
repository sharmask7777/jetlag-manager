# Formal verification

This directory holds the checked-in artifacts for the formal verification of the
Rust circadian engine, and the ledger that tracks which shipped function each
artifact covers.

**Current state of the product:** the Dart engine in `packages/circadian_engine`
remains the app's plan-generation path; the Rust engine is called via FFI for
two clinical guards. The formal artifacts below therefore cover a small,
safety-focused slice of the engine - not the whole engine, and not the Dart app
path.

**Authoritative status:** [`VERIFICATION.md`](VERIFICATION.md), generated from
[`verification-ledger.toml`](verification-ledger.toml) by
`scripts/check_verification_ledger.py`. Of the 137 shipped functions it
classifies, 113 are `uncovered`, 16 `partial`, 6 `proven_shipped`, 2
`proven_model` (0 `not_applicable`). An `uncovered` function has no formal
artifact; do not read this directory as a proof of the engine.

## Tool boundaries

| Tool | Boundary | What it checks | Artifacts |
|---|---|---|---|
| **Kani** (pinned 0.68.0) | Shipped discrete Rust code plus its `f64` guards (`ce-verify`, and the `ce-core` kernels it calls) | Bounded model checking of the real code: exact clamps and boundary instants, NaN/±Inf fail-closed behavior, precedence, segment split/type mapping, amplitude floor, melatonin gate | `packages/circadian_engine_rs/crates/ce-verify/src/kani_proofs.rs` (14 harnesses); mutation manifest `formal/mutants.toml` |
| **Verus** (pinned in `formal/toolchain-versions.env`) | Unbounded discrete models in `ce-verify-verus`, linked to production output by generated vectors where the ledger says `vector_sync` | SMT deductive proofs over pure integer/bool models (caffeine caps in scaled nanograms). 2 of the 5 models are vector-linked, 3 are unlinked models | `packages/circadian_engine_rs/crates/ce-verify-verus/src/lib.rs`, `tests/vector_sync_test.rs` |
| **Lean 4** (v4.14.0, Mathlib v4.14.0) | Exact-`ℝ` analytic properties of formulas transcribed from `ce-core` | Clamps/range bounds, post-peak decay bounds, RK4 stage positivity, the FR-13 6 h floor (18 theorems) - not `f64` equivalence | `formal/lean/CircadianProofs/` |
| **dReal** (pinned Docker image) | Two nonlinear-real-arithmetic checks | The RK4 algebraic Lipschitz envelope (`L_bound <= 4.0`), and the amplitude-floor soft-barrier dominance (`1000·(0.6-r)² > π²` for `r ∈ [0, 0.45]`) | `formal/dreal/*.smt2`, `formal/dreal/run_dreal.sh` |

Boundary notes:

- **Verus vector link:** `cargo test` compiles `ce-verify-verus` without
  `verus_keep_ghost`, so the generated vectors exercise the plain-Rust mirror
  functions (`#[cfg(not(verus_keep_ghost))]`), not the proven Verus `exec fn`
  models. The mirror and the exec model are hand-synced; the vectors do not
  mechanically link the proven model.
- **Kani:** each harness proves the property its name states; the nightly
  mutation matrix (`formal/mutants.toml`, 28 mutants) checks that the harness
  fails when its target property is broken. Every seeded harness kills at least
  two mutants; the recorded run killed all 28.
- **Lean:** `Constants.lean` is generated from the shipped Rust by
  `scripts/gen_lean_constants.py`; `NonVacuity.lean` instantiates every
  theorem's hypotheses; `Axioms.lean` prints every theorem's axioms, and the
  heavy job fails on any `sorryAx`. There is no `sorry`.
- **Tier 3 is roadmap:** solver termination, the `CertifiedPlan` return path,
  the replan contract and the quick-turnaround rule have no artifact yet.

## Artifact map

| Path | Contents |
|---|---|
| `formal/verification-ledger.toml` | Checked-in classification of every shipped public function: status, artifacts, linkage, notes |
| `formal/VERIFICATION.md` | Generated report (do not edit by hand) |
| `formal/mutants.toml` | Kani mutation manifest: one textual mutation per entry plus the harness that must fail |
| `formal/toolchain-versions.env` | Pinned Kani/Verus/dReal/Lean versions shared by scripts and CI |
| `formal/lean/` | Lean 4 project: `lean-toolchain`, `lakefile.lean`, root `CircadianProofs.lean`, and `CircadianProofs/{Photoreceptor,MelatoninPk,SleepCaffeine,PhaseEstimator,SolarEphemeris,Constants,NonVacuity,Axioms}.lean` |
| `formal/dreal/` | Two `.smt2` checks and the `run_dreal.sh` runner |
| `packages/circadian_engine_rs/crates/ce-verify/src/kani_proofs.rs` | The 14 Kani harnesses |
| `packages/circadian_engine_rs/crates/ce-verify-verus/` | Standalone Verus crate: `src/lib.rs` (5 models), `tests/vector_sync_test.rs`, its own `rust-toolchain.toml` and `Cargo.lock` |
| `tools/diff_harness/vectors/` | Generated model-sync vectors (`discrete.json`, `continuous.json`, `verus_model_sync.tsv`) |
| `scripts/` | `check_verification_ledger.py`, `kani_mutants.py`, `gen_lean_constants.py`, `install_verus.sh` |

## Running locally

Run from the `lusca/` repository root unless noted.

**Kani** (install once):

```sh
cargo install --locked kani-verifier --version 0.68.0 && cargo kani setup
cd packages/circadian_engine_rs
cargo kani -p ce-verify                                    # all 14 harnesses
cargo kani -p ce-verify --harness proof_sleep_budget_exact # one harness
```

**Verus**:

```sh
bash scripts/install_verus.sh
verus --crate-type=lib packages/circadian_engine_rs/crates/ce-verify-verus/src/lib.rs
(cd packages/circadian_engine_rs/crates/ce-verify-verus && cargo test)  # vector tests
```

**Lean 4**:

```sh
cd formal/lean
lake exe cache get
lake build
# from the repo root: generated constants must match the Rust source
python3 scripts/gen_lean_constants.py --check
```

**dReal** (uses a local `dreal`, or Docker with the pinned image):

```sh
bash formal/dreal/run_dreal.sh
```

**Verification ledger**:

```sh
python3 scripts/check_verification_ledger.py --root . --ledger formal/verification-ledger.toml --check
# regenerate formal/VERIFICATION.md after editing the ledger
python3 scripts/check_verification_ledger.py --root . --ledger formal/verification-ledger.toml --report formal/VERIFICATION.md
```

**Kani mutation matrix**:

```sh
python3 scripts/kani_mutants.py --dry-run   # validate the manifest offline
python3 scripts/kani_mutants.py             # requires cargo-kani; exit 1 on a survivor
```

The manifest seeds 28 mutants across 14 of the 25 harnesses; every seeded
harness kills at least 2 mutants.

**Differential fuzzing**:

```sh
python3 tools/diff_harness/diff_fuzz.py --count 200 --rust-only  # what CI runs
python3 tools/diff_harness/diff_fuzz.py                          # manual Dart parity (needs dart)
```

**Agent-harness shortcut** (`cli-anything-jetlag-manager`):

```sh
cli-anything-jetlag-manager --json verify run kani   # also verus | lean | dreal | diff-fuzz
```

## When it runs

- `rust-verify-fast` - Kani 0.68.0 on every PR/push.
- `rust-verify-heavy` - Verus, Lean, dReal, and the `ce-verify-verus` tests on
  schedule, `workflow_dispatch`, and tags; it fails closed when a tool is
  missing.
- `rust-verify-mutants` - the mutation matrix on schedule/`workflow_dispatch`.
- The ledger check and the 200-case Rust-only differential fuzz run in the PR
  `rust-quality` job.
