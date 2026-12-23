import subprocess, sys
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "check_verification_ledger.py"

def make_workspace(tmp_path: Path, source: str) -> Path:
    crate = tmp_path / "packages" / "circadian_engine_rs" / "crates" / "demo"
    (crate / "src").mkdir(parents=True)
    (crate / "Cargo.toml").write_text('[package]\nname = "demo"\nversion = "0.1.0"\n')
    (crate / "src" / "lib.rs").write_text(source)
    return tmp_path

def run(tmp_path: Path, ledger: str, *args: str) -> subprocess.CompletedProcess:
    ledger_path = tmp_path / "ledger.toml"
    ledger_path.write_text(ledger)
    return subprocess.run(
        [sys.executable, str(SCRIPT), "--root", str(tmp_path),
         "--ledger", str(ledger_path), *(args or ("--no-report",))],
        capture_output=True, text=True, check=False)

SOURCE = """
pub fn alpha() {}
pub const fn beta() {}
pub extern "C" fn gamma() {}
pub struct S;
impl S {
    pub fn method(&self) {}
}
"""

def test_all_function_forms_are_enumerated(tmp_path):
    root = make_workspace(tmp_path, SOURCE)
    ledger = """
[[function]]
path = "demo::alpha"
status = "uncovered"
[[function]]
path = "demo::beta"
status = "uncovered"
[[function]]
path = "demo::gamma"
status = "uncovered"
[[function]]
path = "demo::S::method"
status = "uncovered"
"""
    proc = run(root, ledger)
    assert proc.returncode == 0, proc.stderr

def test_unsafe_extern_and_async_exports_are_enumerated(tmp_path):
    root = make_workspace(
        tmp_path,
        'pub unsafe extern "C" fn delta() {}\npub async fn epsilon() {}\n',
    )
    proc = run(root, "")
    assert proc.returncode == 1
    assert "missing ledger entry: demo::delta" in proc.stderr
    assert "missing ledger entry: demo::epsilon" in proc.stderr

def test_missing_entry_fails_with_function_name(tmp_path):
    root = make_workspace(tmp_path, SOURCE)
    proc = run(root, '[[function]]\npath = "demo::alpha"\nstatus = "uncovered"\n')
    assert proc.returncode == 1
    assert "missing ledger entry: demo::beta" in proc.stderr

def test_proven_without_artifact_fails(tmp_path):
    root = make_workspace(tmp_path, "pub fn alpha() {}\n")
    proc = run(root, '[[function]]\npath = "demo::alpha"\nstatus = "proven_shipped"\n')
    assert proc.returncode == 1
    assert "proven_shipped requires an artifact" in proc.stderr

def test_proven_model_without_link_fails(tmp_path):
    root = make_workspace(tmp_path, "pub fn alpha() {}\n")
    proc = run(root, '[[function]]\npath = "demo::alpha"\nstatus = "proven_model"\nartifacts = ["lean:Foo.bar"]\n')
    assert proc.returncode == 1
    assert "proven_model requires linked_by" in proc.stderr

def test_lake_build_artifacts_are_not_known_artifacts(tmp_path):
    root = make_workspace(tmp_path, "pub fn alpha() {}\n")
    lake = root / "formal" / "lean" / ".lake" / "packages" / "mathlib"
    lake.mkdir(parents=True)
    (lake / "Foo.lean").write_text("theorem bar : True := trivial\n")
    proc = run(root, '[[function]]\npath = "demo::alpha"\nstatus = "partial"\nartifacts = ["lean:Foo.bar"]\n')
    assert proc.returncode == 1
    assert "unknown artifact: lean:Foo.bar" in proc.stderr

def test_unknown_artifact_fails(tmp_path):
    root = make_workspace(tmp_path, "pub fn alpha() {}\n")
    proc = run(root, '[[function]]\npath = "demo::alpha"\nstatus = "partial"\nartifacts = ["kani:does_not_exist"]\n')
    assert proc.returncode == 1
    assert "unknown artifact: kani:does_not_exist" in proc.stderr

def test_check_fails_on_missing_stale_and_accepts_fresh_report(tmp_path):
    root = make_workspace(tmp_path, "pub fn alpha() {}\n")
    ledger = '[[function]]\npath = "demo::alpha"\nstatus = "uncovered"\n'
    report = root / "VERIFICATION.md"

    proc = run(root, ledger, "--check")
    assert proc.returncode == 1
    assert "report is missing" in proc.stderr

    proc = run(root, ledger, "--report", str(report))
    assert proc.returncode == 0, proc.stderr

    proc = run(root, ledger, "--check")
    assert proc.returncode == 0, proc.stderr
    assert "report up to date" in proc.stdout

    report.write_text("stale\n")
    proc = run(root, ledger, "--check")
    assert proc.returncode == 1
    assert "report is stale" in proc.stderr
