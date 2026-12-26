#!/usr/bin/env bash
# Installs the pinned Verus release for Linux x86_64.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../formal/toolchain-versions.env
. "$ROOT/formal/toolchain-versions.env"

if [[ -z "${VERUS_VERSION:-}" ]]; then
  echo "VERUS_VERSION is not pinned in formal/toolchain-versions.env" >&2
  exit 1
fi
# Asset naming follows the Verus release convention (verus-<version>-x86-linux.zip
# under the release/<version> tag). It has not been confirmed against the pinned
# release offline; adjust here if the published asset differs.
URL="https://github.com/verus-lang/verus/releases/download/release%2F${VERUS_VERSION}/verus-${VERUS_VERSION}-x86-linux.zip"

if [[ "${1:-}" == "--check" ]]; then
  echo "$URL"
  exit 0
fi

DEST="$ROOT/.tools/verus"
mkdir -p "$ROOT/.tools"
curl -sSfL "$URL" -o /tmp/verus.zip
unzip -q -o /tmp/verus.zip -d "$DEST"
# The archive may nest the distribution one directory deep; expose the actual
# directory containing the `verus` executable rather than guessing the layout.
VERUS_BIN="$(find "$DEST" -type f -name verus -perm -u+x -print -quit)"
if [[ -z "$VERUS_BIN" ]]; then
  echo "could not find the verus executable under $DEST" >&2
  exit 1
fi
echo "$(dirname "$VERUS_BIN")" >> "${GITHUB_PATH:-/dev/null}"
