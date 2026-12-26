#!/usr/bin/env python3
"""Check the shipped-function verification ledger.

Every shipped public function in ``packages/circadian_engine_rs/crates/*/src``
must appear exactly once in the ledger, and every formal artifact it references
must exist in the workspace.

Usage::

    python3 scripts/check_verification_ledger.py --root . --ledger formal/verification-ledger.toml
    python3 scripts/check_verification_ledger.py --root . --ledger formal/verification-ledger.toml --report formal/VERIFICATION.md
    python3 scripts/check_verification_ledger.py --root . --ledger formal/verification-ledger.toml --check
    python3 scripts/check_verification_ledger.py --root . --ledger formal/verification-ledger.toml --init

``--report`` writes the generated Markdown report (default: ``VERIFICATION.md``
next to the ledger). ``--check`` compares the generated report against that
committed file instead of writing it. ``--init`` seeds a fresh ledger with one
``uncovered`` entry per shipped public function. ``--no-report`` validates only.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
import tomllib
from collections.abc import Iterable
from pathlib import Path

STATUSES = {"proven_shipped", "proven_model", "partial", "uncovered", "not_applicable"}
STATUS_ORDER = ["proven_shipped", "proven_model", "partial", "uncovered", "not_applicable"]
PROVEN = {"proven_shipped", "proven_model"}

CRATES = Path("packages/circadian_engine_rs/crates")
KANI_PROOFS = CRATES / "ce-verify" / "src" / "kani_proofs.rs"
VERUS_LIB = CRATES / "ce-verify-verus" / "src" / "lib.rs"
LEAN_ROOT = Path("formal/lean")
DREAL_ROOT = Path("formal/dreal")

FN_RE = re.compile(r'^\s*pub(?:\s+(?:const|async|unsafe))*(?:\s+extern\s+"C")?\s+fn\s+([A-Za-z0-9_]+)')
IMPL_RE = re.compile(r'^\s*impl(?:<[^>]*>)?\s+([A-Za-z0-9_]+)')
KANI_ATTR_RE = re.compile(r'^#\[kani::proof\]')
KANI_FN_RE = re.compile(r'\bfn\s+([A-Za-z0-9_]+)')
LEAN_THEOREM_RE = re.compile(r"^\s*(?:private\s+|protected\s+)?theorem\s+([A-Za-z0-9_']+)")
VERUS_FN_RE = re.compile(r"\b(?:exec|spec)\s+fn\s+([A-Za-z0-9_]+)")


def enumerate_functions(crate_root: Path) -> list[str]:
    """All shipped fns in crate/src, including impl methods and extern "C" exports."""
    crate = crate_root.name
    found: list[str] = []
    for path in sorted((crate_root / "src").rglob("*.rs")):
        rel = path.relative_to(crate_root / "src").with_suffix("")
        parts = [] if rel.name == "lib" else list(rel.parts)
        module = "::".join([crate, *parts])
        impls: list[tuple[str, int]] = []
        pending_impls: list[str] = []
        depth = 0
        for raw in path.read_text().splitlines():
            line = raw.split("//", 1)[0]
            if (m := IMPL_RE.match(line)):
                pending_impls.append(m.group(1))
            if pending_impls and "{" in line:
                # A header may wrap (`impl S` then `{`): open it only once the
                # brace that starts its body arrives, so it cannot leak onto
                # functions after the block.
                opens = line.count("{")
                impls.extend((name, depth + opens) for name in pending_impls)
                pending_impls.clear()
            if (m := FN_RE.match(line)):
                owner = "::".join(name for name, _ in impls)
                found.append(f"{module}::{owner}::{m.group(1)}" if owner else f"{module}::{m.group(1)}")
            depth += line.count("{") - line.count("}")
            while impls and depth < impls[-1][1]:
                impls.pop()
    return found


def enumerate_crate_roots(workspace: Path) -> list[Path]:
    """Every Rust crate directory that ships source."""
    crates = workspace / CRATES
    if not crates.is_dir():
        return []
    return sorted(
        path
        for path in crates.iterdir()
        if (path / "Cargo.toml").is_file() and (path / "src").is_dir()
    )


def _kani_artifacts(source: Path) -> set[str]:
    found: set[str] = set()
    pending = False
    for raw in source.read_text(encoding="utf-8").splitlines():
        line = raw.split("//", 1)[0].strip()
        if KANI_ATTR_RE.match(line):
            pending = True
        elif pending:
            if (m := KANI_FN_RE.search(line)):
                found.add(f"kani:{m.group(1)}")
                pending = False
            elif line and not line.startswith("#["):
                pending = False
    return found


def _lean_artifacts(lean_root: Path) -> set[str]:
    # The module is the path below the Lean root (`CircadianProofs/Foo.lean`
    # is `CircadianProofs.Foo`), as Lean resolves it - not the bare file stem,
    # which would collide across directories.
    found: set[str] = set()
    for path in sorted(lean_root.rglob("*.lean")):
        if ".lake" in path.parts:
            # Lake's build dir vendors all of Mathlib on a built machine; its
            # theorem names must not count as known artifacts.
            continue
        module = ".".join(path.relative_to(lean_root).with_suffix("").parts)
        for raw in path.read_text(encoding="utf-8").splitlines():
            line = raw.split("--", 1)[0]
            if (m := LEAN_THEOREM_RE.match(line)):
                found.add(f"lean:{module}.{m.group(1)}")
    return found


def _verus_artifacts(source: Path) -> set[str]:
    found: set[str] = set()
    for raw in source.read_text(encoding="utf-8").splitlines():
        line = raw.split("//", 1)[0]
        if (m := VERUS_FN_RE.search(line)):
            found.add(f"verus:{m.group(1)}")
    return found


def enumerate_artifacts(workspace: Path) -> set[str]:
    """Every formal artifact a ledger entry may reference, as `<kind>:<name>`."""
    artifacts: set[str] = set()
    kani_source = workspace / KANI_PROOFS
    if kani_source.is_file():
        artifacts |= _kani_artifacts(kani_source)
    verus_source = workspace / VERUS_LIB
    if verus_source.is_file():
        artifacts |= _verus_artifacts(verus_source)
    lean_root = workspace / LEAN_ROOT
    if lean_root.is_dir():
        artifacts |= _lean_artifacts(lean_root)
    dreal_root = workspace / DREAL_ROOT
    if dreal_root.is_dir():
        for path in sorted(dreal_root.glob("*.smt2")):
            artifacts.add(f"dreal:{path.stem}")
    return artifacts


def _enumerated_functions(workspace: Path) -> list[str]:
    functions: list[str] = []
    for crate in enumerate_crate_roots(workspace):
        functions.extend(enumerate_functions(crate))
    return functions


def validate(root: Path, ledger: dict) -> list[str]:
    """Every ledger violation, as human-readable messages (empty when valid)."""
    errors: list[str] = []
    entries = ledger.get("function", [])
    if not isinstance(entries, list):
        return ["ledger: 'function' must be an array of tables"]

    links = ledger.get("links", {})
    if not isinstance(links, dict):
        errors.append("ledger: 'links' must be a table of link name -> path")
        links = {}

    functions = list(dict.fromkeys(_enumerated_functions(root)))
    known_functions = set(functions)
    known_artifacts = enumerate_artifacts(root)
    seen: set[str] = set()
    for entry in entries:
        if not isinstance(entry, dict) or not isinstance(entry.get("path"), str):
            errors.append(f"invalid ledger entry: {entry!r}")
            continue
        path = entry["path"]
        if path in seen:
            errors.append(f"duplicate ledger entry: {path}")
            continue
        seen.add(path)
        if path not in known_functions:
            errors.append(f"unknown function: {path}")
            continue

        status = entry.get("status")
        artifacts = entry.get("artifacts", [])
        linked_by = entry.get("linked_by", [])
        if not isinstance(artifacts, list):
            errors.append(f"invalid artifacts for {path}: expected an array")
            artifacts = []
        if not isinstance(linked_by, list):
            errors.append(f"invalid linked_by for {path}: expected an array")
            linked_by = []

        if status not in STATUSES:
            errors.append(f"unknown status: {status!r} for {path}")
        else:
            if status in PROVEN and not artifacts:
                errors.append(f"{status} requires an artifact: {path}")
            if status == "proven_model" and not linked_by:
                errors.append(f"proven_model requires linked_by: {path}")

        for artifact in artifacts:
            if artifact not in known_artifacts:
                errors.append(f"unknown artifact: {artifact}")

        for link in linked_by:
            if link not in links:
                errors.append(f"unknown link: {link}")

    for function in functions:
        if function not in seen:
            errors.append(f"missing ledger entry: {function}")
    return errors


def _cell(text: object) -> str:
    return str(text).replace("|", "\\|").replace("\n", " ").strip()


def _artifact_cell(items: list) -> str:
    return ", ".join(f"`{_cell(item)}`" for item in items)


def render_report(ledger: dict) -> str:
    """The committed Markdown summary of the ledger."""
    entries = sorted(ledger.get("function", []), key=lambda entry: entry["path"])
    counts = dict.fromkeys(STATUS_ORDER, 0)
    for entry in entries:
        counts[entry["status"]] = counts.get(entry["status"], 0) + 1

    lines = [
        "# Verification ledger",
        "",
        "<!-- Generated by scripts/check_verification_ledger.py. Do not edit by hand. -->",
        "",
        "## Summary",
        "",
        "| Status | Count |",
        "| --- | ---: |",
    ]
    for status in STATUS_ORDER:
        lines.append(f"| {status} | {counts[status]} |")
    lines.append(f"| **total** | **{len(entries)}** |")
    lines += [
        "",
        "## Functions",
        "",
        "| Function | Status | Artifacts | Linked by | Notes |",
        "| --- | --- | --- | --- | --- |",
    ]
    for entry in entries:
        lines.append(
            "| "
            + " | ".join(
                [
                    f"`{_cell(entry['path'])}`",
                    _cell(entry["status"]),
                    _artifact_cell(entry.get("artifacts", [])),
                    _artifact_cell(entry.get("linked_by", [])),
                    _cell(entry.get("notes", "")),
                ]
            )
            + " |"
        )
    lines.append("")
    return "\n".join(lines)


def render_ledger(functions: Iterable[str]) -> str:
    """A seed ledger with one `uncovered` entry per function."""
    lines = [
        "# Verification ledger: every shipped public function appears exactly once.",
        "# Statuses: proven_shipped | proven_model | partial | uncovered | not_applicable",
        "# Seeded by scripts/check_verification_ledger.py --init; classify entries by hand.",
        "",
    ]
    for function in functions:
        lines += [
            "[[function]]",
            f"path = {json.dumps(function)}",
            'status = "uncovered"',
            "",
        ]
    return "\n".join(lines)


def default_report_path(ledger_path: Path) -> Path:
    """The committed report lives next to the ledger."""
    return ledger_path.parent / "VERIFICATION.md"


def init_ledger(root: Path, ledger_path: Path) -> int:
    if ledger_path.exists():
        print(
            f"error: {ledger_path} already exists (remove it to regenerate)",
            file=sys.stderr,
        )
        return 1
    functions = sorted(set(_enumerated_functions(root)))
    if not functions:
        print("error: no shipped functions found; nothing to seed", file=sys.stderr)
        return 1
    ledger_path.parent.mkdir(parents=True, exist_ok=True)
    ledger_path.write_text(render_ledger(functions), encoding="utf-8")
    print(f"wrote {len(functions)} uncovered entries to {ledger_path}")
    for function in functions:
        print(f"  {function}")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Check the shipped-function verification ledger.")
    parser.add_argument(
        "--root",
        type=Path,
        default=Path("."),
        help="repository root (default: current directory)",
    )
    parser.add_argument("--ledger", type=Path, required=True, help="verification ledger TOML")
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--report", type=Path, metavar="MD", help="write the generated report to MD")
    group.add_argument(
        "--check",
        action="store_true",
        help="fail when the report next to the ledger is stale",
    )
    group.add_argument(
        "--init",
        action="store_true",
        help="seed the ledger with one uncovered entry per shipped public function",
    )
    parser.add_argument(
        "--no-report",
        action="store_true",
        help="validate only; do not write or check a report",
    )
    args = parser.parse_args(argv)

    if args.no_report and (args.report or args.check):
        parser.error("--no-report cannot be combined with --report or --check")
    if not args.root.is_dir():
        print(f"error: --root is not a directory: {args.root}", file=sys.stderr)
        return 1

    if args.init:
        return init_ledger(args.root, args.ledger)

    try:
        ledger = tomllib.loads(args.ledger.read_text(encoding="utf-8"))
    except (OSError, tomllib.TOMLDecodeError) as exc:
        print(f"error: cannot read ledger {args.ledger}: {exc}", file=sys.stderr)
        return 1

    errors = validate(args.root, ledger)
    if errors:
        for error in errors:
            print(f"error: {error}", file=sys.stderr)
        return 1

    count = len(ledger.get("function", []))
    if args.check:
        report_path = default_report_path(args.ledger)
        expected = render_report(ledger)
        if not report_path.is_file():
            print(f"error: report is missing: {report_path}", file=sys.stderr)
            return 1
        if report_path.read_text(encoding="utf-8") != expected:
            print(f"error: report is stale: {report_path}", file=sys.stderr)
            print(f"regenerate with --report {report_path}", file=sys.stderr)
            return 1
        print(f"verification ledger OK: {count} functions, report up to date")
        return 0

    if args.no_report:
        print(f"verification ledger OK: {count} functions")
        return 0

    report_path = args.report or default_report_path(args.ledger)
    report_path.parent.mkdir(parents=True, exist_ok=True)
    report_path.write_text(render_report(ledger), encoding="utf-8")
    print(f"verification ledger OK: {count} functions; wrote {report_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
