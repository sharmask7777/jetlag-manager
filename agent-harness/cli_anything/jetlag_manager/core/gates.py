"""Repository gatekeeper wrapping existing scripts and future Rust quality gates."""

from __future__ import annotations

import json
import subprocess
import tempfile
from pathlib import Path
from typing import Any

from cli_anything.jetlag_manager.core.repo import build_env, probe_tool

GATE_SCRIPTS = {
    "check": "scripts/check.sh",
    "packages": "scripts/package_gate.sh",
    "complexity": "scripts/complexity.sh",
    "gate-tests": "scripts/tests/package_gate_test.sh",
}

WORKSPACE_RUST_CRATES = ("ce-types", "ce-math", "ce-core", "ce-verify", "ce-solver", "ce-ffi", "ce-cli")


def run_gate(repo_root: Path, gate_name: str, *, timeout_s: int = 600) -> dict[str, Any]:
    """Run a repository quality gate script and return structured status."""
    if gate_name not in GATE_SCRIPTS:
        raise ValueError(f"Unknown gate {gate_name!r}; expected one of {tuple(GATE_SCRIPTS)}")
    script = repo_root / GATE_SCRIPTS[gate_name]
    if not script.is_file():
        return {"gate": gate_name, "ok": False, "reason": f"Missing script: {script}"}
    proc = subprocess.run(
        ["bash", str(script)],
        cwd=repo_root,
        env=build_env(),
        capture_output=True,
        text=True,
        timeout=timeout_s,
        check=False,
    )
    return {
        "gate": gate_name,
        "script": GATE_SCRIPTS[gate_name],
        "exit_code": proc.returncode,
        "ok": proc.returncode == 0,
        "stdout_tail": "\n".join(proc.stdout.splitlines()[-40:]),
        "stderr_tail": "\n".join(proc.stderr.splitlines()[-40:]),
    }


def _run_step(name: str, cmd: list[str], *, cwd: Path, env: dict[str, str]) -> dict[str, Any]:
    proc = subprocess.run(cmd, cwd=cwd, env=env, capture_output=True, text=True, check=False)
    return {
        "step": name,
        "ok": proc.returncode == 0,
        "exit_code": proc.returncode,
        "stderr_tail": "\n".join(proc.stderr.splitlines()[-25:]),
    }


def _workspace_src_dirs(ws: Path) -> list[Path]:
    """Return `src/` directories for main workspace crates only (excludes ce-verify-verus)."""
    return [ws / "crates" / name / "src" for name in WORKSPACE_RUST_CRATES if (ws / "crates" / name / "src").is_dir()]


def _collect_cyclomatic_violations(
    node: dict[str, Any],
    file_name: str,
    max_cc: int,
    violations: list[dict[str, Any]],
) -> None:
    cc = node.get("metrics", {}).get("cyclomatic", {}).get("sum")
    if node.get("kind") == "function" and isinstance(cc, (int, float)) and cc > max_cc:
        violations.append({"file": file_name, "name": node.get("name"), "cyclomatic": cc})
    for child in node.get("spaces", []):
        _collect_cyclomatic_violations(child, file_name, max_cc, violations)


def _check_cyclomatic_cap(
    rca_bin: str,
    src_dirs: list[Path],
    env: dict[str, str],
    *,
    max_cc: int = 10,
) -> dict[str, Any]:
    if not src_dirs:
        return {"step": "cyclomatic", "ok": False, "reason": "no workspace crate src/ directories found"}
    violations: list[dict[str, Any]] = []
    parsed_units = 0
    with tempfile.TemporaryDirectory(prefix="jetlag-rca-") as out_dir:
        out_path = Path(out_dir)
        cmd = [rca_bin, "-m", "-O", "json", "-o", str(out_path)]
        for src in src_dirs:
            cmd.extend(["-p", str(src)])
        proc = subprocess.run(
            cmd,
            cwd=src_dirs[0].parents[2],
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )
        if proc.returncode != 0:
            return {
                "step": "cyclomatic",
                "ok": False,
                "exit_code": proc.returncode,
                "stderr_tail": "\n".join(proc.stderr.splitlines()[-25:]),
            }
        json_files = sorted(out_path.rglob("*.json"))
        for jf in json_files:
            try:
                parsed = json.loads(jf.read_text(encoding="utf-8"))
            except (OSError, json.JSONDecodeError) as exc:
                return {"step": "cyclomatic", "ok": False, "reason": f"failed to parse {jf.name}: {exc}"}
            if isinstance(parsed, dict):
                parsed_units += 1
                _collect_cyclomatic_violations(parsed, str(parsed.get("name", jf.name)), max_cc, violations)
    if parsed_units == 0:
        return {"step": "cyclomatic", "ok": False, "reason": "rust-code-analysis-cli produced 0 JSON metric files"}
    return {
        "step": "cyclomatic",
        "ok": len(violations) == 0,
        "parsed_units": parsed_units,
        "max_allowed": max_cc,
        "violations": violations[:25],
    }


