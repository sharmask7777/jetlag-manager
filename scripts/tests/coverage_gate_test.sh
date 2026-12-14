#!/usr/bin/env bash
# Tests for scripts/coverage_gate.sh. Runs against synthetic lcov fixtures.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
GATE="${ROOT}/scripts/coverage_gate.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

failures=0

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  failures=$((failures + 1))
}

pass() {
  printf 'PASS: %s\n' "$1"
}

# write_lcov <file> <app_hit> <app_total> <engine_hit> <engine_total>
write_lcov() {
  local file="$1" app_hit="$2" app_total="$3" engine_hit="$4" engine_total="$5"
  : >"${file}"
  if [[ "${app_total}" -gt 0 ]]; then
    printf 'SF:%s/lib/main.dart\n' "${WORK}" >>"${file}"
    local i
    for ((i = 0; i < app_total; i++)); do
      local hits=0
      if [[ "${i}" -lt "${app_hit}" ]]; then hits=1; fi
      printf 'DA:%d,%d\n' "$((i + 1))" "${hits}" >>"${file}"
    done
    printf 'end_of_record\n' >>"${file}"
  fi
  if [[ "${engine_total}" -gt 0 ]]; then
    printf 'SF:%s/packages/circadian_engine/lib/src/physics.dart\n' "${WORK}" >>"${file}"
    local j
    for ((j = 0; j < engine_total; j++)); do
      local hits=0
      if [[ "${j}" -lt "${engine_hit}" ]]; then hits=1; fi
      printf 'DA:%d,%d\n' "$((j + 1))" "${hits}" >>"${file}"
    done
    printf 'end_of_record\n' >>"${file}"
  fi
}

expect_exit() {
  local expected="$1" label="$2" lcov="$3"
  shift 3
  local status=0
  set +e
  "$@" "${lcov}" >"${WORK}/out.txt" 2>&1
  status=$?
  set -e
  if [[ "${status}" -eq "${expected}" ]]; then
    pass "${label}"
  else
    fail "${label} (expected exit ${expected}, got ${status})"
    sed 's/^/    /' "${WORK}/out.txt"
  fi
}

# 1. Missing lcov file fails loudly.
set +e
"${GATE}" "${WORK}/does_not_exist.info" >"${WORK}/out.txt" 2>&1
status=$?
set -e
if [[ "${status}" -ne 0 ]] && grep -q 'lcov' "${WORK}/out.txt"; then
  pass 'missing lcov file fails loudly'
else
  fail 'missing lcov file fails loudly'
  sed 's/^/    /' "${WORK}/out.txt"
fi

# 2. Full coverage with no engine package present passes.
write_lcov "${WORK}/full.info" 10 10 0 0
expect_exit 0 'app-only 100% coverage passes' "${WORK}/full.info" \
  env ENGINE_DIR="${WORK}/no_engine_here" "${GATE}"

# 3. Overall coverage below the 90% floor fails.
write_lcov "${WORK}/low.info" 8 10 0 0
expect_exit 1 'app coverage 80% fails' "${WORK}/low.info" \
  env ENGINE_DIR="${WORK}/no_engine_here" "${GATE}"

# 4. Exactly at the floor passes.
write_lcov "${WORK}/at_floor.info" 9 10 0 0
expect_exit 0 'app coverage exactly 90% passes' "${WORK}/at_floor.info" \
  env ENGINE_DIR="${WORK}/no_engine_here" "${GATE}"

# 5. Engine package present: engine coverage below 95% fails even when overall passes.
mkdir -p "${WORK}/packages/circadian_engine"
write_lcov "${WORK}/engine_low.info" 10 10 9 10
expect_exit 1 'engine coverage 90% fails the 95% floor' "${WORK}/engine_low.info" \
  env ENGINE_DIR="${WORK}/packages/circadian_engine" "${GATE}"

# 6. Engine package present but absent from lcov fails loudly.
write_lcov "${WORK}/engine_missing.info" 10 10 0 0
expect_exit 1 'engine present but uncovered fails loudly' "${WORK}/engine_missing.info" \
  env ENGINE_DIR="${WORK}/packages/circadian_engine" "${GATE}"

