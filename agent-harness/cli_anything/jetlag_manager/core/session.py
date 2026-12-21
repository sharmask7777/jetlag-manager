"""Stateful inner-loop testing sessions with auto-save, dry-run, and undo/redo."""

from __future__ import annotations

import copy
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from cli_anything.jetlag_manager.utils.locking import locked_load_json, locked_save_json

VALID_BACKENDS = ("dart", "rust", "both")
MAX_HISTORY = 50


def _utc_now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def _snapshot(session: dict[str, Any]) -> dict[str, Any]:
    return {
        "name": session["name"],
        "backend": session["backend"],
        "float_tolerance": session["float_tolerance"],
        "runs": copy.deepcopy(session["runs"]),
        "notes": copy.deepcopy(session["notes"]),
    }


def _push_undo(session: dict[str, Any]) -> None:
    history = session.setdefault("undo_stack", [])
    history.append(_snapshot(session))
    if len(history) > MAX_HISTORY:
        del history[0 : len(history) - MAX_HISTORY]
    session["redo_stack"] = []


def create_session(
    path: Path,
    *,
    name: str,
    backend: str = "dart",
    float_tolerance: float = 1e-9,
    dry_run: bool = False,
) -> dict[str, Any]:
    """Create and optionally persist a new harness session file."""
    if backend not in VALID_BACKENDS:
        raise ValueError(f"Invalid backend {backend!r}; expected one of {VALID_BACKENDS}")
    if float_tolerance < 0:
        raise ValueError(f"float_tolerance must be >= 0, got {float_tolerance}")
    now = _utc_now_iso()
    session: dict[str, Any] = {
        "schema_version": 1,
        "name": name,
        "backend": backend,
        "float_tolerance": float_tolerance,
        "created_at": now,
        "updated_at": now,
        "runs": [],
        "notes": [],
        "undo_stack": [],
        "redo_stack": [],
    }
    if not dry_run:
        locked_save_json(path, session)
    return session


def load_session(path: Path) -> dict[str, Any]:
    """Load an existing session from *path*."""
    return locked_load_json(path)


def save_session(path: Path, session: dict[str, Any]) -> None:
    """Persist *session* with updated timestamp."""
    session["updated_at"] = _utc_now_iso()
    locked_save_json(path, session)


def set_backend(path: Path, backend: str, *, dry_run: bool = False) -> dict[str, Any]:
    """Switch the active engine backend (`dart`, `rust`, `both`)."""
    if backend not in VALID_BACKENDS:
        raise ValueError(f"Invalid backend {backend!r}; expected one of {VALID_BACKENDS}")
    session = load_session(path)
    _push_undo(session)
    session["backend"] = backend
    session["updated_at"] = _utc_now_iso()
    if not dry_run:
        locked_save_json(path, session)
    return session


def record_run(
    path: Path,
    *,
    kind: str,
    ok: bool,
    summary: dict[str, Any],
    dry_run: bool = False,
) -> dict[str, Any]:
    """Append an inner-loop command receipt to the session."""
    session = load_session(path)
    _push_undo(session)
    session["runs"].append(
        {
            "at": _utc_now_iso(),
            "kind": kind,
            "ok": ok,
            "backend": session["backend"],
            "summary": summary,
        }
    )
    session["updated_at"] = _utc_now_iso()
    if not dry_run:
        locked_save_json(path, session)
    return session


def add_note(path: Path, text: str, *, dry_run: bool = False) -> dict[str, Any]:
    """Append a human/agent audit note to the session."""
    session = load_session(path)
    _push_undo(session)
    session["notes"].append({"at": _utc_now_iso(), "text": text})
    session["updated_at"] = _utc_now_iso()
    if not dry_run:
        locked_save_json(path, session)
    return session


def undo(path: Path, *, dry_run: bool = False) -> dict[str, Any]:
    """Undo the last session mutation."""
    session = load_session(path)
    undo_stack = session.get("undo_stack", [])
    if not undo_stack:
        raise ValueError("Nothing to undo")
    redo_stack = session.setdefault("redo_stack", [])
    redo_stack.append(_snapshot(session))
    prev = undo_stack.pop()
    for key, val in prev.items():
        session[key] = val
    session["updated_at"] = _utc_now_iso()
    if not dry_run:
        locked_save_json(path, session)
    return session


def redo(path: Path, *, dry_run: bool = False) -> dict[str, Any]:
    """Redo the last undone session mutation."""
    session = load_session(path)
    redo_stack = session.get("redo_stack", [])
    if not redo_stack:
        raise ValueError("Nothing to redo")
    undo_stack = session.setdefault("undo_stack", [])
    undo_stack.append(_snapshot(session))
    nxt = redo_stack.pop()
    for key, val in nxt.items():
        session[key] = val
    session["updated_at"] = _utc_now_iso()
    if not dry_run:
        locked_save_json(path, session)
    return session


def session_summary(session: dict[str, Any]) -> dict[str, Any]:
    """Return a concise status view of *session*."""
    runs = session.get("runs", [])
    passed = sum(1 for r in runs if r.get("ok") is True)
    return {
        "name": session["name"],
        "backend": session["backend"],
        "float_tolerance": session["float_tolerance"],
        "run_count": len(runs),
        "passed_runs": passed,
        "failed_runs": len(runs) - passed,
        "note_count": len(session.get("notes", [])),
        "undo_depth": len(session.get("undo_stack", [])),
        "redo_depth": len(session.get("redo_stack", [])),
        "updated_at": session.get("updated_at"),
    }
