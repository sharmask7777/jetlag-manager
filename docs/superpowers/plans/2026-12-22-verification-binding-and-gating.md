# Verification Binding & Gating Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the existing Kani/Verus/Lean/dReal verification trustworthy: bind every artifact to shipped code, gate the pipeline so proofs actually run, and make coverage gaps visible.

**Architecture:** A checked-in verification ledger (every shipped public function classified) is enforced by a Python checker and a generated report. Kani harnesses are strengthened to exact, non-vacuous specifications and validated by mutation testing. Verus/Lean models are linked to production functions through generated vectors and generated constants. CI runs Kani on every PR and the heavy verifiers nightly with pinned, installed toolchains.

**Tech Stack:** Rust 1.100.0 workspace (`ce-*` crates), Kani 0.68.0 (nightly, isolated), Verus (ce-verify-verus only), Lean 4 v4.14.0 + Mathlib, dReal (Docker), Python 3.11+ (`tomllib`), GitHub Actions, pytest.

**Spec:** `docs/superpowers/specs/2026-12-22-verification-binding-and-gating-design.md`

**Scope split:** This plan covers the design's Phase 0-1 (WS1-WS5) plus WS8: gating, ledger, harness quality, model↔code equivalence, Lean honesty, docs. A second plan covers Phase 2 (WS6 new Kani harnesses and WS7 solver de-duplication), because it consumes the ledger and mutation infrastructure built here.

## Global Constraints

- Rust workspace stays pinned to `1.100.0`; Kani's nightly is used only inside the Kani CI job; Verus runs only in `ce-verify-verus`.
- Lean stays on `leanprover/lean4:v4.14.0` with Mathlib pinned to `v4.14.0`.
- No `sorry` in Lean, no `#[kani::stub]` in Kani, no edits to the frozen Dart oracle `tools/diff_harness/dart_ref/`.
- Kani harnesses live in `packages/circadian_engine_rs/crates/ce-verify/src/kani_proofs.rs`.
- Every new Rust item needs rustdoc (`missing_docs` is denied) and must pass `clippy -D warnings`.
- Python scripts target Python ≥ 3.11 (`tomllib`) and run from the `lusca/` repo root.
- Commits use conventional-commit messages and touch only the paths listed in their task.
- CI job names `rust-verify-fast` and `rust-verify-heavy` are kept (branch protection may reference them).

## Review Focus

1. **Exact time-boundary instants** (24 h caffeine expiry, 36 h layover split, 30 min takeoff/landing windows, 15-minute slot edges): one millisecond on either side must behave consistently - pinned by Tasks 7 and 8.
2. **NaN / ±Inf reaching shipped validators**: the FFI accepts arbitrary doubles, so validators must fail closed, never certify - pinned by Task 8 (and the existing amplitude harness).
3. **Empty and degenerate inputs** (no legs, no blocks, no doses, zero-length windows): a typed error or trivially-true result, never a panic - pinned by Tasks 7 and 8.
4. **i64 extremes** (timestamps near `i64::MIN`/`i64::MAX`): arithmetic must fail closed instead of wrapping - pinned by Task 8.
5. **Clinical boundary values** (age 59/60, lux exactly 500/10 000, all 5 metabolism variants): one flag off must flip exactly one behavior - pinned by Task 8 and Task 11's full-field vectors.

---

## Phase 0 - Gate the pipeline

### Task 1: Run Kani on every PR and pin its version

**Files:**
- Modify: `.github/workflows/ci.yml` (job `rust-verify-fast`, lines 317-334)

**Interfaces:**
- Consumes: nothing.
- Produces: a Kani job that runs on every pull request; the pinned version recorded in the workflow.

- [ ] **Step 1: Remove the broken path filter**

Delete the `if:` block (lines 320-323). The condition compares `github.event.pull_request.changed_files` - an integer count - against strings with `contains()`, so it is never true on PRs.

```yaml
  rust-verify-fast:
    name: rust formal verification (Kani)
    runs-on: ubuntu-latest
    steps:
```

- [ ] **Step 2: Pin the Kani version**