# 7. Engine package present with 95% engine coverage passes.
write_lcov "${WORK}/engine_ok.info" 10 10 19 20
expect_exit 0 'engine at 95% passes' "${WORK}/engine_ok.info" \
  env ENGINE_DIR="${WORK}/packages/circadian_engine" "${GATE}"

# 8. An lcov file with no DA records fails loudly instead of dividing by zero.
printf 'SF:%s/lib/main.dart\nend_of_record\n' "${WORK}" >"${WORK}/empty.info"
set +e
"${GATE}" "${WORK}/empty.info" >"${WORK}/out.txt" 2>&1
status=$?
set -e
if [[ "${status}" -ne 0 ]] && grep -q 'no DA (line coverage) records' "${WORK}/out.txt"; then
  pass 'lcov with no DA records fails loudly'
else
  fail 'lcov with no DA records fails loudly'
  sed 's/^/    /' "${WORK}/out.txt"
fi

# 9. LCOV_SCOPE=root gates the overall floor only and does not demand engine records.
write_lcov "${WORK}/root_scope.info" 10 10 0 0
expect_exit 0 'root scope ignores engine package presence' "${WORK}/root_scope.info" \
  env LCOV_SCOPE=root ENGINE_DIR="${WORK}/packages/circadian_engine" "${GATE}"

# 10. LCOV_SCOPE=engine applies the 95% floor to every record in a package-local report.
write_lcov "${WORK}/pkg_low.info" 8 10 0 0
expect_exit 1 'engine scope 80% package fails' "${WORK}/pkg_low.info" \
  env LCOV_SCOPE=engine ENGINE_DIR="${WORK}/no_engine_here" "${GATE}"

# 11. LCOV_SCOPE=engine passes at/above the engine floor.
write_lcov "${WORK}/pkg_ok.info" 19 20 0 0
expect_exit 0 'engine scope 95% package passes' "${WORK}/pkg_ok.info" \
  env LCOV_SCOPE=engine ENGINE_DIR="${WORK}/no_engine_here" "${GATE}"

# 12. LCOV_SCOPE=engine requires records.
expect_exit 1 'engine scope with no DA records fails loudly' "${WORK}/empty.info" \
  env LCOV_SCOPE=engine ENGINE_DIR="${WORK}/no_engine_here" "${GATE}"

# 13. Generated *.g.dart records are excluded (mirrors the analyzer exclude list):
# 9/10 hand-written hits pass even with 0/100 generated hits alongside.
{
  printf 'SF:%s/lib/main.dart\n' "${WORK}"
  for ((i = 0; i < 10; i++)); do
    hits=0
    if [[ "${i}" -lt 9 ]]; then hits=1; fi
    printf 'DA:%d,%d\n' "$((i + 1))" "${hits}"
  done
  printf 'end_of_record\nSF:%s/lib/data/db/app_database.g.dart\n' "${WORK}"
  for ((i = 0; i < 100; i++)); do
    printf 'DA:%d,0\n' "$((i + 1))"
  done
  printf 'end_of_record\n'
} >"${WORK}/with_generated.info"
expect_exit 0 'generated .g.dart records excluded from the floor' "${WORK}/with_generated.info" \
  env LCOV_SCOPE=root ENGINE_DIR="${WORK}/no_engine_here" "${GATE}"

# 14. An lcov with ONLY generated records counts as no records and fails loudly.
{
  printf 'SF:%s/lib/data/db/app_database.g.dart\nDA:1,1\nend_of_record\n' "${WORK}"
} >"${WORK}/only_generated.info"
expect_exit 1 'only-generated lcov fails loudly' "${WORK}/only_generated.info" \
  env LCOV_SCOPE=root ENGINE_DIR="${WORK}/no_engine_here" "${GATE}"

if [[ "${failures}" -ne 0 ]]; then
  printf '\n%d coverage gate test(s) failed\n' "${failures}" >&2
  exit 1
fi
printf '\nAll coverage gate tests passed\n'
