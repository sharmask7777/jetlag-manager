#!/usr/bin/env bash
# Tests for scripts/package_gate.sh and its wiring into scripts/check.sh.
#
# Two layers:
#   1. Seam tests drive the real package gate with stubbed analyze/test/coverage commands
#      (PACKAGE_*_CMD), proving failure propagation without needing a resolvable package.
#   2. End-to-end tests put a real fixture package (package:test + package:coverage) under
#      a temporary packages/ directory and run the real scripts/check.sh, proving that a
#      failing package test fails the whole gate and that a green package passes it.
#
# SKIP_PACKAGE_GATE_E2E=1 skips layer 2 (slow, needs pub resolution).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
GATE="${ROOT}/scripts/package_gate.sh"
CHECK="${ROOT}/scripts/check.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

export PATH="${HOME}/flutter/bin:${HOME}/Library/Android/sdk/platform-tools:${PATH}"

failures=0

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  failures=$((failures + 1))
}

pass() {
  printf 'PASS: %s\n' "$1"
}

# write_lcov <file> <hit> <total>
write_lcov() {
  local file="$1" hit="$2" total="$3"
  : >"${file}"
  printf 'SF:/fixture/lib/fixture.dart\n' >>"${file}"
  local i
  for ((i = 0; i < total; i++)); do
    local hits=0
    if [[ "${i}" -lt "${hit}" ]]; then hits=1; fi
    printf 'DA:%d,%d\n' "$((i + 1))" "${hits}" >>"${file}"
  done
  printf 'end_of_record\n' >>"${file}"
}

# --- seam fixtures -------------------------------------------------------------------

seam_packages="${WORK}/seam/packages"
mkdir -p "${seam_packages}/fixture"
printf 'name: fixture\n' >"${seam_packages}/fixture/pubspec.yaml"

cat >"${WORK}/coverage_ok.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
mkdir -p coverage
printf 'SF:/fixture/lib/fixture.dart\nDA:1,1\nDA:2,1\nend_of_record\n' >coverage/lcov.info
EOF
chmod +x "${WORK}/coverage_ok.sh"

cat >"${WORK}/coverage_low.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
mkdir -p coverage
printf 'SF:/fixture/lib/fixture.dart\nDA:1,1\nDA:2,0\nend_of_record\n' >coverage/lcov.info
EOF
chmod +x "${WORK}/coverage_low.sh"

# expect_gate <expected-exit> <label> <packages-dir> <must-contain> [env assignments...]
expect_gate() {
  local expected="$1" label="$2" dir="$3" needle="$4"
  shift 4
  local status=0
  set +e
  env PACKAGES_DIR="${dir}" "$@" "${GATE}" >"${WORK}/out.txt" 2>&1
  status=$?
  set -e
  if [[ "${status}" -eq "${expected}" ]] && grep -q "${needle}" "${WORK}/out.txt"; then
    pass "${label}"
  else
    fail "${label} (expected exit ${expected} containing '${needle}', got ${status})"
    sed 's/^/    /' "${WORK}/out.txt"
  fi
}

if [[ ! -x "${GATE}" ]]; then
  fail "scripts/package_gate.sh is missing or not executable"
fi

expect_gate 0 'all packages green passes' "${seam_packages}" 'package gate passed' \
  PACKAGE_PUB_GET_CMD=true \
  PACKAGE_ANALYZE_CMD=true \
  PACKAGE_TEST_CMD=true \
  PACKAGE_COVERAGE_CMD="bash ${WORK}/coverage_ok.sh"

expect_gate 1 'failing package test fails the gate' "${seam_packages}" 'tests in package fixture' \
  PACKAGE_PUB_GET_CMD=true \
  PACKAGE_ANALYZE_CMD=true \
  PACKAGE_TEST_CMD=false \
  PACKAGE_COVERAGE_CMD="bash ${WORK}/coverage_ok.sh"

expect_gate 1 'failing package analyze fails the gate' "${seam_packages}" 'analyze in package fixture' \
  PACKAGE_PUB_GET_CMD=true \
  PACKAGE_ANALYZE_CMD=false \
  PACKAGE_TEST_CMD=true \
  PACKAGE_COVERAGE_CMD="bash ${WORK}/coverage_ok.sh"