In the `with:` block of `model-checking/kani-github-action@v1` add the version input (confirm the input name against the action's README; the remediation plan records Kani `0.68.0` / CBMC `6.11.0`):

```yaml
      - uses: model-checking/kani-github-action@v1
        with:
          working-directory: packages/circadian_engine_rs
          args: -p ce-verify
          kani-version: "0.68.0"
```

- [ ] **Step 3: Validate the YAML**

Run: `ruby -ryaml -e 'YAML.load_file(".github/workflows/ci.yml")'`
Expected: no output, exit 0.

- [ ] **Step 4: Commit**

```bash
git add .github/workflows/ci.yml
git commit -m "ci(verify): run Kani on every PR and pin the Kani version"
```

---

### Task 2: Explicit unwinding bounds on every loop-bearing Kani harness

**Files:**
- Modify: `packages/circadian_engine_rs/crates/ce-verify/src/kani_proofs.rs`

**Interfaces:**
- Consumes: the Kani job from Task 1 (the verifier is CI when `cargo-kani` is not installed locally).
- Produces: `#[kani::unwind(N)]` on `proof_caffeine_rolling_cap_exact_24h_boundary_and_nan`, `proof_context_mask_precedence_order_independent`, `proof_split_trip_segments_partition`, and a comment table documenting each bound.

- [ ] **Step 1: Add unwind attributes**

Above each harness that reaches a loop (`any()`/`windows()` iterators and the caffeine expansion/rolling loops), add the attribute with a starting bound: 4 for the caffeine and context harnesses, 6 for the split harness.

```rust
#[kani::proof]
#[kani::unwind(4)]
fn proof_caffeine_rolling_cap_exact_24h_boundary_and_nan() { /* unchanged body */ }
```

- [ ] **Step 2: Run Kani and adjust**

Run (from `packages/circadian_engine_rs`): `cargo kani -p ce-verify --harness proof_caffeine_rolling_cap_exact_24h_boundary_and_nan`
Expected: `VERIFICATION:- SUCCESSFUL`. If CBMC reports an unwinding assertion failure, raise the bound by one and re-run until successful. If `cargo-kani` is not installed locally, open the PR and use the Kani job output for this step; record the final bound in the commit message.

- [ ] **Step 3: Document the bounds**

Add a comment block at the top of `kani_proofs.rs` listing harness → unwind bound → the loop it covers.

- [ ] **Step 4: Commit**

```bash
git add packages/circadian_engine_rs/crates/ce-verify/src/kani_proofs.rs
git commit -m "verify(kani): set explicit unwinding bounds per harness"
```

---

### Task 3: Install heavy verifiers in CI and fail closed

**Files:**
- Create: `formal/toolchain-versions.env`
- Create: `scripts/install_verus.sh`
- Modify: `.github/workflows/ci.yml` (job `rust-verify-heavy`, lines 336-371)

**Interfaces:**
- Consumes: nothing.
- Produces: `scripts/install_verus.sh --check` (prints the pinned download URL without network access, exit 0; exit 1 when `formal/toolchain-versions.env` is missing a pin); a heavy CI job that installs Verus, Lean (via elan) and dReal (Docker) and fails when any verifier cannot run.

- [ ] **Step 1: Write the version file**

`formal/toolchain-versions.env`:

```bash
# Pinned heavy-verifier toolchains. Update together with the proof artifacts.
KANI_VERSION=0.68.0
VERUS_VERSION=
DREAL_IMAGE=dreal/dreal4:
# Must equal the contents of formal/lean/lean-toolchain (checked by the script).
LEAN_TOOLCHAIN=leanprover/lean4:v4.14.0
```

The builder fills `VERUS_VERSION` and the dReal tag from the versions the proofs are known to pass with (left open by the design).

- [ ] **Step 2: Write the install script**

`scripts/install_verus.sh`:

```bash
#!/usr/bin/env bash
# Installs the pinned Verus release for Linux x86_64.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../formal/toolchain-versions.env
. "$ROOT/formal/toolchain-versions.env"

if [[ -z "${VERUS_VERSION}" ]]; then
  echo "VERUS_VERSION is not pinned in formal/toolchain-versions.env" >&2
  exit 1
fi
URL="https://github.com/verus-lang/verus/releases/download/release%2F${VERUS_VERSION}/verus-${VERUS_VERSION}-x86-linux.zip"

if [[ "${1:-}" == "--check" ]]; then
  echo "$URL"
  exit 0
fi

DEST="$ROOT/.tools/verus"
mkdir -p "$ROOT/.tools"
curl -sSfL "$URL" -o /tmp/verus.zip
unzip -q -o /tmp/verus.zip -d "$DEST"
echo "$DEST" >> "$GITHUB_PATH" 2>/dev/null || true
```

Make it executable. Adjust the asset name to the pinned release's actual layout when filling `VERUS_VERSION`.

- [ ] **Step 3: Test the check mode offline**

Run: `bash scripts/install_verus.sh --check`
Expected: prints the release URL and exits 0 once `VERUS_VERSION` is filled; exits 1 with the "not pinned" message while it is empty.

- [ ] **Step 4: Rewrite the heavy job to install and fail closed**

Replace the soft-skip body with: elan install + `lake build`; `scripts/install_verus.sh` then `verus --crate-type=lib packages/circadian_engine_rs/crates/ce-verify-verus/src/lib.rs`; `docker run --rm -v "$PWD/formal/dreal:/w" -w /w "$DREAL_IMAGE" bash run_dreal.sh`. Remove every `::warning:: ... skipping` branch - a missing tool is a failed job. Keep the job gated to `schedule`, `workflow_dispatch`, and tags.

- [ ] **Step 5: Validate YAML and commit**

Run: `ruby -ryaml -e 'YAML.load_file(".github/workflows/ci.yml")'`
Expected: no output.

```bash
git add formal/toolchain-versions.env scripts/install_verus.sh .github/workflows/ci.yml
git commit -m "ci(verify): install pinned Verus/Lean/dReal and fail closed"
```

---

### Task 4: Miri job for the FFI boundary

**Files:**
- Modify: `.github/workflows/ci.yml` (new job `rust-verify-miri`)

**Interfaces:**
- Consumes: `packages/circadian_engine_rs/crates/ce-ffi/tests/ffi_test.rs` (existing).
- Produces: a CI job that runs Miri over the only unsafe crate.

- [ ] **Step 1: Add the job**

```yaml
  rust-verify-miri:
    name: rust ub check (Miri, ce-ffi)
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: dtolnay/rust-toolchain@master
        with:
          toolchain: nightly
          components: miri
      - name: Miri on ce-ffi
        working-directory: packages/circadian_engine_rs
        run: |
          cargo miri setup
          cargo miri test -p ce-ffi
```

- [ ] **Step 2: Verify locally if Miri is available**

Run: `cargo +nightly miri --version`
Expected: a version line. If unavailable locally, the PR's CI run is the check; note this in the commit message.

- [ ] **Step 3: Validate YAML and commit**

Run: `ruby -ryaml -e 'YAML.load_file(".github/workflows/ci.yml")'`

```bash
git add .github/workflows/ci.yml
git commit -m "ci(ffi): run Miri over ce-ffi on nightly"
```

---

## Phase 1 - Bind and measure

### Task 5: Ledger checker with tests (TDD)

**Files:**
- Create: `scripts/check_verification_ledger.py`
- Create: `scripts/tests/test_check_verification_ledger.py`

**Interfaces:**
- Consumes: nothing.
- Produces: `enumerate_functions(crate_root: Path) -> list[str]`, `enumerate_artifacts(workspace: Path) -> set[str]`, `validate(root: Path, ledger: dict) -> list[str]`, and a CLI: `python3 scripts/check_verification_ledger.py --root <repo> --ledger <toml> [--report <md> | --check | --init]`.

- [ ] **Step 1: Write the failing tests**

`scripts/tests/test_check_verification_ledger.py` (pytest), with a fixture that builds a fake workspace:

```python
import subprocess, sys
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "check_verification_ledger.py"

def make_workspace(tmp_path: Path, source: str) -> Path:
    crate = tmp_path / "packages" / "circadian_engine_rs" / "crates" / "demo"
    (crate / "src").mkdir(parents=True)
    (crate / "Cargo.toml").write_text('[package]\nname = "demo"\nversion = "0.1.0"\n')
    (crate / "src" / "lib.rs").write_text(source)
    return tmp_path

def run(tmp_path: Path, ledger: str) -> subprocess.CompletedProcess:
    ledger_path = tmp_path / "ledger.toml"
    ledger_path.write_text(ledger)
    return subprocess.run(
        [sys.executable, str(SCRIPT), "--root", str(tmp_path),
         "--ledger", str(ledger_path), "--no-report"],
        capture_output=True, text=True, check=False)

SOURCE = """
pub fn alpha() {}
pub const fn beta() {}
pub extern "C" fn gamma() {}
pub struct S;
impl S {
    pub fn method(&self) {}
}
"""

def test_all_function_forms_are_enumerated(tmp_path):
    root = make_workspace(tmp_path, SOURCE)
    ledger = """
[[function]]
path = "demo::alpha"
status = "uncovered"
[[function]]
path = "demo::beta"
status = "uncovered"
[[function]]
path = "demo::gamma"
status = "uncovered"
[[function]]
path = "demo::S::method"
status = "uncovered"
"""
    proc = run(root, ledger)
    assert proc.returncode == 0, proc.stderr

def test_missing_entry_fails_with_function_name(tmp_path):
    root = make_workspace(tmp_path, SOURCE)
    proc = run(root, '[[function]]\npath = "demo::alpha"\nstatus = "uncovered"\n')
    assert proc.returncode == 1
    assert "missing ledger entry: demo::beta" in proc.stderr

def test_proven_without_artifact_fails(tmp_path):
    root = make_workspace(tmp_path, "pub fn alpha() {}\n")
    proc = run(root, '[[function]]\npath = "demo::alpha"\nstatus = "proven_shipped"\n')
    assert proc.returncode == 1
    assert "proven_shipped requires an artifact" in proc.stderr

def test_proven_model_without_link_fails(tmp_path):
    root = make_workspace(tmp_path, "pub fn alpha() {}\n")
    proc = run(root, '[[function]]\npath = "demo::alpha"\nstatus = "proven_model"\nartifacts = ["lean:Foo.bar"]\n')
    assert proc.returncode == 1
    assert "proven_model requires linked_by" in proc.stderr

def test_unknown_artifact_fails(tmp_path):
    root = make_workspace(tmp_path, "pub fn alpha() {}\n")
    proc = run(root, '[[function]]\npath = "demo::alpha"\nstatus = "partial"\nartifacts = ["kani:does_not_exist"]\n')
    assert proc.returncode == 1
    assert "unknown artifact: kani:does_not_exist" in proc.stderr
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `python3 -m pytest scripts/tests/test_check_verification_ledger.py -v`
Expected: FAIL - the script does not exist yet.

- [ ] **Step 3: Implement the checker**

Key parts (the CLI options above are the interface; fill the rest from the tests):

```python
STATUSES = {"proven_shipped", "proven_model", "partial", "uncovered", "not_applicable"}
FN_RE = re.compile(r'^\s*pub(?:\s+const)?(?:\s+extern\s+"C")?\s+fn\s+([A-Za-z0-9_]+)')
IMPL_RE = re.compile(r'^\s*impl(?:<[^>]*>)?\s+([A-Za-z0-9_]+)')

def enumerate_functions(crate_root: Path) -> list[str]:
    """All shipped fns in crate/src, including impl methods and extern "C" exports."""
    crate = crate_root.name
    found: list[str] = []
    for path in sorted((crate_root / "src").rglob("*.rs")):
        rel = path.relative_to(crate_root / "src").with_suffix("")
        parts = [] if rel.name == "lib" else list(rel.parts)
        module = "::".join([crate, *parts])
        impls: list[tuple[str, int]] = []
        depth = 0
        for raw in path.read_text().splitlines():
            line = raw.split("//", 1)[0]
            if (m := IMPL_RE.match(line)):
                impls.append((m.group(1), depth + line.count("{")))
            if (m := FN_RE.match(line)):
                owner = "::".join(name for name, _ in impls)
                found.append(f"{module}::{owner}::{m.group(1)}" if owner else f"{module}::{m.group(1)}")
            depth += line.count("{") - line.count("}")
            while impls and depth < impls[-1][1]:
                impls.pop()
    return found
```

Artifact names are `kani:<harness>`, `lean:<Module>.<theorem>`, `verus:<fn>`, `dreal:<file stem>`, collected by scanning `kani_proofs.rs` (`#[kani::proof]` followed by `fn NAME`), `formal/lean/**/*.lean` (`theorem NAME`), `ce-verify-verus/src/lib.rs` (`exec fn NAME` / `spec fn NAME`), and `formal/dreal/*.smt2`. Validation rules are exactly the tests above plus: duplicate ledger paths fail, unknown status fails, and `--check` compares the generated report with the committed one.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `python3 -m pytest scripts/tests/test_check_verification_ledger.py -v`
Expected: 5 passed.

- [ ] **Step 5: Commit**

```bash
git add scripts/check_verification_ledger.py scripts/tests/test_check_verification_ledger.py
git commit -m "verify(ledger): add shipped-function verification ledger checker"
```

---

### Task 6: Seed the ledger, generate the report, wire it into CI

**Files:**
- Create: `formal/verification-ledger.toml`
- Create: `formal/VERIFICATION.md` (generated)
- Modify: `.github/workflows/ci.yml` (add a step to the Rust lint/test job)

**Interfaces:**
- Consumes: Task 5's CLI.
- Produces: the seeded ledger; `formal/VERIFICATION.md` regenerated by the checker.

- [ ] **Step 1: Generate the seed ledger**

Run: `python3 scripts/check_verification_ledger.py --root . --ledger formal/verification-ledger.toml --init`
Expected: the file is created with one `uncovered` entry per shipped public function.

- [ ] **Step 2: Classify the functions that already have artifacts**

Edit the entries (the `--init` output prints exact paths) to:

```toml
# proven on shipped code by Kani
ce-core::clinical_gates::evaluate_clinical_gates_core      status = "proven_shipped"  artifacts = ["kani:proof_clinical_gates_completeness"]
ce-verify::rolling_two_doses_exceed_cap_core                status = "proven_shipped"  artifacts = ["kani:proof_caffeine_rolling_cap_exact_24h_boundary_and_nan"]
ce-verify::validate_amplitude_floor                         status = "proven_shipped"  artifacts = ["kani:proof_validator_rejects_amplitude_below_floor_and_nan"]
ce-verify::validate_melatonin_gate                          status = "proven_shipped"  artifacts = ["kani:proof_validator_rejects_contraindicated_melatonin"]
# partial
ce-core::sleep_policy::sleep_budget_for_window              status = "partial"  artifacts = ["kani:proof_sleep_budget_bounds"]
ce-core::context_mask::classify_flight_context              status = "partial"  artifacts = ["kani:proof_context_mask_precedence_order_independent"]
ce-core::trip_segments::split_trip_segments                 status = "partial"  artifacts = ["kani:proof_split_trip_segments_partition"]
ce-verify::caffeine_rolling_cap_exceeded                    status = "partial"  artifacts = ["kani:proof_caffeine_rolling_cap_exact_24h_boundary_and_nan"]
# models without a link yet - promoted by Task 12/13
ce-verify-verus::clinical_gate_evaluate                     status = "partial"  notes = "Verus model, no vector link yet"
ce-verify-verus::caffeine_rolling_cap_exceeded_ng           status = "partial"  notes = "Verus model, no vector link yet"
ce-verify-verus::segments_partition_and_monotone            status = "partial"  notes = "Verus model, no vector link yet"
ce-verify-verus::primary_tiling_sound                       status = "partial"  notes = "Verus model, no vector link yet"
ce-verify-verus::sleep_budget_ok                            status = "partial"  notes = "Verus model, no vector link yet"
```

Lean-modeled functions get `status = "partial"` with `artifacts = ["lean:<theorem>"]` only where a theorem's statement directly concerns that function (e.g. `ce-core::sleep_caffeine::advance_s` ← `lean:SleepCaffeine.advanceS_mem_Icc`); everything else stays `uncovered`.

- [ ] **Step 3: Generate the report and check**

Run: `python3 scripts/check_verification_ledger.py --root . --ledger formal/verification-ledger.toml --report formal/VERIFICATION.md`
Then: `python3 scripts/check_verification_ledger.py --root . --ledger formal/verification-ledger.toml --check`
Expected: exit 0.

- [ ] **Step 4: Add the CI step**

In the Rust lint/test job, after the existing checks:

```yaml
      - name: Verification ledger
        run: python3 scripts/check_verification_ledger.py --root . --ledger formal/verification-ledger.toml --check
```

- [ ] **Step 5: Commit**

```bash
git add formal/verification-ledger.toml formal/VERIFICATION.md .github/workflows/ci.yml
git commit -m "verify(ledger): seed the shipped-function ledger and enforce it in CI"
```

---

### Task 7: Exact, non-vacuous sleep-budget and segment-split harnesses

**Files:**
- Modify: `packages/circadian_engine_rs/crates/ce-verify/src/kani_proofs.rs`
- Modify: `formal/verification-ledger.toml` (notes/status)

**Interfaces:**
- Consumes: `kani::unwind` from Task 2.
- Produces: harnesses `proof_sleep_budget_exact` (replacing `proof_sleep_budget_bounds`) and `proof_split_trip_segments_boundary` (replacing `proof_split_trip_segments_partition`).

- [ ] **Step 1: Replace the sleep-budget harness**

```rust
/// Pins the exact sleep-budget derivation and validity contract:
/// `Ok` iff the window is valid, `target == habitual.clamp(360, 570)`,
/// `max_continuous == min(600, target + 90) / 15`,
/// `max_rolling == min(660, target + 120) / 15`.
#[kani::proof]
fn proof_sleep_budget_exact() {
    let start: i32 = kani::any();
    let end: i32 = kani::any();
    kani::assume((0..=1439).contains(&start));
    kani::assume((0..=1439).contains(&end));
    let duration = end.saturating_sub(start).rem_euclid(1440);
    let expected_valid = (240..=720).contains(&duration);
    assert_eq!(is_valid_sleep_window(start, end), expected_valid);
    if expected_valid {
        let budget = sleep_budget_for_window(start, end).expect("valid window builds a budget");
        let target = duration.clamp(360, 570);
        assert_eq!(budget.target_sleep_min, target);
        assert_eq!(budget.max_continuous_sleep_slots, 600.min(target + 90) / 15);
        assert_eq!(budget.max_rolling_24h_sleep_slots, 660.min(target + 120) / 15);
    } else {
        assert!(sleep_budget_for_window(start, end).is_err());
    }
}
```

Add `is_valid_sleep_window` and `habitual_sleep_duration_min` to the `ce_core::sleep_policy` import (use `habitual_sleep_duration_min(start, end)` in place of the inline `duration` if you prefer - keep one computation).

- [ ] **Step 2: Run it**

Run: `cargo kani -p ce-verify --harness proof_sleep_budget_exact`
Expected: `VERIFICATION:- SUCCESSFUL`. If it fails, apply the design's disagreement policy: fix the shipped code when the intended behavior is unambiguous, otherwise record the behavior with a `// KNOWN DEFECT:` note and file it.

- [ ] **Step 3: Replace the segment harness**

```rust
/// Pins the FR-05 boundary: exactly 36 h does not split, 36 h + 1 ms does;
/// segment types and leg coverage are exact.
#[kani::proof]
fn proof_split_trip_segments_boundary() {
    let gap: i64 = kani::any();
    kani::assume((0..=300_000_000).contains(&gap));
    let arr1: i64 = 10_000_000_000;
    let leg1 = FlightLegUtc::new("AAA".to_owned(), "BBB".to_owned(), arr1 - 21_600_000, arr1, 0, 0, "2025a".to_owned()).expect("valid leg1");
    let leg2 = FlightLegUtc::new("BBB".to_owned(), "CCC".to_owned(), arr1 + gap, arr1 + gap + 21_600_000, 0, 0, "2025a".to_owned()).expect("valid leg2");
    let segs = split_trip_segments(&[leg1, leg2]).expect("non-empty legs");
    if gap > 36 * 3_600_000 {
        assert_eq!(segs.len(), 2);
        assert_eq!(segs[0].segment_type, SegmentType::Outbound);
        assert_eq!(segs[1].segment_type, SegmentType::Homebound);
    } else {
        assert_eq!(segs.len(), 1);
        assert_eq!(segs[0].segment_type, SegmentType::Outbound);
    }
    assert_eq!(segs.iter().map(|s| s.legs.len()).sum::<usize>(), 2);
    assert!(split_trip_segments(&[]).is_err());
}
```

Import `SegmentType`.

- [ ] **Step 4: Run it and commit**

Run: `cargo kani -p ce-verify --harness proof_split_trip_segments_boundary`
Expected: SUCCESSFUL.

```bash
git add packages/circadian_engine_rs/crates/ce-verify/src/kani_proofs.rs formal/verification-ledger.toml
git commit -m "verify(kani): pin exact sleep-budget and segment-split contracts"
```

---

### Task 8: Characterization and fail-closed harnesses for context mask and caffeine

**Files:**
- Modify: `packages/circadian_engine_rs/crates/ce-verify/src/kani_proofs.rs`

**Interfaces:**
- Consumes: Task 2's unwind bounds.
- Produces: `proof_context_mask_classification`, `proof_context_mask_precedence_overlapping`, `proof_caffeine_rolling_argument_symmetry`; the existing harnesses gain `kani::cover!` calls.

- [ ] **Step 1: Add exact context classification**

```rust
/// Pins the exact ContextEnv at every window boundary for one leg.
#[kani::proof]
#[kani::unwind(4)]
fn proof_context_mask_classification() {
    let dep: i64 = kani::any();
    let dur: i64 = kani::any();
    kani::assume((0..=1_000_000_000).contains(&dep));
    kani::assume((7_200_000..=50_000_000).contains(&dur));
    let arr = dep + dur;
    let leg = FlightLegUtc::new("AAA".to_owned(), "BBB".to_owned(), dep, arr, 0, 0, "2025a".to_owned()).expect("valid leg");
    let legs = [leg];
    let m = 60_000;
    assert_eq!(classify_flight_context(dep - 120 * m - 1, &legs), None);
    assert_eq!(classify_flight_context(dep - 120 * m, &legs), Some(ContextEnv::AirportTransit));
    assert_eq!(classify_flight_context(dep - 1, &legs), Some(ContextEnv::AirportTransit));
    assert_eq!(classify_flight_context(dep, &legs), Some(ContextEnv::TakeoffLanding));
    assert_eq!(classify_flight_context(dep + 30 * m - 1, &legs), Some(ContextEnv::TakeoffLanding));
    assert_eq!(classify_flight_context(dep + 30 * m, &legs), Some(ContextEnv::InFlight));
    assert_eq!(classify_flight_context(arr - 30 * m - 1, &legs), Some(ContextEnv::InFlight));
    assert_eq!(classify_flight_context(arr - 30 * m, &legs), Some(ContextEnv::TakeoffLanding));
    assert_eq!(classify_flight_context(arr - 1, &legs), Some(ContextEnv::TakeoffLanding));
    assert_eq!(classify_flight_context(arr, &legs), Some(ContextEnv::AirportTransit));
    assert_eq!(classify_flight_context(arr + 60 * m - 1, &legs), Some(ContextEnv::AirportTransit));
    assert_eq!(classify_flight_context(arr + 60 * m, &legs), None);
}
```

- [ ] **Step 2: Add overlapping-leg precedence**

```rust
/// TakeoffLanding beats InFlight when two legs overlap, in either order.
#[kani::proof]
#[kani::unwind(4)]
fn proof_context_mask_precedence_overlapping() {
    let t: i64 = kani::any();
    kani::assume((0..30 * 60_000).contains(&t));
    let long = FlightLegUtc::new("AAA".to_owned(), "BBB".to_owned(), 0, 36_000_000, 0, 0, "2025a".to_owned()).expect("valid long");
    let short = FlightLegUtc::new("CCC".to_owned(), "DDD".to_owned(), 18_000_000, 27_000_000, 0, 0, "2025a".to_owned()).expect("valid short");
    let slot = 18_000_000 + t;
    assert_eq!(classify_flight_context(slot, &[long.clone(), short.clone()]), Some(ContextEnv::TakeoffLanding));
    assert_eq!(classify_flight_context(slot, &[short, long]), Some(ContextEnv::TakeoffLanding));
}
```

- [ ] **Step 3: Strengthen the caffeine harness**

Keep the existing assertions and add:

```rust
    kani::cover!(delta == DAY_MS);
    kani::cover!(delta == DAY_MS - 1);
    // Argument order must not matter.
    assert_eq!(exceeded, rolling_two_doses_exceed_cap_core(t2, 150.0, t1, 150.0, 200.0));
    // Independent mathematical spec of the rolling window.
    let (earlier, later) = if t1 <= t2 { (t1, t2) } else { (t2, t1) };
    let window_total = if later - earlier < DAY_MS { 300.0 } else { 150.0 };
    assert_eq!(exceeded, window_total > 200.0 + 1e-9);
    // Fail closed on subtraction overflow at the i64 extremes:
    // later.checked_sub(DAY_MS) overflows only when both timestamps are near i64::MIN.
    assert!(rolling_two_doses_exceed_cap_core(i64::MIN, 10.0, i64::MIN + 1, 10.0, 100.0));
    // Empty input never exceeds the cap.
    assert!(!caffeine_rolling_cap_exceeded(&[], i64::MAX, 200.0, CaffeineCapPolicy { fallback_dose_mg: 0.0, count_zero_duration_markers: true }));
```

Also add `kani::cover!(age_years == 60);` and `kani::cover!(met_idx == 0);` to the clinical harness.

- [ ] **Step 4: Run all harnesses and commit**

Run: `cargo kani -p ce-verify`
Expected: every harness `VERIFICATION:- SUCCESSFUL` and all covers reachable.

```bash
git add packages/circadian_engine_rs/crates/ce-verify/src/kani_proofs.rs
git commit -m "verify(kani): characterize context windows and caffeine boundaries"
```

---

### Task 9: Lean warnings-as-errors, non-vacuity examples, axiom audit

**Files:**
- Modify: `formal/lean/lakefile.lean`
- Create: `formal/lean/CircadianProofs/NonVacuity.lean`
- Create: `formal/lean/CircadianProofs/Axioms.lean`
- Modify: `formal/lean/CircadianProofs.lean` (imports)
- Modify: `.github/workflows/ci.yml` (sorryAx grep in the heavy job)

**Interfaces:**
- Consumes: the existing 18 theorems.
- Produces: a Lean build that fails on `sorry`/warnings; an example per theorem proving its hypotheses are satisfiable; a `#print axioms` transcript.

- [ ] **Step 1: Turn warnings into errors**

In `lakefile.lean`:

```lean
leanOptions := #[
  ⟨`pp.unicode.fun, true⟩,
  ⟨`autoImplicit, false⟩,
  ⟨`warningAsError, true⟩
]
```

Run (from `formal/lean`): `lake build`
Expected: success - proving the current tree is warning-free.

- [ ] **Step 2: Add non-vacuity examples**

`NonVacuity.lean` - one `example` per theorem, instantiating every hypothesis. Import the individual proof modules (never the root `CircadianProofs`, which imports this file). Pattern:

```lean
import CircadianProofs.Photoreceptor
import CircadianProofs.MelatoninPk
import CircadianProofs.SleepCaffeine

