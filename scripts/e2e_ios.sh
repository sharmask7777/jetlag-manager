#!/usr/bin/env bash
# iOS simulator E2E: build + install the simulator app, optionally run the
# flutter integration journey, then run Maestro flows (.maestro/ios/).
#
# Env:
#   E2E_SUITE       smoke | full | all   (default: smoke)
#   E2E_INTEGRATION 1 | 0                (default: 1)
#   SIM_UDID <udid>                      (default: first booted iPhone sim;
#                                         boots "iPhone 17" if none booted)
#
# IMPORTANT: the app is built SIGNED (ad-hoc for simulator), NOT with
# --no-codesign. A --no-codesign build has no application-identifier
# entitlement, so Keychain SecItemAdd fails with errSecMissingEntitlement
# (-34018) and the encrypted DB open blocks app launch (found by the Task 14
# Maestro iOS run). Signed simulator builds (flutter run / flutter test /
# plain flutter build ios --simulator) work.
#
# Artifacts land in build/e2e/.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}"

export PATH="${HOME}/flutter/bin:${HOME}/Library/Android/sdk/platform-tools:${PATH}"

SUITE="${E2E_SUITE:-smoke}"
RUN_INTEGRATION="${E2E_INTEGRATION:-1}"
APP="build/ios/iphonesimulator/Runner.app"
mkdir -p build/e2e

command -v flutter >/dev/null 2>&1 || { echo "flutter is not on PATH" >&2; exit 1; }
command -v xcrun >/dev/null 2>&1 || { echo "xcrun is not available (macOS/Xcode required)" >&2; exit 1; }
command -v maestro >/dev/null 2>&1 || { echo "maestro is not on PATH" >&2; exit 1; }

SIM_UDID="${SIM_UDID:-}"
if [[ -z "${SIM_UDID}" ]]; then
  SIM_UDID="$(xcrun simctl list devices booted 2>/dev/null | grep iPhone | grep -oE '\([0-9A-Fa-f-]{36}\)' | tr -d '()' | head -1 || true)"
fi
if [[ -z "${SIM_UDID}" ]]; then
  echo "==> no booted simulator; booting iPhone 17 (or first available iPhone)"
  xcrun simctl boot "iPhone 17" 2>/dev/null || true
  SIM_UDID="$(xcrun simctl list devices booted 2>/dev/null | grep iPhone | grep -oE '\([0-9A-Fa-f-]{36}\)' | tr -d '()' | head -1 || true)"
fi
if [[ -z "${SIM_UDID}" ]]; then
  echo "no iOS simulator available (xcrun simctl list devices)" >&2
  exit 1
fi
echo "e2e_ios: sim=${SIM_UDID} suite=${SUITE} integration=${RUN_INTEGRATION}"

echo "==> build simulator app (signed; see header note)"
flutter build ios --simulator --debug

echo "==> install"
xcrun simctl install "${SIM_UDID}" "${APP}"

run_flow() {
  local flow="$1" junit="$2" outdir="$3"
  echo "==> maestro ${flow}"
  if ! maestro test "${flow}" \
    --udid "${SIM_UDID}" \
    --format JUNIT --output "${junit}" \
    --test-output-dir "${outdir}"; then
    # Runner-process log is the only place a pre-runApp bootstrap hang (blank
    # surface, no Dart exception) leaves evidence; capture it for CI triage.
    xcrun simctl spawn "${SIM_UDID}" log show --last 10m \
      --predicate 'process == "Runner"' > build/e2e/ios-runner.log 2>&1 || true
    echo "e2e_ios: wrote build/e2e/ios-runner.log"
    return 1
  fi
}

case "${SUITE}" in
  smoke)
    run_flow .maestro/ios/smoke_onboarding_to_plan.yaml \
      build/e2e/maestro-smoke-ios.xml build/e2e/maestro-smoke-ios
    ;;
  full)
    run_flow .maestro/ios/full_timeline_tz.yaml \
      build/e2e/maestro-full-ios.xml build/e2e/maestro-full-ios
    ;;
  all)
    run_flow .maestro/ios/smoke_onboarding_to_plan.yaml \
      build/e2e/maestro-smoke-ios.xml build/e2e/maestro-smoke-ios
    run_flow .maestro/ios/full_timeline_tz.yaml \
      build/e2e/maestro-full-ios.xml build/e2e/maestro-full-ios
    ;;
  *)
    echo "unknown E2E_SUITE=${SUITE} (smoke|full|all)" >&2
    exit 1
    ;;
esac

# Integration runs LAST: `flutter test integration_test` installs its own
# test-variant app over the real one, and Maestro's clearState
# uninstall/reinstall can then capture that variant (blank surface, main()
# never runs — diagnosed via runner logs in CI). Maestro-first avoids the
# reinstall dance entirely.
if [[ "${RUN_INTEGRATION}" == "1" ]]; then
  echo "==> integration_test (real app journey)"
  flutter test integration_test -d "${SIM_UDID}" 2>&1 | tee build/e2e/integration-ios.log
fi

echo "✓ e2e_ios (${SUITE}) passed; artifacts in build/e2e/"
