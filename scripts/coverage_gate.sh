#!/usr/bin/env bash
# Line-coverage gate over an lcov report.
#
# Floors (design §6): >=90% lines overall, >=95% lines in packages/circadian_engine.
#
# Scope (LCOV_SCOPE):
#   all    (default) root-style report: gate the overall floor, and the engine floor too when
#          the engine package exists and the report contains engine records.
#   root   overall floor only. Used by check.sh for the Flutter app report, which never
#          contains engine records because the engine is a separate package.
#   engine package-local report: every DA record counts toward the engine floor. Used by
#          scripts/package_gate.sh on packages/circadian_engine/coverage/lcov.info.
#
# Generated files (*.g.dart, *.freezed.dart, *.gr.dart, *.pb.dart, *.mapper.dart — the same
# suffixes analysis_options.yaml excludes from the analyzer) are not counted: their many
# boilerplate lines (e.g. drift's generated table/row classes) are machine-written, so
# counting them would measure the generator, not the hand-written code the floor protects.
# Declarative drift schema files additionally use // coverage:ignore-start/end around the
# table declarations for the same reason; their executable logic stays counted.
#
# Usage: scripts/coverage_gate.sh [lcov-file]   (default: coverage/lcov.info)
# Env overrides (used by the gate tests): OVERALL_MIN, ENGINE_MIN, ENGINE_DIR, LCOV_SCOPE.
set -euo pipefail

LCOV_FILE="${1:-coverage/lcov.info}"
OVERALL_MIN="${OVERALL_MIN:-90}"
ENGINE_MIN="${ENGINE_MIN:-95}"
ENGINE_DIR="${ENGINE_DIR:-packages/circadian_engine}"
ENGINE_PREFIX="${ENGINE_DIR%/}/"
LCOV_SCOPE="${LCOV_SCOPE:-all}"

die() {
  printf 'ERROR: %s\n' "$1" >&2
  exit 1
}

case "${LCOV_SCOPE}" in
  all | root | engine) ;;
  *) die "LCOV_SCOPE must be one of all, root, engine (got '${LCOV_SCOPE}')" ;;
esac

if [[ ! -f "${LCOV_FILE}" ]]; then
  die "lcov report not found: ${LCOV_FILE} (run: flutter test --coverage)"
fi

# Count instrumented lines (DA records) and covered lines (hit count > 0), overall and
# for the circadian engine subtree. Paths in lcov are absolute; match on the suffix.
read -r covered total engine_covered engine_total < <(
  awk -v prefix="${ENGINE_PREFIX}" '
    /^SF:/ {
      file = substr($0, 4)
      skip = (file ~ /\.g\.dart$/ || file ~ /\.freezed\.dart$/ || file ~ /\.gr\.dart$/ ||
              file ~ /\.pb\.dart$/ || file ~ /\.mapper\.dart$/)
    }
    /^DA:/ && !skip {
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

if [[ "${LCOV_SCOPE}" == "engine" ]]; then
  # A package-local report: every record in it belongs to the engine package.
  engine_covered="${covered}"
  engine_total="${total}"
fi

meets() {
  awk -v c="${1}" -v t="${2}" -v min="${3}" 'BEGIN { exit !((100.0 * c / t) + 1e-9 >= min) }'
}

status=0

if [[ "${LCOV_SCOPE}" != "engine" ]]; then
  overall_pct="$(awk -v c="${covered}" -v t="${total}" 'BEGIN { printf "%.1f", 100.0 * c / t }')"
  overall_status="ok"
  if ! meets "${covered}" "${total}" "${OVERALL_MIN}"; then
    overall_status="FAIL"
    status=1
  fi
  printf 'coverage: overall %s%% (%d/%d lines, floor %s%%) -> %s\n' \
    "${overall_pct}" "${covered}" "${total}" "${OVERALL_MIN}" "${overall_status}"
fi

check_engine=0
if [[ "${LCOV_SCOPE}" == "engine" ]]; then
  check_engine=1
elif [[ "${LCOV_SCOPE}" == "all" && -d "${ENGINE_DIR}" ]]; then
  check_engine=1
  if [[ "${engine_total}" -eq 0 ]]; then
    die "engine package exists at ${ENGINE_DIR} but ${LCOV_FILE} has no coverage records for it"
  fi
fi

if [[ "${check_engine}" -eq 1 ]]; then
  engine_pct="$(awk -v c="${engine_covered}" -v t="${engine_total}" 'BEGIN { printf "%.1f", 100.0 * c / t }')"
  engine_status="ok"
  if ! meets "${engine_covered}" "${engine_total}" "${ENGINE_MIN}"; then
    engine_status="FAIL"
    status=1
  fi
  printf 'coverage: engine  %s%% (%d/%d lines, floor %s%%) -> %s\n' \
    "${engine_pct}" "${engine_covered}" "${engine_total}" "${ENGINE_MIN}" "${engine_status}"
elif [[ "${LCOV_SCOPE}" == "root" ]]; then
  printf 'coverage: engine  not evaluated (LCOV_SCOPE=root; gated per package instead)\n'
else
  printf 'coverage: engine  n/a (floor %s%%) -> skipped (%s not present yet)\n' \
    "${ENGINE_MIN}" "${ENGINE_DIR}"
fi

if [[ "${status}" -ne 0 ]]; then
  die "coverage gate failed"
fi

printf 'coverage gate passed\n'