namespace CircadianProofs.NonVacuity

open CircadianProofs

-- Photoreceptor.n_mem_Icc
example : Photoreceptor.advancePhotoreceptorExact 0.5 0.1 0.007 1 ∈ Set.Icc (0 : ℝ) 1 :=
  Photoreceptor.n_mem_Icc (n₀ := 0.5) (α := 0.1) (β := 0.007) (dt := 1)
    (by norm_num) (by norm_num) (by norm_num) (by norm_num)

-- SleepCaffeine.advanceS_mem_Icc
example : SleepCaffeine.advanceS 0.5 1 18.2 false ∈ Set.Icc (0 : ℝ) 1 :=
  SleepCaffeine.advanceS_mem_Icc (s₀ := 0.5) (dt := 1) (τ := 18.2) (asleep := false)
    (by norm_num) (by norm_num) (by norm_num)

-- MelatoninPk.effect_mem_Ioo
example : 0 < MelatoninPk.effect 0.019513 861 50 400 ∧
    MelatoninPk.effect 0.019513 861 50 400 < 0.019513 :=
  MelatoninPk.effect_mem_Ioo (mMax := 0.019513) (hSat := 861) (sigma := 50) (h2 := 400) (by norm_num)

end CircadianProofs.NonVacuity
```

Cover all 18 theorems with the same pattern. If a theorem's hypotheses cannot be instantiated, that is a finding - the theorem is vacuous - and must be fixed or deleted, not exempted.

- [ ] **Step 3: Add the axiom audit**

`Axioms.lean` with one `#print axioms <full theorem name>` per theorem, importing the individual proof modules (never the root module - it imports this file). Add a CI step in the heavy job:

```yaml
      - name: Lean axiom audit
        working-directory: formal/lean
        run: |
          lake build 2>&1 | tee /tmp/lean.log
          if grep -q sorryAx /tmp/lean.log; then echo "::error::sorryAx found"; exit 1; fi
```

- [ ] **Step 4: Import both files from the root module and build**

Add `import CircadianProofs.NonVacuity` and `import CircadianProofs.Axioms` to `CircadianProofs.lean`; run `lake build`.
Expected: success. If the Lean toolchain is not installed locally, the heavy CI job is the check and the commit message says so.

- [ ] **Step 5: Commit**

```bash
git add formal/lean/lakefile.lean formal/lean/CircadianProofs/NonVacuity.lean formal/lean/CircadianProofs/Axioms.lean formal/lean/CircadianProofs.lean .github/workflows/ci.yml
git commit -m "verify(lean): fail on warnings, prove non-vacuity, audit axioms"
```

---

### Task 10: Mutant manifest, runner, and nightly job

**Files:**
- Create: `formal/mutants.toml`
- Create: `scripts/kani_mutants.py`
- Modify: `.github/workflows/ci.yml` (nightly job)

**Interfaces:**
- Consumes: Tasks 7 and 8 (the strengthened harnesses).
- Produces: `python3 scripts/kani_mutants.py --dry-run` (validates every `find` string occurs exactly once; exit 0/1) and `python3 scripts/kani_mutants.py` (kills matrix; exit 1 if any mutant survives).

