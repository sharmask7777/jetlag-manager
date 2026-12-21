"""Click CLI entrypoint and stateful REPL for cli-anything-jetlag-manager."""

from __future__ import annotations

import json
import shlex
from pathlib import Path
from typing import Any

import click

from cli_anything.jetlag_manager import __version__
from cli_anything.jetlag_manager.core.engine import run_engine_command
from cli_anything.jetlag_manager.core.gates import GATE_SCRIPTS, run_gate, run_rust_quality_checks
from cli_anything.jetlag_manager.core.golden import (
    DEFAULT_FLOAT_TOL,
    canonical_sha256,
    diff_plans,
    inspect_golden,
    list_goldens,
)
from cli_anything.jetlag_manager.core.repo import find_repo_root, toolchain_status
from cli_anything.jetlag_manager.core.session import (
    VALID_BACKENDS,
    add_note,
    create_session,
    load_session,
    record_run,
    redo,
    session_summary,
    set_backend,
    undo,
)
from cli_anything.jetlag_manager.core.verify import VERIFY_TARGETS, run_verify_target, verification_status
from cli_anything.jetlag_manager.utils.output import emit, emit_error


def _ctx_repo(ctx: click.Context) -> Path:
    override = ctx.obj.get("repo_root")
    return find_repo_root(Path(override) if override else None)


def _require_session(ctx: click.Context) -> Path:
    session_path = ctx.obj.get("session")
    if not session_path:
        emit_error("NO_SESSION", "Pass --session <path> before running this command.", as_json=ctx.obj["as_json"], exit_code=2)
    return Path(session_path)


def _maybe_record(ctx: click.Context, kind: str, ok: bool, summary: dict[str, Any]) -> None:
    session_path = ctx.obj.get("session")
    if session_path and Path(session_path).is_file():
        record_run(
            Path(session_path),
            kind=kind,
            ok=ok,
            summary=summary,
            dry_run=ctx.obj["dry_run"],
        )


@click.group(help="Agent-native CLI-Anything harness for jetlag-manager.")
@click.version_option(__version__, prog_name="cli-anything-jetlag-manager")
@click.option("--json", "as_json", is_flag=True, help="Emit machine-readable JSON output.")
@click.option("--session", "session_path", type=click.Path(dir_okay=False), default=None, help="Session JSON file path.")
@click.option("--dry-run", is_flag=True, help="Preview session mutations without persisting.")
@click.option("--repo-root", type=click.Path(file_okay=False), default=None, help="Override jetlag-manager repo root.")
@click.pass_context
def cli(ctx: click.Context, as_json: bool, session_path: str | None, dry_run: bool, repo_root: str | None) -> None:
    ctx.ensure_object(dict)
    ctx.obj["as_json"] = as_json
    ctx.obj["session"] = session_path
    ctx.obj["dry_run"] = dry_run
    ctx.obj["repo_root"] = repo_root


# --- repo -------------------------------------------------------------------


@cli.group(help="Inspect repository layout and installed toolchains.")
def repo() -> None:
    pass


@repo.command("status")
@click.pass_context
def repo_status(ctx: click.Context) -> None:
    """Show repo root, installed compilers/verifiers, and workspace readiness."""
    try:
        root = _ctx_repo(ctx)
        status = toolchain_status(root)
    except FileNotFoundError as exc:
        emit_error("REPO_NOT_FOUND", str(exc), as_json=ctx.obj["as_json"], exit_code=2)
    installed = [k for k, v in status["tools"].items() if v["installed"]]
    missing = [k for k, v in status["tools"].items() if not v["installed"]]
    human = (
        f"Repo: {status['repo_root']}\n"
        f"Installed tools ({len(installed)}): {', '.join(installed) or 'none'}\n"
        f"Missing tools ({len(missing)}): {', '.join(missing) or 'none'}"
    )
    emit({"ok": True, **status}, as_json=ctx.obj["as_json"], human_text=human)


# --- golden -----------------------------------------------------------------


@cli.group(help="Inspect, hash, and diff frozen golden plan fixtures.")
def golden() -> None:
    pass


@golden.command("list")
@click.pass_context
def golden_list(ctx: click.Context) -> None:
    """List frozen golden fixtures with block/checkpoint counts and canonical SHA-256."""
    try:
        items = list_goldens(_ctx_repo(ctx))
    except (FileNotFoundError, ValueError) as exc:
        emit_error("GOLDEN_ERROR", str(exc), as_json=ctx.obj["as_json"])
    lines = [f"{item['name']} ({item['strategy']}) blocks={item['blocks']} cps={item['checkpoints']} sha256={item['sha256'][:12]}..." for item in items]
    emit({"ok": True, "count": len(items), "fixtures": items}, as_json=ctx.obj["as_json"], human_text="\n".join(lines))


