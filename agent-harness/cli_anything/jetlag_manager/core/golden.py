"""Canonical JSON hashing, inspection, and diffing for circadian golden fixtures."""

from __future__ import annotations

import hashlib
import json
import math
from pathlib import Path
from typing import Any

DEFAULT_FLOAT_TOL = 1e-9


def normalize_canonical(value: Any) -> Any:
    """Recursively normalize *value* for canonical hashing.

    - Rejects non-finite floats (NaN, +/-Infinity) rather than silently emitting null.
    - Normalizes -0.0 to +0.0 so hashes match across IEEE-754 emitters.
    """
    if isinstance(value, bool) or value is None or isinstance(value, (str, int)):
        return value
    if isinstance(value, float):
        if not math.isfinite(value):
            raise ValueError(f"Non-finite float encountered in canonical JSON: {value!r}")
        return 0.0 if value == 0.0 else value
    if isinstance(value, list):
        return [normalize_canonical(item) for item in value]
    if isinstance(value, dict):
        return {str(k): normalize_canonical(v) for k, v in value.items()}
    raise TypeError(f"Unsupported type for canonical JSON: {type(value).__name__}")


def canonical_json_bytes(value: Any) -> bytes:
    """Serialize *value* as compact, key-sorted, finite-checked UTF-8 JSON bytes."""
    normalized = normalize_canonical(value)
    text = json.dumps(normalized, sort_keys=True, separators=(",", ":"), allow_nan=False)
    return text.encode("utf-8")


def canonical_sha256(value: Any) -> str:
    """Return lowercase hex SHA-256 of canonical JSON encoding of *value*."""
    return hashlib.sha256(canonical_json_bytes(value)).hexdigest()


def fixtures_dir(repo_root: Path) -> Path:
    """Return the path to frozen golden fixtures."""
    return repo_root / "packages" / "circadian_engine" / "test" / "fixtures"


def list_goldens(repo_root: Path) -> list[dict[str, Any]]:
    """List every frozen golden fixture with counts and canonical SHA-256."""
    root = fixtures_dir(repo_root)
    if not root.is_dir():
        raise FileNotFoundError(f"Golden fixtures directory not found: {root}")
    results: list[dict[str, Any]] = []
    for path in sorted(root.glob("*.json")):
        data = json.loads(path.read_text(encoding="utf-8"))
        blocks = data.get("blocks", [])
        checkpoints = data.get("checkpoints", [])
        results.append(
            {
                "name": data.get("fixture", path.stem),
                "file": str(path.relative_to(repo_root)),
                "strategy": data.get("strategy"),
                "blocks": len(blocks),
                "primary_blocks": sum(1 for b in blocks if b.get("priority") == 1),
                "checkpoints": len(checkpoints),
                "sha256": canonical_sha256(data),
            }
        )
    return results


def inspect_golden(repo_root: Path, name: str) -> dict[str, Any]:
    """Return summary diagnostics and clinical-sanity stats for one golden fixture."""
    path = fixtures_dir(repo_root) / f"{name}.json"
    if not path.is_file():
        raise FileNotFoundError(f"Golden fixture not found: {path}")
    data = json.loads(path.read_text(encoding="utf-8"))
    blocks = data.get("blocks", [])
    checkpoints = data.get("checkpoints", [])
    action_counts: dict[str, int] = {}
    max_sleep_ms = 0
    for block in blocks:
        kind = str(block.get("type", "UNKNOWN"))
        action_counts[kind] = action_counts.get(kind, 0) + 1
        if block.get("priority") == 1 and kind == "SLEEP":
            dur = int(block["endUtcMs"]) - int(block["startUtcMs"])
            if dur > max_sleep_ms:
                max_sleep_ms = dur
    radii = [
        math.hypot(float(cp["x"]), float(cp["xc"]))
        for cp in checkpoints
        if "x" in cp and "xc" in cp
    ]
    return {
        "fixture": data.get("fixture", name),
        "description": data.get("description", ""),
        "strategy": data.get("strategy"),
        "sha256": canonical_sha256(data),
        "block_count": len(blocks),
        "checkpoint_count": len(checkpoints),
        "action_counts": dict(sorted(action_counts.items())),
        "max_single_sleep_hours": round(max_sleep_ms / 3_600_000.0, 2),
        "min_amplitude_r": round(min(radii), 6) if radii else None,
        "amplitude_floor_ok": all(math.isfinite(r) and r >= 0.45 for r in radii),
    }