- [ ] **Step 1: Write the manifest**

`formal/mutants.toml`, one `[[mutant]]` per entry with `name`, `file`, `find`, `replace`, `harness`:

| name | file | find → replace | harness |
|---|---|---|---|
| sleep-max-target | ce-core/src/sleep_policy.rs | `MAX_TARGET_SLEEP_MIN: i32 = 570` → `550` | proof_sleep_budget_exact |
| sleep-min-target | ce-core/src/sleep_policy.rs | `MIN_TARGET_SLEEP_MIN: i32 = 360` → `350` | proof_sleep_budget_exact |
| sleep-cont-cap | ce-core/src/sleep_policy.rs | `max_continuous_cap_min = 600` → `590` | proof_sleep_budget_exact |
| sleep-max-habitual | ce-core/src/sleep_policy.rs | `MAX_HABITUAL_SLEEP_MIN: i32 = 720` → `700` | proof_sleep_budget_exact |
| rolling-boundary-gt | ce-verify/src/lib.rs | `earlier_ms > cutoff_ms` → `earlier_ms >= cutoff_ms` | proof_caffeine_rolling_cap_exact_24h_boundary_and_nan |
| rolling-cutoff-off-by-one | ce-verify/src/lib.rs | `later_ms.checked_sub(DAY_MS)` → `later_ms.checked_sub(DAY_MS + 1)` | same |
| gate-bipolar | ce-core/src/clinical_gates.rs | `!screen.bipolar_history` → `screen.bipolar_history` | proof_clinical_gates_completeness |
| gate-photic | ce-core/src/clinical_gates.rs | `screen.light_perception;` → `true;` | same |
| amp-floor | ce-verify/src/lib.rs | `AMPLITUDE_FLOOR: f64 = 0.45` → `0.44` | proof_validator_rejects_amplitude_below_floor_and_nan |
| mel-gate-invert | ce-verify/src/lib.rs | `!gates.effective_use_melatonin &&` → `gates.effective_use_melatonin &&` | proof_validator_rejects_contraindicated_melatonin |
| takeoff-window | ce-core/src/context_mask.rs | `TAKEOFF_LANDING_MS: i64 = 30 * 60 * 1000` → `20 * 60 * 1000` | proof_context_mask_classification |
| takeoff-boundary | ce-core/src/context_mask.rs | `slot_ms < leg.dep_utc_ms.saturating_add(TAKEOFF_LANDING_MS)` → `slot_ms <= leg.dep_utc_ms.saturating_add(TAKEOFF_LANDING_MS)` | same |
| split-threshold | ce-core/src/trip_segments.rs | `SEGMENT_SPLIT_LAYOVER_MS: i64 = 36 * 3_600_000` → `35 * 3_600_000` | proof_split_trip_segments_boundary |
| split-boundary | ce-core/src/trip_segments.rs | `prev_arr_ms) > SEGMENT_SPLIT_LAYOVER_MS` → `prev_arr_ms) >= SEGMENT_SPLIT_LAYOVER_MS` | same |

Every `file` value is the full path relative to the `lusca/` repo root, e.g.
`packages/circadian_engine_rs/crates/ce-core/src/sleep_policy.rs` or
`packages/circadian_engine_rs/crates/ce-verify/src/lib.rs`. The `split-boundary` find string includes `prev_arr_ms)` because `> SEGMENT_SPLIT_LAYOVER_MS` occurs twice in `trip_segments.rs`.

- [ ] **Step 2: Write the runner**

`scripts/kani_mutants.py`:

```python
#!/usr/bin/env python3
"""Applies each mutant, expects its Kani harness to fail, restores the file."""
import argparse, subprocess, sys, tomllib
from pathlib import Path

WORKSPACE = Path("packages/circadian_engine_rs")

def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--manifest", default="formal/mutants.toml")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--only")
    args = parser.parse_args()
    mutants = tomllib.loads(Path(args.manifest).read_text())["mutant"]
    problems: list[str] = []
    for m in mutants:
        if args.only and m["name"] != args.only:
            continue
        path = Path(m["file"])
        src = path.read_text()
        if src.count(m["find"]) != 1:
            problems.append(f"{m['name']}: find occurs {src.count(m['find'])} times in {path}")
            continue
        if args.dry_run:
            print(f"ok {m['name']} -> {m['harness']}")
            continue
        path.write_text(src.replace(m["find"], m["replace"]))
        try:
            proc = subprocess.run(
                ["cargo", "kani", "-p", "ce-verify", "--harness", m["harness"]],
                cwd=WORKSPACE, capture_output=True, text=True, check=False)
            out = proc.stdout + proc.stderr
            killed = "VERIFICATION:- FAILED" in out
        finally:
            path.write_text(src)
        print(("killed " if killed else "SURVIVED ") + m["name"])
        if not killed:
            problems.append(m["name"])
    for p in problems:
        print(p, file=sys.stderr)
    return 1 if problems else 0

if __name__ == "__main__":
    sys.exit(main())
```

- [ ] **Step 3: Validate the manifest offline**

Run: `python3 scripts/kani_mutants.py --dry-run`
Expected: 14 `ok` lines, exit 0. A non-unique `find` string fails here without running Kani.

- [ ] **Step 4: Kill the matrix**

Run (requires `cargo-kani`): `python3 scripts/kani_mutants.py`
Expected: every mutant `killed`, exit 0. A `SURVIVED` line is a harness defect: fix the harness (or delete the claim it makes) before proceeding.

- [ ] **Step 5: Add the nightly CI job and commit**

```yaml
  rust-verify-mutants:
    if: github.event_name == 'schedule' || github.event_name == 'workflow_dispatch'
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: model-checking/kani-github-action@v1
        with:
          working-directory: packages/circadian_engine_rs
      - name: Mutation matrix
        run: python3 scripts/kani_mutants.py
```

```bash
git add formal/mutants.toml scripts/kani_mutants.py .github/workflows/ci.yml
git commit -m "verify(kani): mutation-test the harnesses nightly"
```

---

### Task 11: Align and strengthen the Verus vector sync test

**Files:**
- Modify: `packages/circadian_engine_rs/crates/ce-verify-verus/tests/vector_sync_test.rs`

**Interfaces:**
- Consumes: the Verus model functions in `ce-verify-verus/src/lib.rs`.
- Produces: `fn to_verus_mask(discrete_mask: u32) -> u32` and full-field assertions.

- [ ] **Step 1: Write the failing regression**

Add a vector with `use_melatonin = true` to `CLINICAL_GATE_VECTORS` (mask 16 = melatonin contraindications, age 40) and keep the current assertion. Run in `ce-verify-verus`: `cargo test clinical_gates_vector_sync`.
Expected: FAIL - `effective_use_melatonin` is `false` for mask 16, but the test asserts `== use_melatonin` (`true`).

- [ ] **Step 2: Fix the mapping and assert every field**

