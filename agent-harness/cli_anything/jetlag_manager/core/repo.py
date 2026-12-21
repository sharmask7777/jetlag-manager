"""Repository discovery and toolchain probing for jetlag-manager."""

from __future__ import annotations

import os
import shutil
from pathlib import Path
from typing import Any

KNOWN_TOOLS = (
    "dart",
    "flutter",
    "rustc",
    "cargo",
    "cargo-llvm-cov",
    "cargo-deny",
    "cbindgen",
    "cargo-kani",
    "verus",
    "rust-code-analysis-cli",
    "lean",
    "lake",
    "dreal",
    "z3",
    "cvc5",
    "python3",
    "pytest",
)


def find_repo_root(start: Path | None = None) -> Path:
    """Walk upward from *start* (or cwd) to locate the jetlag-manager repo root."""
    candidate = (start or Path.cwd()).resolve()
    for path in (candidate, *candidate.parents):
        if (path / "pubspec.yaml").is_file() and (path / "tool" / "jetlag_engine_cli.dart").is_file():
            return path
    raise FileNotFoundError(
        f"Could not locate jetlag-manager repo root from {candidate} "
        "(expected pubspec.yaml and tool/jetlag_engine_cli.dart)."
    )


def build_env() -> dict[str, str]:
    """Return process env augmented with standard Flutter/Cargo bin dirs."""
    env = os.environ.copy()
    home = Path.home()
    extra_bins = [
        str(home / "flutter" / "bin"),
        str(home / ".cargo" / "bin"),
        str(home / ".elan" / "bin"),
    ]
    existing = env.get("PATH", "")
    parts = [p for p in extra_bins if Path(p).is_dir()]
    env["PATH"] = os.pathsep.join([*parts, existing]) if parts else existing
    return env


def probe_tool(name: str, env: dict[str, str] | None = None) -> str | None:
    """Return resolved executable path for *name*, or None if missing."""
    search_path = (env or build_env()).get("PATH")
    return shutil.which(name, path=search_path)


def toolchain_status(repo_root: Path) -> dict[str, Any]:
    """Inspect available binaries and key project directories."""
    env = build_env()
    tools = {name: probe_tool(name, env) for name in KNOWN_TOOLS}
    rust_workspace = repo_root / "packages" / "circadian_engine_rs"
    ce_cli_bin = rust_workspace / "target" / "release" / "ce-cli"
    fixtures_dir = repo_root / "packages" / "circadian_engine" / "test" / "fixtures"
    return {
        "repo_root": str(repo_root),
        "tools": {k: {"installed": v is not None, "path": v} for k, v in tools.items()},
        "paths": {
            "dart_engine_cli": (repo_root / "tool" / "jetlag_engine_cli.dart").is_file(),
            "golden_fixtures_dir": fixtures_dir.is_dir(),
            "rust_workspace": rust_workspace.is_dir(),
            "rust_ce_cli_release": ce_cli_bin.is_file(),
            "dart_ref_oracle": (repo_root / "tools" / "diff_harness" / "dart_ref").is_dir(),
            "formal_lean": (repo_root / "formal" / "lean" / "lakefile.lean").is_file(),
            "formal_dreal": (repo_root / "formal" / "dreal").is_dir(),
            "verus_crate": (rust_workspace / "crates" / "ce-verify-verus").is_dir(),
        },
    }
