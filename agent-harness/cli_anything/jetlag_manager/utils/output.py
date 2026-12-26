"""Dual human-readable and machine-readable JSON output formatting."""

from __future__ import annotations

import json
from typing import Any

import click


def emit(payload: dict[str, Any], *, as_json: bool, human_text: str | None = None) -> None:
    """Emit *payload* as JSON when *as_json* is true, else render *human_text*."""
    if as_json:
        click.echo(json.dumps(payload, indent=2, sort_keys=True))
        return
    if human_text is not None:
        click.echo(human_text)
        return
    click.echo(json.dumps(payload, indent=2, sort_keys=True))


def emit_error(code: str, message: str, *, as_json: bool, exit_code: int = 1) -> None:
    """Emit a structured error and terminate with *exit_code*."""
    if as_json:
        click.echo(json.dumps({"ok": False, "error": {"code": code, "message": message}}, indent=2, sort_keys=True))
    else:
        click.echo(f"ERROR [{code}]: {message}", err=True)
    raise SystemExit(exit_code)