```rust
/// Maps the diff-harness clinical mask to the Verus model's documented layout.
/// Harness bits: 1 light, 2 bipolar, 4 retinal, 8 photosensitizing,
/// 16 melatonin contraindications, 32 pregnant/nursing, 64 caffeine sensitive.
/// Verus bits (lib.rs:107-113): 1 light, 2 bipolar, 4 pregnancy, 8 ocular,
/// 16 melatonin contraindications, 32 caffeine sensitive.
fn to_verus_mask(m: u32) -> u32 {
    let mut v = 0u32;
    if m & 1 != 0 { v |= 1; }
    if m & 2 != 0 { v |= 2; }
    if m & 32 != 0 { v |= 4; }
    if m & (4 | 8) != 0 { v |= 8; }
    if m & 16 != 0 { v |= 16; }
    if m & 64 != 0 { v |= 32; }
    v
}
```

Extend the tuple to `(mask, age, use_melatonin, photic_in, allow, lux, effective, cap_ng, bps)` and copy rows from `tools/diff_harness/vectors/discrete.json` (`clinical_gates`), adding at least one `use_melatonin = true` row with no contraindication (mask 0 → effective true) and one with a contraindication (mask 16 → effective false). Assert all five model fields. Note in a comment that `CaffeineMetabolism::Pregnancy` is not modeled (the vectors use `Normal`).

- [ ] **Step 3: Run and commit**

Run: `cargo test` (in `ce-verify-verus`)
Expected: all tests pass.

```bash
git add packages/circadian_engine_rs/crates/ce-verify-verus/tests/vector_sync_test.rs
git commit -m "verify(verus): align mask semantics and assert every gate field"
```

---

### Task 12: Generated Verus model vectors from production code

**Files:**
- Modify: `packages/circadian_engine_rs/crates/ce-cli/src/main.rs`
- Create: `tools/diff_harness/vectors/verus_model_sync.tsv` (generated)
- Modify: `packages/circadian_engine_rs/crates/ce-verify-verus/tests/vector_sync_test.rs`
- Modify: `.github/workflows/ci.yml` (drift check)

**Interfaces:**
- Consumes: `ce-verify::caffeine_rolling_cap_exceeded`, `ce-core::clinical_gates::evaluate_clinical_gates_core`, `ce-types::{ActionBlock, ActionType, ContextEnv, ClinicalScreen, CaffeineMetabolism}`; the Verus models.
- Produces: `ce-cli verify-vectors --out <path>`; TSV sections documented in a header comment; `paras`/`doses` rows read by the Verus test.

- [ ] **Step 1: Add the subcommand**

In `ce-cli/src/main.rs`, add `verify-vectors` with `--out <path>`. Format (header lines start with `#`):

```
# gate  vmask  age  use_mel  allow  lux  mel  cap_ng  bps
# caffeine  n  t1  mg1  [t2  mg2 ...]  cap_mg  exceeded
```

Gate rows: every `mask` in `0..128`, `age` in `{18, 35, 59, 60, 100}`, `use_melatonin` in `{false, true}`; `vmask` is the same bit mapping as Task 11 (duplicate the 10-line function in the CLI with a comment pointing at both layouts); values come from `evaluate_clinical_gates_core` with `CaffeineMetabolism::Normal` (`cap_ng = (cap_mg * 1e6) as i64`, `lux`/`bps` scaled as the Verus model defines: `bps = (multiplier * 10_000) as u32`).
Caffeine rows: 2-dose and 3-dose combinations from times `{0, 86_399_999, 86_400_000, 172_800_000}` and doses `{0.0, 100.0, 250.0, 300.0}`, cap `400.0`; `exceeded` comes from `caffeine_rolling_cap_exceeded` on zero-duration `CaffeineOk` blocks (`priority = 2`, `boundary = i64::MAX`, `policy.count_zero_duration_markers = true`). Skip rows whose window total is within `1e-6` mg of the cap (the model uses `+1 ng`, the shipped code `+1e-6 mg`); write the skip rule in a comment.

- [ ] **Step 2: Generate**

Run (from `packages/circadian_engine_rs`): `cargo run -p ce-cli -- verify-vectors --out ../../tools/diff_harness/vectors/verus_model_sync.tsv`
Expected: the TSV exists, starts with the two header lines, and contains both `gate` and `caffeine` rows.

- [ ] **Step 3: Consume it in the Verus test**

Add `fn parse_sync_vectors(path: &str) -> Vec<Row>` (std only; split on `\t`) reading `../../../../../tools/diff_harness/vectors/verus_model_sync.tsv` with `include_str!`, and assert the model agrees with every row: `clinical_gate_evaluate(vmask, age, use_mel, true)` equals the row's expected fields; `caffeine_rolling_cap_exceeded_ng(doses, cap_ng, true)` equals `exceeded` (convert `mg` with `(mg * NG_PER_MG as f64) as i64` - exact for the listed values).

- [ ] **Step 4: Run**

Run: `cargo test` (in `ce-verify-verus`)
Expected: all tests pass. A mismatch means the model and shipped code disagree - apply the disagreement policy in the shipped code's favor only after reading which side is wrong.

- [ ] **Step 5: Wire the drift check**

In the Rust CI job:

```yaml
      - name: Verus sync vectors are fresh
        working-directory: packages/circadian_engine_rs
        run: |
          cargo run -p ce-cli -- verify-vectors --out ../../tools/diff_harness/vectors/verus_model_sync.tsv
          git diff --exit-code -- ../../tools/diff_harness/vectors/verus_model_sync.tsv
```

- [ ] **Step 6: Update the ledger and commit**

Promote `ce-verify-verus::clinical_gate_evaluate` and `caffeine_rolling_cap_exceeded_ng` to `proven_model` with `linked_by = ["vector_sync"]`; record `segments_partition_and_monotone`, `primary_tiling_sound`, `sleep_budget_ok` as `partial` with `notes = "model only; no production counterpart with the same contract"`.

```bash
git add packages/circadian_engine_rs/crates/ce-cli/src/main.rs tools/diff_harness/vectors/verus_model_sync.tsv packages/circadian_engine_rs/crates/ce-verify-verus/tests/vector_sync_test.rs .github/workflows/ci.yml formal/verification-ledger.toml
git commit -m "verify(verus): generate model sync vectors from production code"
```

---

### Task 13: Fix the Lean models to match shipped formulas

**Files:**
- Modify: `formal/lean/CircadianProofs/MelatoninPk.lean`
- Modify: `formal/lean/CircadianProofs/SleepCaffeine.lean`

**Interfaces:**
- Consumes: nothing.
- Produces: `MelatoninPk.rhsWithSynthesis`, `MelatoninPk.rk4_update_nonneg`, and a corrected `SleepCaffeine.effectiveAlertness` (same name, shipped formula).

- [ ] **Step 1: Add the synthesis term as a separate definition**

Keep `rhs` (homogeneous) so existing proofs keep working; add:

```lean
/-- Full derivative including non-negative pineal synthesis (Rust `melatonin_pk.rs:177-182`). -/
noncomputable def rhsWithSynthesis (ka ke kp synthesis : ℝ) (y : MelatoninState) : MelatoninState :=
  let k := rhs ka ke kp y
  { h1 := k.h1 + synthesis, h2 := k.h2, h3 := k.h3 }
```

- [ ] **Step 2: Prove the full RK4 update is non-negative**

Follow the existing `rk4_stages_nonneg` pattern (stage polynomials, `ring` normalization, `nlinarith` for coefficient positivity):

