#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DELTA="1e-4"
DREAL_IMAGE="${DREAL_IMAGE:-dreal/dreal4:latest}"

run_smt() {
  local smt_file="$1"
  if command -v dreal >/dev/null 2>&1; then
    dreal --precision "$DELTA" "$smt_file"
  elif command -v docker >/dev/null 2>&1; then
    docker run --rm -v "$SCRIPT_DIR:/work" -w /work "$DREAL_IMAGE" \
      dreal --precision "$DELTA" "$(basename "$smt_file")"
  else
    echo "error: neither 'dreal' nor 'docker' is available on PATH" >&2
    exit 1
  fi
}

for f in "$SCRIPT_DIR/rk4_error_bound.smt2" "$SCRIPT_DIR/amplitude_floor_check.smt2"; do
  echo "Running dReal on $(basename "$f")..."
  out="$(run_smt "$f")"
  echo "$out"
  if echo "$out" | grep -Eq '^(delta-)?sat([[:space:]]|$)'; then
    echo "error: solver returned sat/delta-sat for $f" >&2
    exit 1
  fi
  if ! echo "$out" | grep -Eq '^unsat([[:space:]]|$)'; then
    echo "error: expected exact 'unsat' line for $f" >&2
    exit 1
  fi
done

echo "All dReal checks returned unsat (delta=$DELTA)."
