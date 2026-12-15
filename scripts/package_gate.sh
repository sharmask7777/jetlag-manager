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
    # JETLAG_SKIP_GOLDENS=1 (CI ubuntu job only): skip golden_trips_test.dart.
    # The engine goldens are frozen under Apple libm; on Linux x86_64 a libm
    # last-ulp difference flips one horizon slot (first CI run: block 5 +1h),
    # while the shared macos-15 runner is too slow for the latency budget.
    # So CI splits coverage: ubuntu runs everything else, a macos-15 job runs
    # the goldens alone (see .github/workflows/ci.yml). Locally the knob is
    # unset and the full suite always runs. The PACKAGE_TEST_CMD seam (gate
    # self-tests) disables the knob so seam behavior is unchanged.
    if [[ "${JETLAG_SKIP_GOLDENS:-0}" == "1" && "${name}" == "circadian_engine" && -z "${PACKAGE_TEST_CMD:-}" ]]; then
      printf 'package gate: JETLAG_SKIP_GOLDENS=1 — excluding test/golden_trips_test.dart (runs on the macOS CI job)\n'
      # shellcheck disable=SC2046
      eval "dart test --coverage=coverage $(ls test/*_test.dart | grep -v golden_trips_test.dart | tr '\n' ' ')" ||
        fail "tests in package ${name}"
    else
      eval "${TEST_CMD}" || fail "tests in package ${name}"
    fi

    printf 'package gate: %s — coverage report\n' "${name}"
    eval "${COVERAGE_CMD}" || fail "coverage report for package ${name}"

    printf 'package gate: %s — coverage floor\n' "${name}"
    LCOV_SCOPE=engine "${ROOT}/scripts/coverage_gate.sh" coverage/lcov.info ||
      fail "coverage in package ${name}"
  )
done

if [[ "${packages}" -eq 0 ]]; then
  fail "${PACKAGES_DIR} exists but contains no package (no pubspec.yaml)"
fi

printf '\npackage gate passed (%d package(s))\n' "${packages}"
