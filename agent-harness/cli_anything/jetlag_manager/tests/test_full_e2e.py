"""End-to-end tests against the real jetlag-manager repository and installed CLI."""

from __future__ import annotations

import json
import shutil
import subprocess
from pathlib import Path

import pytest

from cli_anything.jetlag_manager.core.repo import find_repo_root


def _cli_cmd() -> list[str]:
    exe = shutil.which("cli-anything-jetlag-manager")
    if exe:
        return [exe]
    return ["python3", "-m", "cli_anything.jetlag_manager.jetlag_manager_cli"]


def _run_json(*args: str, cwd: Path | None = None) -> tuple[int, dict]:
    proc = subprocess.run(
        [*_cli_cmd(), "--json", *args],
        cwd=cwd or find_repo_root(),
        capture_output=True,
        text=True,
        check=False,
    )
    payload = json.loads(proc.stdout)
    return proc.returncode, payload


def test_repo_status_real() -> None:
    rc, data = _run_json("repo", "status")
    assert rc == 0
    assert data["ok"] is True
    assert data["paths"]["dart_engine_cli"] is True
    assert data["paths"]["golden_fixtures_dir"] is True


def test_golden_list_inspect_hash_and_self_diff() -> None:
    root = find_repo_root()
    rc, listed = _run_json("golden", "list")
    assert rc == 0
    assert listed["count"] == 5
    names = {item["name"] for item in listed["fixtures"]}
    assert "blr_sfo_advance" in names
    assert "lhr_jfk_delay" in names

    rc, info = _run_json("golden", "inspect", "lhr_jfk_delay")
    assert rc == 0
    assert info["strategy"] == "SHIFT_DELAY"
    assert info["amplitude_floor_ok"] is True

    fixture_path = str(root / "packages" / "circadian_engine" / "test" / "fixtures" / "lhr_jfk_delay.json")
    rc, hashed = _run_json("golden", "hash", fixture_path)
    assert rc == 0
    assert hashed["sha256"] == info["sha256"]

    rc, diffed = _run_json("golden", "diff", fixture_path, fixture_path)
    assert rc == 0
    assert diffed["ok"] is True
    assert diffed["exact_sha256_match"] is True


def test_verify_status_reports_all_five_targets() -> None:
    rc, data = _run_json("verify", "status")
    assert rc == 0
    assert set(data["targets"]) == {"kani", "verus", "lean", "dreal", "diff-fuzz"}


def test_session_workflow_via_subprocess(tmp_path: Path) -> None:
    root = find_repo_root()
    sess = str(tmp_path / "inner-loop.json")
    fixture_path = str(root / "packages" / "circadian_engine" / "test" / "fixtures" / "blr_sfo_advance.json")

    rc, created = _run_json("session", "new", "--name", "e2e", "--out", sess)
    assert rc == 0 and created["ok"] is True

    rc, _ = _run_json("--session", sess, "golden", "diff", fixture_path, fixture_path)
    assert rc == 0

    rc, status = _run_json("--session", sess, "session", "status")
    assert rc == 0
    assert status["session"]["run_count"] == 1
    assert status["session"]["passed_runs"] == 1

    rc, undone = _run_json("--session", sess, "session", "undo")
    assert rc == 0
    assert undone["session"]["run_count"] == 0


@pytest.mark.skipif(not Path.home().joinpath("flutter/bin/dart").is_file(), reason="dart not installed")
def test_engine_golden_dart_backend_smoke() -> None:
    rc, data = _run_json("engine", "golden", "--backend", "dart")
    assert rc == 0
    assert data["ok"] is True
    assert data["summary"]["validator_ok"] is True
