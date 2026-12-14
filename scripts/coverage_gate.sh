#!/usr/bin/env bash
# Line-coverage gate over an lcov report.
#
# Floors (design §6): >=90% lines overall, >=95% lines in packages/circadian_engine.
# The engine floor is only enforced once the engine package exists; while the repo is
# still a scaffold, the engine package directory is absent and the gate says so loudly
# instead of silently passing.
#
# Usage: scripts/coverage_gate.sh [lcov-file]   (default: coverage/lcov.info)
# Env overrides (used by the gate tests): OVERALL_MIN, ENGINE_MIN, ENGINE_DIR.
set -euo pipefail

LCOV_FILE="${1:-coverage/lcov.info}"
OVERALL_MIN="${OVERALL_MIN:-90}"
ENGINE_MIN="${ENGINE_MIN:-95}"
ENGINE_DIR="${ENGINE_DIR:-packages/circadian_engine}"
ENGINE_PREFIX="${ENGINE_DIR%/}/"

die() {
  printf 'ERROR: %s\n' "$1" >&2
  exit 1
}

if [[ ! -f "${LCOV_FILE}" ]]; then
  die "lcov report not found: ${LCOV_FILE} (run: flutter test --coverage)"
fi

# Count instrumented lines (DA records) and covered lines (hit count > 0), overall and
# for the circadian engine subtree. Paths in lcov are absolute; match on the suffix.
read -r covered total engine_covered engine_total < <(
  awk -v prefix="${ENGINE_PREFIX}" '
    /^SF:/ { file = substr($0, 4) }
    /^DA:/ {
      split(substr($0, 4), fields, ",")
      hits = fields[2] + 0
      total++
      if (hits > 0) covered++
      if (index(file, prefix) > 0) {
        engine_total++
        if (hits > 0) engine_covered++
      }
    }
    END { printf "%d %d %d %d\n", covered + 0, total + 0, engine_covered + 0, engine_total + 0 }
  ' "${LCOV_FILE}"
)

if [[ "${total}" -eq 0 ]]; then
  die "no DA (line coverage) records in ${LCOV_FILE}"
fi

overall_pct="$(awk -v c="${covered}" -v t="${total}" 'BEGIN { printf "%.1f", 100.0 * c / t }')"
engine_pct="n/a"
engine_status="skipped (packages/circadian_engine not present yet)"

if [[ -d "${ENGINE_DIR}" ]]; then
  if [[ "${engine_total}" -eq 0 ]]; then
    die "engine package exists at ${ENGINE_DIR} but ${LCOV_FILE} has no coverage records for it"
  fi
  engine_pct="$(awk -v c="${engine_covered}" -v t="${engine_total}" 'BEGIN { printf "%.1f", 100.0 * c / t }')"
  if awk -v c="${engine_covered}" -v t="${engine_total}" -v min="${ENGINE_MIN}" \
    'BEGIN { exit !((100.0 * c / t) + 1e-9 >= min) }'; then
    engine_status="ok (>= ${ENGINE_MIN}%)"
  else
    engine_status="FAIL (< ${ENGINE_MIN}%)"
  fi
fi

printf 'coverage: overall %s%% (%d/%d lines, floor %s%%) -> %s\n' \
  "${overall_pct}" "${covered}" "${total}" "${OVERALL_MIN}" \
  "$(awk -v c="${covered}" -v t="${total}" -v min="${OVERALL_MIN}" \
    'BEGIN { print ((100.0 * c / t) + 1e-9 >= min) ? "ok" : "FAIL" }')"
if [[ "${engine_pct}" == "n/a" ]]; then
  printf 'coverage: engine  n/a (floor %s%%) -> %s\n' "${ENGINE_MIN}" "${engine_status}"
else
  printf 'coverage: engine  %s%% (%d/%d lines, floor %s%%) -> %s\n' \
    "${engine_pct}" "${engine_covered}" "${engine_total}" "${ENGINE_MIN}" "${engine_status}"
fi

status=0
if ! awk -v c="${covered}" -v t="${total}" -v min="${OVERALL_MIN}" \
  'BEGIN { exit !((100.0 * c / t) + 1e-9 >= min) }'; then
  status=1
fi
if [[ -d "${ENGINE_DIR}" ]] && ! awk -v c="${engine_covered}" -v t="${engine_total}" -v min="${ENGINE_MIN}" \
  'BEGIN { exit !((100.0 * c / t) + 1e-9 >= min) }'; then
  status=1
fi

if [[ "${status}" -ne 0 ]]; then
  die "coverage gate failed"
fi

printf 'coverage gate passed\n'
