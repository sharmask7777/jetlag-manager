# `cli-anything-jetlag-manager` Test Plan & Results

Durable agent-native inner-loop test suite for `jetlag-manager` (HKUDS CLI-Anything methodology).

## 1. Test Layers

| Layer | File | Scope |
|---|---|---|
| Synthetic Unit Tests | `tests/test_core.py` | Canonical SHA-256 (key sorting, `-0.0` → `+0.0`, `NaN`/`±Infinity` rejection), plan diff reporting (discrete + float tolerance), locked session lifecycle (`--dry-run`, `undo`/`redo`), and Rust quality gate helpers (`cyclomatic <= 10` JSON parser + missing-workspace behavior). |
| E2E / Subprocess Tests | `tests/test_full_e2e.py` | Invokes installed `cli-anything-jetlag-manager` binary from `PATH` with `--json` against the real repo: `repo status`, `golden list/inspect/hash/diff` across all 5 frozen fixtures, `verify status` (all 5 targets), stateful `--session` workflow, and live `engine golden --backend dart` smoke test. |

## 2. How to Run

```bash
python3 -m pytest agent-harness/cli_anything/jetlag_manager/tests -v
which cli-anything-jetlag-manager
cli-anything-jetlag-manager --json repo status
```

## 3. Baseline Golden SHA-256 Anchors (Frozen Apple-`libm` Dart Fixtures)

Measured via `cli-anything-jetlag-manager --json golden list` on `2026-12-19`:

| Fixture | Strategy | Blocks | Checkpoints | Canonical SHA-256 |
|---|---|---:|---:|---|
| `blr_lhr_jfk_multi_leg` | `SHIFT_DELAY` | 121 | 257 | `ca0890fc44e59501e45e066fa85a83c5f0d173da08e9e2805ea5f9aa7db04125` |
| `blr_sfo_advance` | `SHIFT_ADVANCE` | 115 | 256 | `6097445f1f3ccb8c846fbae4634d79148640259177a3d3cfa13defadb9afeaf5` |
| `lhr_jfk_delay` | `SHIFT_DELAY` | 118 | 248 | `c9a34dc5d8c40792857e02693c4e9bd29c9388464ad1c5436bdbb152538bfad2` |
| `lhr_jfk_dst_spring_forward` | `SHIFT_DELAY` | 115 | 248 | `4297d983e7ba6618be5d87f28470e8254714133091a749e8d94e565cd493b622` |
| `lhr_sfo_quick_turnaround_anchor` | `QUICK_TURNAROUND_ANCHOR` | 123 | 288 | `5598877883e7aeaa4033d88890958bcbdb192eb2553cfe158f9916c0698767e9` |

## 4. Recorded Test Run

- **Binary on PATH:** `/opt/homebrew/Caskroom/miniconda/base/bin/cli-anything-jetlag-manager`
- **Result:** `15 passed in 1.82s` (`python3 -m pytest agent-harness/cli_anything/jetlag_manager/tests -v`, macOS Darwin, Python 3.12.2, including fail-closed missing-tool gates, `-o` JSON `cyclomatic <= 10` parser, container-ready `dreal` & output-marker checks, and live `engine golden --backend dart`).