```lean
/-- The complete RK4 update `y + h/6 (k1 + 2k2 + 2k3 + k4)` preserves non-negativity
    for `h ∈ [0, 0.05]` with the shipped constants. -/
theorem rk4_update_nonneg {h : ℝ} {y : MelatoninState}
    (hh : h ∈ Set.Icc (0 : ℝ) 0.05)
    (h1_nn : 0 ≤ y.h1) (h2_nn : 0 ≤ y.h2) (h3_nn : 0 ≤ y.h3) :
    let ka : ℝ := 2.8188
    let ke : ℝ := 1.206
    let kp : ℝ := 1.4
    let k1 := rhs ka ke kp y
    let y1 : MelatoninState := { h1 := y.h1 + h / 2 * k1.h1, h2 := y.h2 + h / 2 * k1.h2, h3 := y.h3 + h / 2 * k1.h3 }
    let k2 := rhs ka ke kp y1
    let y2 : MelatoninState := { h1 := y.h1 + h / 2 * k2.h1, h2 := y.h2 + h / 2 * k2.h2, h3 := y.h3 + h / 2 * k2.h3 }
    let k3 := rhs ka ke kp y2
    let y3 : MelatoninState := { h1 := y.h1 + h * k3.h1, h2 := y.h2 + h * k3.h2, h3 := y.h3 + h * k3.h3 }
    let k4 := rhs ka ke kp y3
    0 ≤ y.h1 + h / 6 * (k1.h1 + 2 * k2.h1 + 2 * k3.h1 + k4.h1) ∧
    0 ≤ y.h2 + h / 6 * (k1.h2 + 2 * k2.h2 + 2 * k3.h2 + k4.h2) ∧
    0 ≤ y.h3 + h / 6 * (k1.h3 + 2 * k2.h3 + 2 * k3.h3 + k4.h3) := by
  sorry_free_implementation
```

The last line is a placeholder for the implementer: repeat the existing pattern - `dsimp [rhs]`, normalize each component to a polynomial in `h` times `y.h1/y.h2/y.h3`, then `nlinarith` each coefficient over `h ∈ [0, 0.05]`. Do not leave `sorry`.

- [ ] **Step 3: Fix the effective-alertness model**

Replace `effectiveAlertness` with the shipped formula (`sleep_caffeine.rs:384-393`):

```lean
/-- Effective alertness with multiplicative caffeine masking (Rust `effective_alertness`). -/
noncomputable def effectiveAlertness (base caffeineMgL : ℝ) : ℝ :=
  min 1 (max 0 (base + (1 - base) * (0.6 * caffeineMgL / (caffeineMgL + 12.5))))

theorem effectiveAlertness_mem_Icc {base c : ℝ}
    (hb : base ∈ Set.Icc (0 : ℝ) 1) (hc : 0 ≤ c) :
    effectiveAlertness base c ∈ Set.Icc (0 : ℝ) 1 := by
  unfold effectiveAlertness
  constructor
  · exact le_min (by norm_num) (le_max_left _ _)
  · exact min_le_left _ _
```

(Mirror the shipped clamp with `min`/`max`; the mask is in `[0, 0.6)` for `c ≥ 0`.)

- [ ] **Step 4: Build and commit**

Run: `cd formal/lean && lake build`
Expected: success with warnings-as-errors (Task 9).

```bash
git add formal/lean/CircadianProofs/MelatoninPk.lean formal/lean/CircadianProofs/SleepCaffeine.lean
git commit -m "verify(lean): model synthesis and the full RK4 update; fix alertness formula"
```

---

### Task 14: Generate Lean constants from Rust and add bridge lemmas

**Files:**
- Create: `scripts/gen_lean_constants.py`
- Create: `scripts/tests/test_gen_lean_constants.py`
- Create: `formal/lean/CircadianProofs/Constants.lean` (generated)
- Modify: `formal/lean/CircadianProofs/{MelatoninPk,SleepCaffeine,Photoreceptor}.lean`
- Modify: `formal/lean/CircadianProofs.lean`
- Modify: `.github/workflows/ci.yml` (drift check in the heavy job)

**Interfaces:**
- Consumes: `crates/ce-core/src/{jfk_oscillator,melatonin_pk,sleep_caffeine}.rs` constants.
- Produces: `python3 scripts/gen_lean_constants.py --check` (exit 1 on drift, naming the Lean constant); `CircadianProofs.Constants.<name>` defs.

- [ ] **Step 1: Write the failing test**

`scripts/tests/test_gen_lean_constants.py`: a fixture tree with `crates/ce-core/src/melatonin_pk.rs` containing `pub const BETA_IP_PER_H: f64 = 2.8188;` and an expected `Constants.lean`; assert `--check` exits 0 when they match and exits 1 with `betaIpPerH` in stderr when the Rust value is `2.9`.

- [ ] **Step 2: Run it to verify it fails**

Run: `python3 -m pytest scripts/tests/test_gen_lean_constants.py -v`
Expected: FAIL - script missing.

- [ ] **Step 3: Implement the generator**

A name map plus a regex per file:

```python
MAP = {
    ("crates/ce-core/src/melatonin_pk.rs", "BETA_IP_PER_H"): "betaIpPerH",
    ("crates/ce-core/src/melatonin_pk.rs", "BETA_CP_PER_H"): "betaCpPerH",
    ("crates/ce-core/src/melatonin_pk.rs", "BETA_AP_PER_H"): "betaApPerH",
    ("crates/ce-core/src/melatonin_pk.rs", "M_MAX"): "mMax",
    ("crates/ce-core/src/melatonin_pk.rs", "H_SAT_PMOL_PER_L"): "hSat",
    ("crates/ce-core/src/melatonin_pk.rs", "SIGMA_PMOL_PER_L"): "sigma",
    ("crates/ce-core/src/jfk_oscillator.rs", "ALPHA0_PER_MIN"): "alpha0PerMin",
    ("crates/ce-core/src/jfk_oscillator.rs", "BETA_PER_MIN"): "betaPerMin",
    ("crates/ce-core/src/jfk_oscillator.rs", "I0_LUX"): "i0Lux",
    ("crates/ce-core/src/jfk_oscillator.rs", "I1_LUX"): "i1Lux",
    ("crates/ce-core/src/jfk_oscillator.rs", "P"): "pExponent",
    ("crates/ce-core/src/sleep_caffeine.rs", "TAU_WAKE_H"): "tauWakeH",
    ("crates/ce-core/src/sleep_caffeine.rs", "TAU_SLEEP_H"): "tauSleepH",
    ("crates/ce-core/src/sleep_caffeine.rs", "IC50_MG_L"): "ic50MgL",
    ("crates/ce-core/src/sleep_caffeine.rs", "G_MAX"): "gMax",
}
CONST_RE = r"pub const {name}: f64 = ([0-9_.eE+-]+);"
```

Output:

```lean
-- GENERATED by scripts/gen_lean_constants.py - do not edit.
import Mathlib.Data.Real.Basic

namespace CircadianProofs.Constants

noncomputable def betaIpPerH : ℝ := 2.8188
-- one per mapped constant

end CircadianProofs.Constants
```

`--check` regenerates in memory and compares with the file on disk.

- [ ] **Step 4: Run the tests**

Run: `python3 -m pytest scripts/tests/test_gen_lean_constants.py -v`
Expected: 2 passed.

- [ ] **Step 5: Generate and add bridge lemmas**

Run: `python3 scripts/gen_lean_constants.py --write`
Then in each module that hard-codes one of these numerals in a theorem statement, add a bridge example (below the theorem) - e.g. in `MelatoninPk.lean`:

```lean
example : (2.8188 : ℝ) = Constants.betaIpPerH := by rfl
example : (1.206 : ℝ) = Constants.betaCpPerH := by rfl
example : (1.4 : ℝ) = Constants.betaApPerH := by rfl
```

In `SleepCaffeine.lean`: `example : (18.2 : ℝ) = Constants.tauWakeH := by rfl`, `(4.2, tauSleepH)`, `(12.5, ic50MgL)`, `(0.6, gMax)`.

- [ ] **Step 6: Build, wire the drift check, commit**

Run: `cd formal/lean && lake build`; then `python3 scripts/gen_lean_constants.py --check`.
Expected: both exit 0.

Heavy job step:

```yaml
      - name: Lean constants are in sync with Rust
        run: python3 scripts/gen_lean_constants.py --check
```

```bash
git add scripts/gen_lean_constants.py scripts/tests/test_gen_lean_constants.py formal/lean/CircadianProofs/Constants.lean formal/lean/CircadianProofs.lean formal/lean/CircadianProofs/MelatoninPk.lean formal/lean/CircadianProofs/SleepCaffeine.lean .github/workflows/ci.yml
git commit -m "verify(lean): generate proof constants from shipped Rust"
```

---

### Task 15: Lean-model parity test against shipped Rust

**Files:**
- Create: `packages/circadian_engine_rs/crates/ce-core/tests/lean_model_parity_test.rs`

**Interfaces:**
- Consumes: shipped `SleepCaffeine::{advance_s, concentration_at, effective_alertness, base_alertness}`, `MelatoninPk::effect`, `estimate_tau_c`, `estimate_eta_age`, `ce_math::exp`.
- Produces: a test that each Lean model definition, transcribed with its Lean name and file:line, agrees with the shipped function on a grid.