expect_gate 1 'failing coverage conversion fails the gate' "${seam_packages}" 'coverage report for package fixture' \
  PACKAGE_PUB_GET_CMD=true \
  PACKAGE_ANALYZE_CMD=true \
  PACKAGE_TEST_CMD=true \
  PACKAGE_COVERAGE_CMD=false

expect_gate 1 'package below the engine coverage floor fails' "${seam_packages}" 'coverage in package fixture' \
  PACKAGE_PUB_GET_CMD=true \
  PACKAGE_ANALYZE_CMD=true \
  PACKAGE_TEST_CMD=true \
  PACKAGE_COVERAGE_CMD="bash ${WORK}/coverage_low.sh"

expect_gate 0 'absent packages directory is a clean skip' "${WORK}/no_such_packages" 'nothing to gate' \
  PACKAGE_PUB_GET_CMD=true \
  PACKAGE_ANALYZE_CMD=true \
  PACKAGE_TEST_CMD=true \
  PACKAGE_COVERAGE_CMD="bash ${WORK}/coverage_ok.sh"

mkdir -p "${WORK}/empty_packages"
expect_gate 1 'empty packages directory fails loudly' "${WORK}/empty_packages" 'contains no package' \
  PACKAGE_PUB_GET_CMD=true \
  PACKAGE_ANALYZE_CMD=true \
  PACKAGE_TEST_CMD=true \
  PACKAGE_COVERAGE_CMD="bash ${WORK}/coverage_ok.sh"

# --- end-to-end: real fixture package through scripts/check.sh ------------------------

make_engine_package() {
  local dir="$1" expected_answer="$2"
  mkdir -p "${dir}/lib" "${dir}/test"
  cat >"${dir}/pubspec.yaml" <<'EOF'
name: circadian_engine
description: Fixture engine package for the package-gate self-test.
publish_to: none
environment:
  sdk: ^3.14.0
dev_dependencies:
  test: ^1.32.0
  coverage: ^1.15.1
EOF
  cat >"${dir}/lib/circadian_engine.dart" <<'EOF'
int answer() => 42;
EOF
  cat >"${dir}/test/engine_test.dart" <<EOF
import 'package:circadian_engine/circadian_engine.dart';
import 'package:test/test.dart';

void main() {
  test('answers', () => expect(answer(), ${expected_answer}));
}
EOF
}

if [[ "${SKIP_PACKAGE_GATE_E2E:-0}" == "1" ]]; then
  printf 'SKIP: end-to-end package gate cases (SKIP_PACKAGE_GATE_E2E=1)\n'
elif ! command -v flutter >/dev/null 2>&1; then
  printf 'SKIP: end-to-end package gate cases (flutter not on PATH)\n'
else
  failing_root="${WORK}/e2e_failing"
  make_engine_package "${failing_root}/packages/circadian_engine" 43
  status=0
  set +e
  PACKAGES_DIR="${failing_root}/packages" "${CHECK}" >"${WORK}/out.txt" 2>&1
  status=$?
  set -e
  if [[ "${status}" -ne 0 ]] && grep -q 'GATE FAILED: tests in package circadian_engine' "${WORK}/out.txt"; then
    pass 'a failing packages/ test fails scripts/check.sh'
  else
    fail 'a failing packages/ test fails scripts/check.sh (got exit '"${status}"')'
    grep -E 'GATE FAILED|package gate|coverage:|complexity:' "${WORK}/out.txt" | sed 's/^/    /' || true
  fi

  passing_root="${WORK}/e2e_passing"
  make_engine_package "${passing_root}/packages/circadian_engine" 42
  status=0
  set +e
  PACKAGES_DIR="${passing_root}/packages" "${CHECK}" >"${WORK}/out.txt" 2>&1
  status=$?
  set -e
  if [[ "${status}" -eq 0 ]] && grep -q 'package gate passed (1 package(s))' "${WORK}/out.txt"; then
    pass 'a green packages/ package keeps scripts/check.sh green'
  else
    fail 'a green packages/ package keeps scripts/check.sh green (got exit '"${status}"')'
    tail -20 "${WORK}/out.txt" | sed 's/^/    /'
  fi
fi

if [[ "${failures}" -ne 0 ]]; then
  printf '\n%d package gate test(s) failed\n' "${failures}" >&2
  exit 1
fi
printf '\nAll package gate tests passed\n'
