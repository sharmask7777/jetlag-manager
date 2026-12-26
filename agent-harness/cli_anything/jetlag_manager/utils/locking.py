"""Exclusive file-locked JSON persistence with atomic replacement."""

from __future__ import annotations

import fcntl
import json
import os
import tempfile
from pathlib import Path
from typing import Any


def locked_load_json(path: Path) -> dict[str, Any]:
    """Read a JSON object from *path* under a shared flock."""
    with path.open("r", encoding="utf-8") as handle:
        fcntl.flock(handle.fileno(), fcntl.LOCK_SH)
        try:
            data = json.load(handle)
        finally:
            fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
    if not isinstance(data, dict):
        raise ValueError(f"Expected JSON object in {path}, got {type(data).__name__}")
    return data


def locked_save_json(path: Path, payload: dict[str, Any]) -> None:
    """Atomically write *payload* to *path* while holding an exclusive flock."""
    path.parent.mkdir(parents=True, exist_ok=True)
    lock_path = path.with_suffix(f"{path.suffix}.lock")
    with lock_path.open("a+", encoding="utf-8") as lock_handle:
        fcntl.flock(lock_handle.fileno(), fcntl.LOCK_EX)
        try:
            fd, tmp_name = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.", suffix=".tmp")
            try:
                with os.fdopen(fd, "w", encoding="utf-8") as tmp_handle:
                    json.dump(payload, tmp_handle, indent=2, sort_keys=True)
                    tmp_handle.write("\n")
                    tmp_handle.flush()
                    os.fsync(tmp_handle.fileno())
                os.replace(tmp_name, path)
            except BaseException:
                if os.path.exists(tmp_name):
                    os.unlink(tmp_name)
                raise
        finally:
            fcntl.flock(lock_handle.fileno(), fcntl.LOCK_UN)
