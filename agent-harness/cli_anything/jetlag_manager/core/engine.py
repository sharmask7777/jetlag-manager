"""Direct backend runner for the Dart engine CLI and Rust `ce-cli`."""

from __future__ import annotations

import json
import subprocess
from pathlib import Path
from typing import Any

from cli_anything.jetlag_manager.core.repo import build_env, probe_tool


def _parse_last_json_line(stdout: str) -> dict[str, Any] | None:
    for line in reversed(stdout.splitlines()):
        stripped = line.strip()
        if stripped.startswith("{") and stripped.endswith("}"):
            try:
                parsed = json.loads(stripped)
            except json.JSONDecodeError:
                continue
            if isinstance(parsed, dict):
                return parsed
    return None


def _run_cmd(cmd: list[str], *, cwd: Path, timeout_s: int = 180) -> dict[str, Any]:
    proc = subprocess.run(
        cmd,
        cwd=cwd,
        env=build_env(),
        capture_output=True,
        text=True,
        timeout=timeout_s,
        check=False,
    )
    return {
        "command": cmd,
        "exit_code": proc.returncode,
        "ok": proc.returncode == 0,
        "summary": _parse_last_json_line(proc.stdout),
        "stdout": proc.stdout,
        "stderr": proc.stderr,
    }


def _dart_command(repo_root: Path, subargs: list[str]) -> list[str]:
    env = build_env()
    dart = probe_tool("dart", env)
    if not dart:
        raise RuntimeError("`dart` executable not found on PATH (checked ~/flutter/bin).")
    return [dart, "run", str(repo_root / "tool" / "jetlag_engine_cli.dart"), *subargs]


def _rust_command(repo_root: Path, subargs: list[str]) -> list[str]:
    ws = repo_root / "packages" / "circadian_engine_rs"
    release_bin = ws / "target" / "release" / "ce-cli"
    if release_bin.is_file():
        return [str(release_bin), *subargs]
    env = build_env()
    cargo = probe_tool("cargo", env)
    if not cargo or not (ws / "Cargo.toml").is_file():
        raise RuntimeError(
            "Rust `ce-cli` not available yet (expected packages/circadian_engine_rs/target/release/ce-cli "
            "or a Cargo workspace)."
        )
    return [cargo, "run", "--release", "-p", "ce-cli", "--manifest-path", str(ws / "Cargo.toml"), "--", *subargs]


def run_engine_command(
    repo_root: Path,
    subargs: list[str],
    *,
    backend: str = "dart",
    timeout_s: int = 180,
) -> dict[str, Any]:
    """Execute `golden`, `latency`, or `scenario <name>` on the selected backend."""
    if backend == "dart":
        result = _run_cmd(_dart_command(repo_root, subargs), cwd=repo_root, timeout_s=timeout_s)
        return {"backend": "dart", **result}
    if backend == "rust":
        result = _run_cmd(_rust_command(repo_root, subargs), cwd=repo_root, timeout_s=timeout_s)
        return {"backend": "rust", **result}
    if backend == "both":
        dart_res = _run_cmd(_dart_command(repo_root, subargs), cwd=repo_root, timeout_s=timeout_s)
        rust_res = _run_cmd(_rust_command(repo_root, subargs), cwd=repo_root, timeout_s=timeout_s)
        return {
            "backend": "both",
            "ok": dart_res["ok"] and rust_res["ok"],
            "dart": dart_res,
            "rust": rust_res,
        }
    raise ValueError(f"Unsupported backend {backend!r}; expected 'dart', 'rust', or 'both'.")