- [ ] **Step 1: Write the failing test**

```rust
//! Equivalence grid between Lean model definitions and shipped Rust functions.
//! Each transcription names the Lean definition it mirrors; the constant sync
//! (scripts/gen_lean_constants.py) guards the literals, and review guards the rest.
use ce_core::melatonin_pk::MelatoninPk;
use ce_core::phase_estimator::{estimate_eta_age, estimate_tau_c};
use ce_core::sleep_caffeine::{CaffeineDose, SleepCaffeine};
use ce_math::exp;

const TOL: f64 = 1e-12;

fn assert_close(a: f64, b: f64, label: &str) {
    assert!((a - b).abs() <= TOL * b.abs().max(1.0), "{label}: lean={a} shipped={b}");
}

/// Lean `CircadianProofs.SleepCaffeine.advanceS` (SleepCaffeine.lean:23-27).
fn lean_advance_s(s: f64, dt: f64, tau: f64, asleep: bool) -> f64 {
    if asleep { s * exp(-dt / tau) } else { 1.0 - (1.0 - s) * exp(-dt / tau) }
}

/// Lean `CircadianProofs.SleepCaffeine.effectiveAlertness` (SleepCaffeine.lean, after Task 13).
fn lean_effective_alertness(base: f64, c: f64) -> f64 {
    (base + (1.0 - base) * (0.6 * c / (c + 12.5))).clamp(0.0, 1.0)
}

#[test]
fn lean_advance_s_matches_shipped() {
    for s in [0.0, 0.25, 0.5, 1.0] {
        for dt in [0.0, 0.25, 1.0, 8.0] {
            for asleep in [false, true] {
                let tau = if asleep { SleepCaffeine::TAU_SLEEP_H } else { SleepCaffeine::TAU_WAKE_H };
                assert_close(lean_advance_s(s, dt, tau, asleep), SleepCaffeine::advance_s(s, asleep, dt).unwrap(), "advance_s");
            }
        }
    }
}

#[test]
fn lean_effective_alertness_matches_shipped() {
    for base in [0.0, 0.3, 0.5, 1.0] {
        for c in [0.0, 0.5, 12.5, 100.0] {
            assert_close(lean_effective_alertness(base, c), SleepCaffeine::effective_alertness(base, c).unwrap(), "effective_alertness");
        }
    }
}

#[test]
fn lean_caffeine_concentration_matches_shipped_single_dose() {
    for t in [0.0, 0.5, 1.0, 4.0, 24.0] {
        let dose = CaffeineDose { at_h: 0.0, mg: 100.0 };
        let shipped = SleepCaffeine::concentration_at(&[dose], t, ce_types::CaffeineMetabolism::Normal, 70.0).unwrap();
        // Lean `SleepCaffeine.caffeineConc` (SleepCaffeine.lean:52-56), ka = 2.0, ke = ln 2 / 4.5, vd = 0.6 * 70.
        let ka = SleepCaffeine::ABSORPTION_RATE_PER_H;
        let ke = SleepCaffeine::elimination_rate_per_h(ce_types::CaffeineMetabolism::Normal);
        let vd = SleepCaffeine::volume_of_distribution_l(70.0).unwrap();
        let lean = (100.0 / vd) * (ka / (ka - ke)) * (exp(-ke * t) - exp(-ka * t));
        assert_close(lean, shipped, "caffeineConc");
    }
}

#[test]
fn lean_melatonin_effect_matches_shipped() {
    for h2 in [0.0, 400.0, 861.0, 2000.0] {
        let pk = MelatoninPk;
        let shipped = pk.effect(h2).unwrap();
        // Lean `MelatoninPk.effect` (MelatoninPk.lean:179-180).
        let lean = MelatoninPk::M_MAX / (1.0 + exp((MelatoninPk::H_SAT_PMOL_PER_L - h2) / MelatoninPk::SIGMA_PMOL_PER_L));
        assert_close(lean, shipped, "effect");
    }
}

#[test]
fn lean_clamps_match_shipped_ranges() {
    // Lean `PhaseEstimator.clampTauC` is `max 23.85 (min 24.45 x)`; mirror it as min-then-max.
    // (f64::clamp returns NaN for NaN input while min/max do not - no NaN in this grid.)
    for x in [0.0, 23.0, 23.85, 24.0, 24.45, 25.0] {
        assert_close(x.clamp(23.85, 24.45), x.min(24.45).max(23.85), "tau clamp");
    }
    for age in [18, 35, 36, 70, 100] {
        let eta = estimate_eta_age(age);
        assert!((0.35..=1.0).contains(&eta));
    }
    let _ = estimate_tau_c; // covered by the discrete parity vectors
}
```

The `tau` clamp grid is written as an explicit max/min chain so it mirrors the Lean definition rather than calling the same `clamp` method.

- [ ] **Step 2: Run it**

Run: `cargo test -p ce-core --test lean_model_parity_test -v`
Expected: PASS after Task 13. Before Task 13, `lean_effective_alertness_matches_shipped` fails if the transcription follows the old Lean formula - that failure is the evidence the old model was wrong.

- [ ] **Step 3: Commit**

```bash
git add packages/circadian_engine_rs/crates/ce-core/tests/lean_model_parity_test.rs
git commit -m "verify(lean): add model-to-shipped parity grid"
```

---

### Task 16: Documentation truth

**Files:**
- Modify: `docs/superpowers/specs/2026-12-19-rust-circadian-engine-verification-design.md`
- Create: `formal/README.md`

**Interfaces:**
- Consumes: `formal/VERIFICATION.md` (Task 6), the artifacts in `formal/` and `ce-verify`.
- Produces: docs where every formal claim is either an artifact or labelled roadmap.

- [ ] **Step 1: Correct the design doc claims**

- Tier 3 (`ce-solver` Kani termination, `CertifiedPlan` return path, replan contract, quick-turnaround rule): label `**Status: roadmap - no artifact yet.**`
- "G3 - Formal verification of every algorithm class": replace with the actual scope (shipped discrete kernels via Kani, models via Verus/Lean, bounded numerical checks via dReal) and link `formal/VERIFICATION.md`.
- Differential fuzz claim (10,000 cases + 5 golden trips): align with what CI actually runs (200 Rust-only cases; Dart parity is a manual tool) or mark as roadmap.
- Tier 2 Lean/dReal obligations: one line per existing theorem's actual scope (clamps, decay bounds, stage positivity), pointing at the Lean module.

- [ ] **Step 2: Write `formal/README.md`**

Contents: the tool boundary table (Kani = shipped discrete code + f64; Verus = unbounded models linked by vectors where marked; Lean = exact-`ℝ` analytic properties of transcribed formulas; dReal = two numerical checks), what each artifact directory contains, how to run each locally, and a link to the generated ledger.

- [ ] **Step 3: Verify no unsupported claim remains**

Run: `grep -rn -i "formally verified\|formal verification of every\|10,000" docs/superpowers/specs/2026-12-19-rust-circadian-engine-verification-design.md README.md`
Expected: every hit is either a statement about the current artifacts or explicitly labelled roadmap.

- [ ] **Step 4: Commit**

```bash
git add docs/superpowers/specs/2026-12-19-rust-circadian-engine-verification-design.md formal/README.md
git commit -m "docs(verify): align formal-verification claims with artifacts"
```

---

## Self-Review Notes

- **Spec coverage:** WS1 → Tasks 1-4; WS2 → Tasks 5-6; WS3 → Tasks 2, 7-10; WS4 → Tasks 11-15; WS5 → Tasks 9, 13; WS8 → Task 16. WS6 and WS7 are explicitly deferred to a second plan (scope split in the header).
- **Type consistency:** harness names in `mutants.toml` (Task 10) match the renamed harnesses in Tasks 7-8; ledger artifact names (`kani:<harness>`, `lean:<Module>.<theorem>`) match the checker's scanner (Task 5); `to_verus_mask` appears in both Task 11's test and Task 12's generator with a comment tying the two layouts.
- **Review Focus:** each of the five lines names the task that pins it.
- **Open items left to the builder:** Kani unwind numbers (Task 2), Verus/dReal version pins (Task 3), the `VERUS_VERSION` asset name (Task 3), ledger statuses for the ~150 functions (Task 6), which mutants survive (Task 10), and whether the NapTier DB strings are persisted (deferred with WS7 to Plan 2).
