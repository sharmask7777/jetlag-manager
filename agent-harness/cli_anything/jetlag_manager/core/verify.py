"""Formal verification and differential-fuzz orchestration for jetlag-manager."""

from __future__ import annotations

import subprocess
from pathlib import Path
from typing import Any

from cli_anything.jetlag_manager.core.repo import build_env, probe_tool

VERIFY_TARGETS = ("kani", "verus", "lean", "dreal", "diff-fuzz")


def _dreal_runner_available(env: dict[str, str]) -> bool:
    return any(probe_tool(t, env) is not None for t in ("dreal", "docker", "podman"))


def _check_output_markers(target: str, stdout: str, stderr: str) -> tuple[bool, str | None]:
    combined = f"{stdout}\n{stderr}"
    if target == "kani" and "VERIFICATION:- SUCCESSFUL" not in combined:
        return False, "missing 'VERIFICATION:- SUCCESSFUL' marker"
    if target == "verus" and "0 errors" not in combined:
        return False, "missing '0 errors' marker"
    if target == "verus" and "admit(" in combined:
        return False, "output contains admit()"
    if target == "lean" and "declaration uses 'sorry'" in combined:
        return False, "Lean output contains 'sorry'"
    if target == "dreal" and "unsat" not in combined.lower():
        return False, "dReal output missing 'unsat' marker"
    return True, None


def verification_status(repo_root: Path) -> dict[str, Any]:
    """Report readiness of every verification tier (tool + workspace artifact)."""
    env = build_env()
    ws = repo_root / "packages" / "circadian_engine_rs"
    checks = {
        "kani": {
            "tool_installed": probe_tool("cargo-kani", env) is not None,
            "artifact_present": (ws / "crates" / "ce-verify" / "src" / "kani_proofs.rs").is_file(),
        },
        "verus": {
            "tool_installed": probe_tool("verus", env) is not None,
            "artifact_present": (ws / "crates" / "ce-verify-verus" / "src" / "lib.rs").is_file(),
        },
        "lean": {
            "tool_installed": probe_tool("lake", env) is not None,
            "artifact_present": (repo_root / "formal" / "lean" / "lakefile.lean").is_file(),
        },
        "dreal": {
            "tool_installed": _dreal_runner_available(env),
            "artifact_present": (repo_root / "formal" / "dreal" / "run_dreal.sh").is_file(),
        },
        "diff-fuzz": {
            "tool_installed": probe_tool("python3", env) is not None,
            "artifact_present": (repo_root / "tools" / "diff_harness" / "diff_fuzz.py").is_file(),
        },
    }
    for info in checks.values():
        info["ready"] = bool(info["tool_installed"] and info["artifact_present"])
    return {"targets": checks}


def _resolve_target_command(repo_root: Path, target: str, env: dict[str, str]) -> tuple[list[str], Path] | tuple[None, str]:
    ws = repo_root / "packages" / "circadian_engine_rs"
    if target == "kani":
        if not probe_tool("cargo-kani", env):
            return None, "`cargo-kani` not installed"
        if not (ws / "crates" / "ce-verify" / "src" / "kani_proofs.rs").is_file():
            return None, "kani_proofs.rs not created yet"
        toolchain_file = ws / "KANI_TOOLCHAIN"
        if toolchain_file.is_file():
            tc = toolchain_file.read_text(encoding="utf-8").strip()
            if tc:
                return ["cargo", f"+{tc}", "kani", "-p", "ce-verify"], ws
        return ["cargo", "kani", "-p", "ce-verify"], ws
    if target == "verus":
        verus_crate = ws / "crates" / "ce-verify-verus"
        if not probe_tool("verus", env):
            return None, "`verus` not installed"
        if not (verus_crate / "src" / "lib.rs").is_file():
            return None, "ce-verify-verus/src/lib.rs not created yet"
        return ["verus", "--crate-type=lib", "src/lib.rs"], verus_crate
    if target == "lean":
        lean_dir = repo_root / "formal" / "lean"
        if not probe_tool("lake", env):
            return None, "`lake` not installed"
        if not (lean_dir / "lakefile.lean").is_file():
            return None, "formal/lean/lakefile.lean not created yet"
        return ["lake", "build"], lean_dir
    if target == "dreal":
        script = repo_root / "formal" / "dreal" / "run_dreal.sh"
        if not _dreal_runner_available(env):
            return None, "`dreal`, `docker`, or `podman` not installed"
        if not script.is_file():
            return None, "formal/dreal/run_dreal.sh not created yet"
        return ["bash", str(script)], repo_root / "formal" / "dreal"
    if target == "diff-fuzz":
        script = repo_root / "tools" / "diff_harness" / "diff_fuzz.py"
        py = probe_tool("python3", env)
        if not py:
            return None, "`python3` not installed"
        if not script.is_file():
            return None, "tools/diff_harness/diff_fuzz.py not created yet"
        return [py, str(script)], repo_root
    raise ValueError(f"Unknown verification target {target!r}; expected one of {VERIFY_TARGETS}")


def run_verify_target(repo_root: Path, target: str, *, timeout_s: int = 900) -> dict[str, Any]:
    """Run one formal verification or differential-fuzz target cleanly."""
    env = build_env()
    cmd_or_none, cwd_or_reason = _resolve_target_command(repo_root, target, env)
    if cmd_or_none is None:
        return {"target": target, "ok": False, "ready": False, "reason": cwd_or_reason}
    proc = subprocess.run(
        cmd_or_none,
        cwd=cwd_or_reason,
        env=env,
        capture_output=True,
        text=True,
        timeout=timeout_s,
        check=False,
    )
    marker_ok, marker_reason = (True, None) if proc.returncode != 0 else _check_output_markers(target, proc.stdout, proc.stderr)
    ok = proc.returncode == 0 and marker_ok
    result: dict[str, Any] = {
        "target": target,
        "ready": True,
        "ok": ok,
        "exit_code": proc.returncode,
        "stdout_tail": "\n".join(proc.stdout.splitlines()[-40:]),
        "stderr_tail": "\n".join(proc.stderr.splitlines()[-40:]),
    }
    if marker_reason:
        result["reason"] = marker_reason
    return result
