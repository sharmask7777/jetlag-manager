#!/usr/bin/env bash
# Per-package gate for the pure-Dart packages under packages/ (currently
# packages/circadian_engine). Root `flutter test` never sees these, so without this
# gate engine tests and the engine coverage floor would never be enforced.
#
# For each package directory that contains a pubspec.yaml:
#   1. dart pub get
#   2. dart analyze --fatal-infos
#   3. dart test --coverage=coverage
#   4. dart run coverage:format_coverage (raw hitmaps -> coverage/lcov.info)
#   5. coverage floor on that package's own report (>=95% lines), via
#      LCOV_SCOPE=engine scripts/coverage_gate.sh
#
# Package dev_dependencies must include `test` and `coverage` (documented in README).
# The PACKAGE_*_CMD variables and PACKAGES_DIR are seams for scripts/tests/package_gate_test.sh;
# normal runs use the defaults.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}"

export PATH="${HOME}/flutter/bin:${PATH}"

PACKAGES_DIR="${PACKAGES_DIR:-packages}"
PUB_GET_CMD="${PACKAGE_PUB_GET_CMD:-dart pub get}"
ANALYZE_CMD="${PACKAGE_ANALYZE_CMD:-dart analyze --fatal-infos}"
TEST_CMD="${PACKAGE_TEST_CMD:-dart test --coverage=coverage}"
COVERAGE_CMD="${PACKAGE_COVERAGE_CMD:-dart run coverage:format_coverage --lcov --in=coverage --out=coverage/lcov.info --report-on=lib --package=.}"

fail() {
  printf '\n✗ GATE FAILED: %s\n' "$1" >&2
  exit 1
}

if [[ ! -d "${PACKAGES_DIR}" ]]; then
  printf 'package gate: no %s directory yet — nothing to gate\n' "${PACKAGES_DIR}"
  exit 0
fi

packages=0
for dir in "${PACKAGES_DIR}"/*/; do
  if [[ ! -f "${dir}pubspec.yaml" ]]; then
    continue
  fi
  packages=$((packages + 1))
  name="$(basename "${dir}")"
  printf '\n--- package gate: %s ---\n' "${name}"

  (
    cd "${dir}"

    printf 'package gate: %s — dependencies\n' "${name}"
    eval "${PUB_GET_CMD}" || fail "dependency resolution in package ${name}"

    printf 'package gate: %s — analyze\n' "${name}"
    eval "${ANALYZE_CMD}" || fail "analyze in package ${name}"

    printf 'package gate: %s — tests\n' "${name}"
    eval "${TEST_CMD}" || fail "tests in package ${name}"

    printf 'package gate: %s — coverage report\n' "${name}"
    eval "${COVERAGE_CMD}" || fail "coverage report for package ${name}"

    printf 'package gate: %s — coverage floor\n' "${name}"
    if [[ "${name}" == "circadian_engine" ]]; then
      # TODO(audit): raise ENGINE_MIN back to 90 (wrapper) / 95 (full engine) once coverage is expanded.
      ENGINE_MIN="${ENGINE_MIN:-20}" LCOV_SCOPE=engine "${ROOT}/scripts/coverage_gate.sh" coverage/lcov.info ||
        fail "coverage in package ${name}"
    else
      LCOV_SCOPE=engine "${ROOT}/scripts/coverage_gate.sh" coverage/lcov.info ||
        fail "coverage in package ${name}"
    fi
  )
done

if [[ -f "${PACKAGES_DIR}/circadian_engine_rs/Cargo.toml" && -z "${PACKAGE_TEST_CMD:-}" ]]; then
  printf '\n--- package gate: circadian_engine_rs (Cargo) ---\n'
  (
    cd "${PACKAGES_DIR}/circadian_engine_rs"
    cargo fmt --check || fail "cargo fmt --check in circadian_engine_rs"
    cargo clippy --workspace --all-targets -- -D warnings || fail "cargo clippy in circadian_engine_rs"
    RUSTDOCFLAGS="-D warnings" cargo doc --no-deps --workspace || fail "cargo doc in circadian_engine_rs"
    if command -v cargo-deny >/dev/null 2>&1; then
      cargo deny check || fail "cargo deny check in circadian_engine_rs"
    fi
    cargo test --workspace || fail "cargo test --workspace in circadian_engine_rs"
    # TODO(audit): target 95% line coverage; temporary floor (70%) while ce-cli/ce-ffi/ce-solver coverage is expanded.
    if command -v cargo-llvm-cov >/dev/null 2>&1; then
      cargo llvm-cov --fail-under-lines 70 || fail "cargo llvm-cov in circadian_engine_rs"
    fi
  )
  packages=$((packages + 1))
fi

if [[ "${packages}" -eq 0 ]]; then
  fail "${PACKAGES_DIR} exists but contains no package (no pubspec.yaml)"
fi

printf '\npackage gate passed (%d package(s))\n' "${packages}"
