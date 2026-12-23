#!/usr/bin/env python3
"""Applies each mutant, expects its Kani harness to fail, restores the file.

The manifest (``formal/mutants.toml``) lists textual mutations of shipped code.
A mutant is *killed* only when Kani prints ``VERIFICATION:- FAILED`` for its
harness; a surviving mutant means the harness no longer pins the property it
claims to prove. A Kani run that hits the timeout is reported as unmeasured,
never as killed.

Usage:
    python3 scripts/kani_mutants.py --dry-run   # offline: find strings are unique
    python3 scripts/kani_mutants.py             # full matrix (needs cargo-kani)

Run from the ``lusca/`` repo root.
"""

import argparse
import os
import signal
import subprocess
import sys
import time
import tomllib
from pathlib import Path

WORKSPACE = Path("packages/circadian_engine_rs")
KILL_MARKER = "VERIFICATION:- FAILED"
REQUIRED_KEYS = ("name", "file", "find", "replace", "harness")
# A FAILED verdict can also come from a resource limit rather than a real
# counterexample; surface those so a human reviews them instead of trusting
# the kill.
REVIEW_MARKERS = {
    "out of memory": "out-of-memory",
    "memory exhausted": "out-of-memory",
    "unwinding assertion": "unwinding",
    "signal: killed": "sigkill",
}
DEFAULT_LOG_DIR = WORKSPACE / "target" / "kani-mutants"


def kill_process(proc: subprocess.Popen) -> None:
    """Kills a Kani run and any CBMC children it spawned."""
    try:
        if os.name == "posix":
            os.killpg(proc.pid, signal.SIGKILL)
        else:  # pragma: no cover - CI and dev are POSIX
            proc.kill()
    except ProcessLookupError:
        pass


def run_kani(harness: str, timeout_s: float) -> tuple[str, bool]:
    """Runs one harness; returns (combined output, timed_out)."""
    cmd = ["cargo", "kani", "-p", "ce-verify", "--harness", harness]
    proc = subprocess.Popen(
        cmd,
        cwd=WORKSPACE,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        # Own session so a timeout can kill CBMC too, not just cargo.
        start_new_session=os.name == "posix",
    )
    try:
        out, _ = proc.communicate(timeout=timeout_s)
        return out, False
    except subprocess.TimeoutExpired:
        kill_process(proc)
        out, _ = proc.communicate()
        return out, True
    except BaseException:
        kill_process(proc)
        proc.wait()
        raise


def load_mutants(manifest: str) -> tuple[list[dict], list[str]]:
    """Loads and schema-checks the manifest."""
    try:
        data = tomllib.loads(Path(manifest).read_text(encoding="utf-8"))
    except OSError as exc:
        return [], [f"cannot read manifest {manifest}: {exc}"]
    mutants = data.get("mutant", [])
    if not mutants:
        return [], [f"no [[mutant]] entries in {manifest}"]
    problems = []
    names = set()
    for i, m in enumerate(mutants):
        missing = [k for k in REQUIRED_KEYS if k not in m]
        if missing:
            problems.append(f"mutant #{i}: missing keys {', '.join(missing)}")
            continue
        if m["name"] in names:
            problems.append(f"{m['name']}: duplicate mutant name")
        names.add(m["name"])
        if m["find"] == m["replace"]:
            problems.append(f"{m['name']}: find and replace are identical")
    return [m for m in mutants if all(k in m for k in REQUIRED_KEYS)], problems


def validate_find(m: dict) -> tuple[str, str, int]:
    """Returns (original source, count of find occurrences, 0 or error)."""
    path = Path(m["file"])
    try:
        src = path.read_text(encoding="utf-8")
    except OSError as exc:
        return "", 0, f"{m['name']}: cannot read {path}: {exc}"
    count = src.count(m["find"])
    if count != 1:
        return src, count, f"{m['name']}: find occurs {count} times in {path}"
    return src, count, ""


def run_mutant(m: dict, timeout_s: float, log_dir: Path | None) -> tuple[str, float, list[str]]:
    """Applies, runs and restores one mutant.

    Returns (status, elapsed seconds, review notes) where status is one of
    ``killed``, ``survived`` or ``timeout``.
    """
    path = Path(m["file"])
    original, _, error = validate_find(m)
    if error:
        raise SystemExit(f"refusing to run: {error}")
    try:
        path.write_text(original.replace(m["find"], m["replace"], 1), encoding="utf-8")
        started = time.monotonic()
        out, timed_out = run_kani(m["harness"], timeout_s)
        elapsed = time.monotonic() - started
    finally:
        path.write_text(original, encoding="utf-8")
        if path.read_text(encoding="utf-8") != original:
            raise RuntimeError(f"failed to restore {path}")
    if log_dir is not None:
        log_dir.mkdir(parents=True, exist_ok=True)
        (log_dir / f"{m['name']}.log").write_text(out, encoding="utf-8")
    if timed_out:
        return "timeout", elapsed, []
    if KILL_MARKER not in out:
        return "survived", elapsed, []
    lowered = out.lower()
    review = [label for marker, label in REVIEW_MARKERS.items() if marker in lowered]
    return "killed", elapsed, review


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--manifest", default="formal/mutants.toml")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--only", help="run a single mutant by name")
    parser.add_argument(
        "--timeout",
        type=float,
        default=30 * 60,
        help="seconds per Kani invocation (default: 1800)",
    )
    parser.add_argument(
        "--no-logs",
        action="store_true",
        help=f"do not keep Kani output under {DEFAULT_LOG_DIR}",
    )
    args = parser.parse_args()

    mutants, problems = load_mutants(args.manifest)
    selected = [m for m in mutants if not args.only or m["name"] == args.only]
    if args.only and not selected:
        problems.append(f"no mutant named {args.only!r} in {args.manifest}")

    if args.dry_run:
        for m in selected:
            _, count, error = validate_find(m)
            if error:
                problems.append(error)
            elif count == 1:
                print(f"ok {m['name']} -> {m['harness']}")
    else:
        results: list[tuple[dict, str, float, list[str]]] = []
        total_started = time.monotonic()
        for m in selected:
            status, elapsed, review = run_mutant(
                m, args.timeout, None if args.no_logs else DEFAULT_LOG_DIR
            )
            results.append((m, status, elapsed, review))
            if status == "killed":
                note = f"  REVIEW: {' '.join(review)}" if review else ""
                if review:
                    problems.append(f"{m['name']}: killed but needs review ({' '.join(review)})")
                print(f"killed    {m['name']} ({m['harness']}) {elapsed:.1f}s{note}")
            elif status == "survived":
                problems.append(f"{m['name']}: SURVIVED")
                print(f"SURVIVED  {m['name']} ({m['harness']}) {elapsed:.1f}s")
            else:
                problems.append(f"{m['name']}: unmeasured (timeout after {elapsed:.1f}s)")
                print(f"TIMEOUT   {m['name']} ({m['harness']}) {elapsed:.1f}s")
        killed = sum(1 for _, s, _, _ in results if s == "killed")
        survived = sum(1 for _, s, _, _ in results if s == "survived")
        timeouts = sum(1 for _, s, _, _ in results if s == "timeout")
        reviewed = sum(1 for _, s, _, r in results if s == "killed" and r)
        elapsed = time.monotonic() - total_started
        print(
            f"\nsummary: {killed} killed ({reviewed} need review), "
            f"{survived} survived, {timeouts} unmeasured, {elapsed:.1f}s total"
        )

    for p in problems:
        print(p, file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