@golden.command("inspect")
@click.argument("name")
@click.pass_context
def golden_inspect(ctx: click.Context, name: str) -> None:
    """Inspect action breakdown, sleep cap, amplitude floor, and SHA-256 for one fixture."""
    try:
        info = inspect_golden(_ctx_repo(ctx), name)
    except (FileNotFoundError, ValueError) as exc:
        emit_error("GOLDEN_ERROR", str(exc), as_json=ctx.obj["as_json"])
    human = (
        f"{info['fixture']} ({info['strategy']}) sha256={info['sha256']}\n"
        f"blocks={info['block_count']} checkpoints={info['checkpoint_count']} "
        f"max_sleep={info['max_single_sleep_hours']}h min_r={info['min_amplitude_r']}"
    )
    emit({"ok": True, **info}, as_json=ctx.obj["as_json"], human_text=human)


@golden.command("hash")
@click.argument("plan_file", type=click.Path(exists=True, dir_okay=False))
@click.pass_context
def golden_hash(ctx: click.Context, plan_file: str) -> None:
    """Compute canonical SHA-256 (sorted keys, -0.0 normalized, finite floats only)."""
    try:
        data = json.loads(Path(plan_file).read_text(encoding="utf-8"))
        digest = canonical_sha256(data)
    except (OSError, ValueError, TypeError) as exc:
        emit_error("HASH_ERROR", str(exc), as_json=ctx.obj["as_json"])
    emit({"ok": True, "file": plan_file, "sha256": digest}, as_json=ctx.obj["as_json"], human_text=digest)


@golden.command("diff")
@click.argument("expected_file", type=click.Path(exists=True, dir_okay=False))
@click.argument("actual_file", type=click.Path(exists=True, dir_okay=False))
@click.option("--tol", "float_tol", type=float, default=DEFAULT_FLOAT_TOL, show_default=True, help="Float tolerance.")
@click.pass_context
def golden_diff(ctx: click.Context, expected_file: str, actual_file: str, float_tol: float) -> None:
    """Diff two plan JSON files and report the first discrete and float divergence."""
    try:
        expected = json.loads(Path(expected_file).read_text(encoding="utf-8"))
        actual = json.loads(Path(actual_file).read_text(encoding="utf-8"))
        report = diff_plans(expected, actual, float_tol=float_tol)
    except (OSError, ValueError, TypeError) as exc:
        emit_error("DIFF_ERROR", str(exc), as_json=ctx.obj["as_json"])
    _maybe_record(ctx, "golden.diff", report["ok"], {"exact_sha256_match": report["exact_sha256_match"], "discrete_diff_count": report["discrete_diff_count"], "float_diff_count": report["float_diff_count"]})
    human = (
        f"{'PASS' if report['ok'] else 'FAIL'} exact_sha={report['exact_sha256_match']} "
        f"discrete_diffs={report['discrete_diff_count']} float_diffs={report['float_diff_count']} "
        f"max_delta={report['max_float_delta']:.3e}"
    )
    emit(report, as_json=ctx.obj["as_json"], human_text=human)
    if not report["ok"]:
        raise SystemExit(1)


# --- engine -----------------------------------------------------------------


@cli.group(help="Execute the real Dart or Rust circadian engine CLI.")
def engine() -> None:
    pass


def _resolve_backend(ctx: click.Context, backend: str | None) -> str:
    if backend is not None:
        return backend
    session_path = ctx.obj.get("session")
    if session_path and Path(session_path).is_file():
        return str(load_session(Path(session_path)).get("backend", "dart"))
    return "dart"


@engine.command("golden")
@click.option("--backend", type=click.Choice(VALID_BACKENDS), default=None, help="Engine backend.")
@click.pass_context
def engine_golden(ctx: click.Context, backend: str | None) -> None:
    """Run engine golden checks (`dart`, `rust`, or `both`)."""
    selected = _resolve_backend(ctx, backend)
    try:
        res = run_engine_command(_ctx_repo(ctx), ["golden"], backend=selected)
    except (RuntimeError, FileNotFoundError, ValueError) as exc:
        emit_error("ENGINE_ERROR", str(exc), as_json=ctx.obj["as_json"])
    _maybe_record(ctx, "engine.golden", bool(res["ok"]), {"backend": selected, "summary": res.get("summary")})
    emit(res, as_json=ctx.obj["as_json"], human_text=f"{'PASS' if res['ok'] else 'FAIL'} engine golden ({selected})")
    if not res["ok"]:
        raise SystemExit(1)