def _diff_optional_float(
    expected: Any,
    actual: Any,
    tol: float,
    location: str,
) -> dict[str, Any] | None:
    if expected is None and actual is None:
        return None
    if expected is None or actual is None:
        return {"kind": "null_mismatch", "location": location, "expected": expected, "actual": actual}
    exp_f = float(expected)
    act_f = float(actual)
    if not math.isfinite(exp_f) or not math.isfinite(act_f):
        return {"kind": "non_finite", "location": location, "expected": expected, "actual": actual}
    delta = abs(exp_f - act_f)
    if delta > tol:
        return {
            "kind": "float_delta",
            "location": location,
            "expected": exp_f,
            "actual": act_f,
            "abs_delta": delta,
        }
    return None


def diff_plans(
    expected: dict[str, Any],
    actual: dict[str, Any],
    *,
    float_tol: float = DEFAULT_FLOAT_TOL,
) -> dict[str, Any]:
    """Compare two plan dicts, returning discrete diffs and max float delta."""
    discrete_diffs: list[dict[str, Any]] = []
    float_diffs: list[dict[str, Any]] = []
    max_float_delta = 0.0

    if expected.get("strategy") != actual.get("strategy"):
        discrete_diffs.append(
            {
                "kind": "strategy_mismatch",
                "location": "strategy",
                "expected": expected.get("strategy"),
                "actual": actual.get("strategy"),
            }
        )

    exp_blocks = expected.get("blocks", [])
    act_blocks = actual.get("blocks", [])
    if len(exp_blocks) != len(act_blocks):
        discrete_diffs.append(
            {
                "kind": "block_count_mismatch",
                "location": "blocks",
                "expected": len(exp_blocks),
                "actual": len(act_blocks),
            }
        )

    for idx, (eb, ab) in enumerate(zip(exp_blocks, act_blocks)):
        for field in ("type", "startUtcMs", "endUtcMs", "priority", "contextEnv", "guidanceCode", "targetLuxMin", "targetLuxMax"):
            if eb.get(field) != ab.get(field):
                discrete_diffs.append(
                    {
                        "kind": "block_field_mismatch",
                        "location": f"blocks[{idx}].{field}",
                        "expected": eb.get(field),
                        "actual": ab.get(field),
                    }
                )
        for field in ("doseMgMin", "doseMgMax"):
            diff = _diff_optional_float(eb.get(field), ab.get(field), float_tol, f"blocks[{idx}].{field}")
            if diff is not None:
                float_diffs.append(diff)
                if "abs_delta" in diff:
                    max_float_delta = max(max_float_delta, diff["abs_delta"])
            elif eb.get(field) is not None and ab.get(field) is not None:
                max_float_delta = max(max_float_delta, abs(float(eb[field]) - float(ab[field])))

    exp_cps = expected.get("checkpoints", [])
    act_cps = actual.get("checkpoints", [])
    if len(exp_cps) != len(act_cps):
        discrete_diffs.append(
            {
                "kind": "checkpoint_count_mismatch",
                "location": "checkpoints",
                "expected": len(exp_cps),
                "actual": len(act_cps),
            }
        )

    for idx, (ec, ac) in enumerate(zip(exp_cps, act_cps)):
        for field in ("timestampUtcMs", "predictedCbtminMs"):
            if ec.get(field) != ac.get(field):
                discrete_diffs.append(
                    {
                        "kind": "checkpoint_field_mismatch",
                        "location": f"checkpoints[{idx}].{field}",
                        "expected": ec.get(field),
                        "actual": ac.get(field),
                    }
                )
        for field in ("x", "xc", "n", "s", "caffeineMgL", "melatoninH1", "melatoninH2", "melatoninH3"):
            diff = _diff_optional_float(ec.get(field), ac.get(field), float_tol, f"checkpoints[{idx}].{field}")
            if diff is not None:
                float_diffs.append(diff)
                if "abs_delta" in diff:
                    max_float_delta = max(max_float_delta, diff["abs_delta"])
            elif ec.get(field) is not None and ac.get(field) is not None:
                max_float_delta = max(max_float_delta, abs(float(ec[field]) - float(ac[field])))

    exp_sha = canonical_sha256(expected)
    act_sha = canonical_sha256(actual)
    return {
        "ok": len(discrete_diffs) == 0 and len(float_diffs) == 0,
        "exact_sha256_match": exp_sha == act_sha,
        "expected_sha256": exp_sha,
        "actual_sha256": act_sha,
        "float_tolerance": float_tol,
        "max_float_delta": max_float_delta,
        "discrete_diff_count": len(discrete_diffs),
        "float_diff_count": len(float_diffs),
        "first_discrete_diff": discrete_diffs[0] if discrete_diffs else None,
        "first_float_diff": float_diffs[0] if float_diffs else None,
        "discrete_diffs": discrete_diffs[:20],
        "float_diffs": float_diffs[:20],
    }
