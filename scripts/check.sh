#!/usr/bin/env bash
# The single source of truth for the P0 guardrails (design §6). Hooks and CI call this
# exact script, so local and remote enforcement cannot drift.
#
# Gates, in order:
#   1. format   dart format --set-exit-if-changed at 100 columns
#   2. analyze  flutter analyze --fatal-infos (very_good_analysis + strict-*)
#   3. tests    flutter test --coverage
#   4. coverage scripts/coverage_gate.sh (>=90% overall, >=95% circadian engine)
#   5. mental   scripts/complexity.sh (cognitive complexity <=15, <=10 in the engine)
#
# Any failing gate exits non-zero immediately with an explicit "GATE FAILED" line.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}"

export PATH="${HOME}/flutter/bin:${HOME}/Library/Android/sdk/platform-tools:${PATH}"

step() {
  printf '\n==> [%s] %s\n' "${1}" "${2}"
}

fail() {
  printf '\n✗ GATE FAILED: %s\n' "${1}" >&2
  exit 1
}

command -v flutter >/dev/null 2>&1 || fail "flutter is not on PATH"
command -v dart >/dev/null 2>&1 || fail "dart is not on PATH"

FORMAT_PATHS=(lib test tool)
if [[ -d packages ]]; then FORMAT_PATHS+=(packages); fi
if [[ -d integration_test ]]; then FORMAT_PATHS+=(integration_test); fi

step 1/5 'format — dart format --set-exit-if-changed (100 cols)'
dart format --output=none --set-exit-if-changed --line-length 100 "${FORMAT_PATHS[@]}" ||
  fail "formatting drift — run: dart format --line-length 100 ${FORMAT_PATHS[*]}"

step 2/5 'analyze — flutter analyze --fatal-infos'
flutter analyze --fatal-infos || fail "analyzer reported issues"

step 3/5 'tests — flutter test --coverage'
flutter test --coverage || fail "tests failed"

step 4/5 'coverage gate — >=90% overall, >=95% circadian engine'
./scripts/coverage_gate.sh coverage/lcov.info || fail "coverage below floor"

step 5/5 'cognitive complexity — <=15, <=10 in the engine'
./scripts/complexity.sh || fail "cognitive complexity above threshold"

printf '\n✓ All P0 gates passed\n'