@engine.command("latency")
@click.option("--backend", type=click.Choice(VALID_BACKENDS), default=None, help="Engine backend.")
@click.pass_context
def engine_latency(ctx: click.Context, backend: str | None) -> None:
    """Run NFR-02 14-day/4-leg latency benchmark (`median < 250 ms`)."""
    selected = _resolve_backend(ctx, backend)
    try:
        res = run_engine_command(_ctx_repo(ctx), ["latency"], backend=selected)
    except (RuntimeError, FileNotFoundError, ValueError) as exc:
        emit_error("ENGINE_ERROR", str(exc), as_json=ctx.obj["as_json"])
    _maybe_record(ctx, "engine.latency", bool(res["ok"]), {"backend": selected, "summary": res.get("summary")})
    emit(res, as_json=ctx.obj["as_json"], human_text=f"{'PASS' if res['ok'] else 'FAIL'} engine latency ({selected})")
    if not res["ok"]:
        raise SystemExit(1)


@engine.command("scenario")
@click.argument("name")
@click.option("--backend", type=click.Choice(VALID_BACKENDS), default=None, help="Engine backend.")
@click.pass_context
def engine_scenario(ctx: click.Context, name: str, backend: str | None) -> None:
    """Run one named scenario through the real engine CLI."""
    selected = _resolve_backend(ctx, backend)
    try:
        res = run_engine_command(_ctx_repo(ctx), ["scenario", name], backend=selected)
    except (RuntimeError, FileNotFoundError, ValueError) as exc:
        emit_error("ENGINE_ERROR", str(exc), as_json=ctx.obj["as_json"])
    _maybe_record(ctx, f"engine.scenario.{name}", bool(res["ok"]), {"backend": selected, "summary": res.get("summary")})
    emit(res, as_json=ctx.obj["as_json"], human_text=f"{'PASS' if res['ok'] else 'FAIL'} scenario {name} ({selected})")
    if not res["ok"]:
        raise SystemExit(1)


# --- gate -------------------------------------------------------------------


@cli.group(help="Run repository quality, coverage, and complexity gates.")
def gate() -> None:
    pass


@gate.command("run")
@click.argument("name", type=click.Choice((*GATE_SCRIPTS.keys(), "rust")))
@click.pass_context
def gate_run(ctx: click.Context, name: str) -> None:
    """Run one named repository gate (`check`, `packages`, `complexity`, `gate-tests`, `rust`)."""
    root = _ctx_repo(ctx)
    res = run_rust_quality_checks(root) if name == "rust" else run_gate(root, name)
    _maybe_record(ctx, f"gate.{name}", bool(res["ok"]), {"exit_code": res.get("exit_code")})
    emit(res, as_json=ctx.obj["as_json"], human_text=f"{'PASS' if res['ok'] else 'FAIL'} gate {name}")
    if not res["ok"]:
        raise SystemExit(1)


# --- verify -----------------------------------------------------------------


@cli.group(help="Inspect and run formal verification and differential-fuzz targets.")
def verify() -> None:
    pass


@verify.command("status")
@click.pass_context
def verify_status_cmd(ctx: click.Context) -> None:
    """Show readiness for kani, verus, lean, dreal, and diff-fuzz."""
    status = verification_status(_ctx_repo(ctx))
    lines = [
        f"{name}: ready={info['ready']} (tool={info['tool_installed']}, artifact={info['artifact_present']})"
        for name, info in status["targets"].items()
    ]
    emit({"ok": True, **status}, as_json=ctx.obj["as_json"], human_text="\n".join(lines))


@verify.command("run")
@click.argument("target", type=click.Choice(VERIFY_TARGETS))
@click.pass_context
def verify_run_cmd(ctx: click.Context, target: str) -> None:
    """Run one formal verification or differential-fuzz target."""
    res = run_verify_target(_ctx_repo(ctx), target)
    _maybe_record(ctx, f"verify.{target}", bool(res["ok"]), {"ready": res["ready"], "reason": res.get("reason")})
    msg = f"{'PASS' if res['ok'] else 'FAIL'} verify {target}"
    if res.get("reason"):
        msg += f" ({res['reason']})"
    emit(res, as_json=ctx.obj["as_json"], human_text=msg)
    if not res["ok"]:
        raise SystemExit(1)


# --- session ----------------------------------------------------------------


@cli.group(help="Manage stateful inner-loop testing sessions (auto-save, dry-run, undo/redo).")
def session() -> None:
    pass


