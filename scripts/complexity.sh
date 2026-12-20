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

if command -v rust-code-analysis-cli >/dev/null 2>&1 && [[ -d packages/circadian_engine_rs/crates ]]; then
  echo "complexity: checking Rust cyclomatic complexity (<= 10) on packages/circadian_engine_rs/crates/*/src/"
  rust-code-analysis-cli -m \
    -p packages/circadian_engine_rs/crates/ce-types/src \
    -p packages/circadian_engine_rs/crates/ce-math/src \
    -p packages/circadian_engine_rs/crates/ce-core/src \
    -p packages/circadian_engine_rs/crates/ce-verify/src \
    -p packages/circadian_engine_rs/crates/ce-solver/src \
    -p packages/circadian_engine_rs/crates/ce-ffi/src \
    -p packages/circadian_engine_rs/crates/ce-cli/src \
    -X "**/kani_proofs.rs" \
    -O json | python3 -c '
import json, sys
max_cc = int(sys.argv[1])
violations = []
def walk(node, path):
    metrics = node.get("metrics", {})
    cc = metrics.get("cyclomatic", {}).get("max", 0)
    if node.get("kind") == "function" and cc > max_cc:
        violations.append((path, node.get("name", "<anon>"), cc))
    for child in node.get("spaces", []):
        walk(child, path)
for line in sys.stdin:
    line = line.strip()
    if not line:
        continue
    doc = json.loads(line)
    walk(doc, doc.get("name", "<unknown>"))
if violations:
    for path, name, cc in violations:
        print(f"FAIL: {path}::{name} cyclomatic={cc} > {max_cc}", file=sys.stderr)
    sys.exit(1)
' "${MAX_ENGINE_COMPLEXITY:-10}"
fi

if command -v dart >/dev/null 2>&1; then
  exec dart run tool/complexity_check.dart \
    --max="${MAX_COMPLEXITY:-15}" \
    --max-engine="${MAX_ENGINE_COMPLEXITY:-10}" \
    --paths="${PATHS}"
fi
