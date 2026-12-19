"""Synthetic unit tests for cli-anything-jetlag-manager core logic."""

from __future__ import annotations

import json
import math
from pathlib import Path

import pytest

from cli_anything.jetlag_manager.core.gates import _check_cyclomatic_cap, _run_optional_gate, run_rust_quality_checks
from cli_anything.jetlag_manager.core.verify import _check_output_markers
from cli_anything.jetlag_manager.core.golden import canonical_sha256, diff_plans, normalize_canonical
from cli_anything.jetlag_manager.core.session import (
    add_note,
    create_session,
    load_session,
    record_run,
    redo,
    session_summary,
    set_backend,
    undo,
)


def test_canonical_sha256_sorts_keys_and_normalizes_negative_zero() -> None:
    a = {"b": 1, "a": -0.0, "nested": {"z": 2.0, "y": 3}}
    b = {"nested": {"y": 3, "z": 2.0}, "a": 0.0, "b": 1}
    assert canonical_sha256(a) == canonical_sha256(b)
    assert normalize_canonical(-0.0) == 0.0


@pytest.mark.parametrize("bad", [math.nan, math.inf, -math.inf])
def test_canonical_sha256_rejects_non_finite_floats(bad: float) -> None:
    with pytest.raises(ValueError, match="Non-finite"):
        canonical_sha256({"x": bad})


def test_diff_plans_reports_discrete_and_float_diffs() -> None:
    base = {
        "strategy": "SHIFT_DELAY",
        "blocks": [
            {
                "type": "NEUTRAL",
                "startUtcMs": 1000,
                "endUtcMs": 2000,
                "priority": 1,
                "contextEnv": "GROUND_DAY",
                "guidanceCode": "neutral",
                "targetLuxMin": 5,
                "targetLuxMax": 250,
                "doseMgMin": None,
                "doseMgMax": None,
            }
        ],
        "checkpoints": [
            {
                "timestampUtcMs": 1000,
                "predictedCbtminMs": 9000,
                "x": 0.5,
                "xc": -0.5,
                "n": 0.1,
                "s": 0.3,
                "caffeineMgL": 0.0,
                "melatoninH1": 0.0,
                "melatoninH2": 0.0,
                "melatoninH3": 0.0,
            }
        ],
    }
    identical = json.loads(json.dumps(base))
    report = diff_plans(base, identical)
    assert report["ok"] is True
    assert report["exact_sha256_match"] is True

    within_tol = json.loads(json.dumps(base))
    within_tol["checkpoints"][0]["x"] = 0.5 + 5e-10
    report_tol = diff_plans(base, within_tol, float_tol=1e-9)
    assert report_tol["ok"] is True
    assert report_tol["exact_sha256_match"] is False

    bad = json.loads(json.dumps(base))
    bad["blocks"][0]["endUtcMs"] = 2900
    bad["checkpoints"][0]["x"] = 0.5 + 1e-6
    report_bad = diff_plans(base, bad, float_tol=1e-9)
    assert report_bad["ok"] is False
    assert report_bad["first_discrete_diff"]["location"] == "blocks[0].endUtcMs"
    assert report_bad["first_float_diff"]["location"] == "checkpoints[0].x"


def test_session_lifecycle_dry_run_undo_redo(tmp_path: Path) -> None:
    path = tmp_path / "session.json"

    preview = create_session(path, name="dry", backend="dart", dry_run=True)
    assert not path.exists()
    assert preview["name"] == "dry"

    created = create_session(path, name="real", backend="dart")
    assert path.exists()
    assert session_summary(created)["run_count"] == 0

    dry_switch = set_backend(path, "rust", dry_run=True)
    assert dry_switch["backend"] == "rust"
    assert load_session(path)["backend"] == "dart"

    switched = set_backend(path, "both")
    assert switched["backend"] == "both"
    recorded = record_run(path, kind="golden.diff", ok=True, summary={"diffs": 0})
    assert len(recorded["runs"]) == 1
    noted = add_note(path, "verified parity")
    assert len(noted["notes"]) == 1

    after_undo_1 = undo(path)
    assert len(after_undo_1["notes"]) == 0
    after_undo_2 = undo(path)
    assert len(after_undo_2["runs"]) == 0
    after_undo_3 = undo(path)
    assert after_undo_3["backend"] == "dart"

    with pytest.raises(ValueError, match="Nothing to undo"):
        undo(path)

    after_redo = redo(path)
    assert after_redo["backend"] == "both"


def test_run_rust_quality_checks_reports_missing_workspace(tmp_path: Path) -> None:
    res = run_rust_quality_checks(tmp_path)
    assert res["ok"] is False
    assert res["available"] is False
    assert "Cargo.toml" in res["reason"]


def test_check_cyclomatic_cap_flags_violations(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    import subprocess

    sample = json.dumps(
        {
            "name": "crates/ce-core/src/sample.rs",
            "kind": "unit",
            "spaces": [
                {"name": "ok_fn", "kind": "function", "metrics": {"cyclomatic": {"sum": 10}}},
                {"name": "too_complex", "kind": "function", "metrics": {"cyclomatic": {"sum": 12}}},
            ],
        },
        indent=2,
    )

    def fake_run(cmd: list[str], **kwargs: object) -> subprocess.CompletedProcess[str]:
        out_idx = cmd.index("-o") + 1
        out_dir = Path(cmd[out_idx])
        (out_dir / "sample.rs.json").write_text(sample, encoding="utf-8")
        return subprocess.CompletedProcess(args=cmd, returncode=0, stdout="", stderr="")

    monkeypatch.setattr(subprocess, "run", fake_run)
    src_dir = tmp_path / "crates" / "ce-core" / "src"
    src_dir.mkdir(parents=True)
    res = _check_cyclomatic_cap("rust-code-analysis-cli", [src_dir], {}, max_cc=10)
    assert res["ok"] is False
    assert res["parsed_units"] == 1
    assert len(res["violations"]) == 1
    assert res["violations"][0]["name"] == "too_complex"
    assert res["violations"][0]["cyclomatic"] == 12


def test_optional_gate_fails_closed_when_missing() -> None:
    res, ok = _run_optional_gate(
        name="cyclomatic",
        available=False,
        reason="rust-code-analysis-cli missing",
        runner=lambda: {"ok": True},
        allow_missing=False,
    )
    assert ok is False
    assert res["ok"] is False
    assert res["available"] is False


def test_verify_output_markers_catch_silent_failures() -> None:
    assert _check_output_markers("kani", "VERIFICATION:- SUCCESSFUL", "")[0] is True
    assert _check_output_markers("kani", "no summary", "")[0] is False
    assert _check_output_markers("verus", "5 verified, 0 errors", "")[0] is True
    assert _check_output_markers("verus", "5 verified, 0 errors\nadmit()", "")[0] is False
    assert _check_output_markers("lean", "", "declaration uses 'sorry'")[0] is False
    assert _check_output_markers("dreal", "unsat", "")[0] is True
    assert _check_output_markers("dreal", "delta-sat", "")[0] is False