def _run_optional_gate(
    *,
    name: str,
    available: bool,
    reason: str,
    runner: Any,
    allow_missing: bool,
) -> tuple[dict[str, Any], bool]:
    if not available:
        return (
            {"step": name, "ok": allow_missing, "available": False, "reason": reason},
            allow_missing,
        )
    res = runner()
    return res, bool(res["ok"])


def run_rust_quality_checks(repo_root: Path, *, allow_missing: bool = False) -> dict[str, Any]:
    """Run Rust fmt, clippy, rustdoc, tests, llvm-cov, deny, and cyclomatic checks."""
    ws = repo_root / "packages" / "circadian_engine_rs"
    if not (ws / "Cargo.toml").is_file():
        return {
            "ok": False,
            "available": False,
            "reason": "packages/circadian_engine_rs/Cargo.toml not created yet.",
        }
    env = build_env()
    cargo = probe_tool("cargo", env)
    if not cargo:
        return {"ok": False, "available": False, "reason": "`cargo` not found on PATH."}
    steps = [
        ("fmt", [cargo, "fmt", "--check"]),
        ("clippy", [cargo, "clippy", "--workspace", "--all-targets", "--", "-D", "warnings"]),
        ("test", [cargo, "test", "--workspace"]),
    ]
    results: list[dict[str, Any]] = []
    all_ok = True
    for name, cmd in steps:
        res = _run_step(name, cmd, cwd=ws, env=env)
        all_ok = all_ok and bool(res["ok"])
        results.append(res)
    doc_env = env.copy()
    doc_env["RUSTDOCFLAGS"] = "-D warnings"
    doc_res = _run_step("rustdoc", [cargo, "doc", "--no-deps", "--workspace"], cwd=ws, env=doc_env)
    all_ok = all_ok and bool(doc_res["ok"])
    results.append(doc_res)

    cov_res, cov_ok = _run_optional_gate(
        name="coverage",
        available=probe_tool("cargo-llvm-cov", env) is not None,
        reason="cargo-llvm-cov not installed",
        runner=lambda: _run_step(
            "coverage",
            [cargo, "llvm-cov", "--workspace", "--fail-under-lines", "95"],
            cwd=ws,
            env=env,
        ),
        allow_missing=allow_missing,
    )
    all_ok = all_ok and cov_ok
    results.append(cov_res)

    deny_res, deny_ok = _run_optional_gate(
        name="deny",
        available=(probe_tool("cargo-deny", env) is not None) and (ws / "deny.toml").is_file(),
        reason="cargo-deny or deny.toml missing",
        runner=lambda: _run_step("deny", [cargo, "deny", "check"], cwd=ws, env=env),
        allow_missing=allow_missing,
    )
    all_ok = all_ok and deny_ok
    results.append(deny_res)

    rca_bin = probe_tool("rust-code-analysis-cli", env)
    src_dirs = _workspace_src_dirs(ws)
    cc_res, cc_ok = _run_optional_gate(
        name="cyclomatic",
        available=(rca_bin is not None) and bool(src_dirs),
        reason="rust-code-analysis-cli or workspace crate src/ dirs missing",
        runner=lambda: _check_cyclomatic_cap(rca_bin or "", src_dirs, env),
        allow_missing=allow_missing,
    )
    all_ok = all_ok and cc_ok
    results.append(cc_res)
    return {"ok": all_ok, "available": True, "steps": results}
