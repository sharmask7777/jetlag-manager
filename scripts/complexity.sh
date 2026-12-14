#!/usr/bin/env bash
# Cognitive-complexity gate: >15 fails anywhere, >10 fails inside packages/circadian_engine.
# See design §6. Callers: scripts/check.sh, CI, pre-push.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}"

export PATH="${HOME}/flutter/bin:${PATH}"

PATHS="${COMPLEXITY_PATHS:-lib,tool}"
if [[ -d packages ]]; then
  PATHS="${PATHS},packages"
fi
if [[ -d integration_test ]]; then
  PATHS="${PATHS},integration_test"
fi

exec dart run tool/complexity_check.dart \
  --max="${MAX_COMPLEXITY:-15}" \
  --max-engine="${MAX_ENGINE_COMPLEXITY:-10}" \
  --paths="${PATHS}"