@session.command("new")
@click.option("--name", required=True, help="Human-readable session label.")
@click.option("--backend", type=click.Choice(VALID_BACKENDS), default="dart", show_default=True)
@click.option("--tol", "float_tolerance", type=float, default=DEFAULT_FLOAT_TOL, show_default=True)
@click.option("--out", "out_path", type=click.Path(dir_okay=False), required=True, help="Destination session JSON.")
@click.pass_context
def session_new(ctx: click.Context, name: str, backend: str, float_tolerance: float, out_path: str) -> None:
    """Initialize a new locked testing session."""
    data = create_session(Path(out_path), name=name, backend=backend, float_tolerance=float_tolerance, dry_run=ctx.obj["dry_run"])
    emit({"ok": True, "path": out_path, "dry_run": ctx.obj["dry_run"], "session": session_summary(data)}, as_json=ctx.obj["as_json"])


@session.command("status")
@click.pass_context
def session_status(ctx: click.Context) -> None:
    """Show concise status for the active session."""
    path = _require_session(ctx)
    if not path.is_file():
        emit_error("SESSION_MISSING", f"Session file does not exist: {path}", as_json=ctx.obj["as_json"], exit_code=2)
    emit({"ok": True, "path": str(path), "session": session_summary(load_session(path))}, as_json=ctx.obj["as_json"])


@session.command("set-backend")
@click.argument("backend", type=click.Choice(VALID_BACKENDS))
@click.pass_context
def session_set_backend(ctx: click.Context, backend: str) -> None:
    """Switch the active backend (`dart`, `rust`, or `both`) in the session."""
    path = _require_session(ctx)
    data = set_backend(path, backend, dry_run=ctx.obj["dry_run"])
    emit({"ok": True, "dry_run": ctx.obj["dry_run"], "session": session_summary(data)}, as_json=ctx.obj["as_json"])


@session.command("note")
@click.argument("text")
@click.pass_context
def session_note(ctx: click.Context, text: str) -> None:
    """Append an audit note to the session."""
    path = _require_session(ctx)
    data = add_note(path, text, dry_run=ctx.obj["dry_run"])
    emit({"ok": True, "dry_run": ctx.obj["dry_run"], "session": session_summary(data)}, as_json=ctx.obj["as_json"])


@session.command("undo")
@click.pass_context
def session_undo(ctx: click.Context) -> None:
    """Undo the last session mutation."""
    path = _require_session(ctx)
    try:
        data = undo(path, dry_run=ctx.obj["dry_run"])
    except ValueError as exc:
        emit_error("UNDO_EMPTY", str(exc), as_json=ctx.obj["as_json"])
    emit({"ok": True, "dry_run": ctx.obj["dry_run"], "session": session_summary(data)}, as_json=ctx.obj["as_json"])


@session.command("redo")
@click.pass_context
def session_redo(ctx: click.Context) -> None:
    """Redo the last undone session mutation."""
    path = _require_session(ctx)
    try:
        data = redo(path, dry_run=ctx.obj["dry_run"])
    except ValueError as exc:
        emit_error("REDO_EMPTY", str(exc), as_json=ctx.obj["as_json"])
    emit({"ok": True, "dry_run": ctx.obj["dry_run"], "session": session_summary(data)}, as_json=ctx.obj["as_json"])


# --- repl -------------------------------------------------------------------


@cli.command("repl")
@click.pass_context
def repl(ctx: click.Context) -> None:
    """Launch an interactive stateful REPL over the CLI-Anything commands."""
    click.echo(f"jetlag-manager CLI-Anything REPL v{__version__} (type 'help' or 'exit')")
    base_flags: list[str] = []
    if ctx.obj["as_json"]:
        base_flags.append("--json")
    if ctx.obj["session"]:
        base_flags.extend(["--session", ctx.obj["session"]])
    if ctx.obj["dry_run"]:
        base_flags.append("--dry-run")
    if ctx.obj["repo_root"]:
        base_flags.extend(["--repo-root", ctx.obj["repo_root"]])
    while True:
        try:
            line = input("jetlag> ").strip()
        except (EOFError, KeyboardInterrupt):
            click.echo()
            return
        if not line:
            continue
        if line in {"exit", "quit"}:
            return
        if line == "help":
            click.echo("Commands: repo status | golden list|inspect|hash|diff | engine golden|latency|scenario | gate run | verify status|run | session new|status|set-backend|note|undo|redo")
            continue
        try:
            tokens = shlex.split(line)
            cli.main(args=[*base_flags, *tokens], standalone_mode=False)
        except SystemExit:
            continue
        except click.ClickException as exc:
            exc.show()


def main() -> None:
    """Console script entry point."""
    cli(obj={})


if __name__ == "__main__":
    main()
