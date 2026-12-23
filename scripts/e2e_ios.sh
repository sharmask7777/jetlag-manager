#!/usr/bin/env bash
# iOS simulator E2E: build + install the simulator app, optionally run the
# flutter integration journey, then run Maestro flows (.maestro/ios/).
#
# Env:
#   E2E_SUITE       smoke | full | visual | ocr | all   (default: smoke;
#                                         ocr = opt-in OCR sample pool, not
#                                         part of `all`)
#   E2E_INTEGRATION 1 | 0                (default: 1)
#   NOTIF_DELIVERY_IOS 1                 also run the dedicated
#                                         notification-delivery leg (requires
#                                         an authorized sim; see below)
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
# Notification permission (Task 4): `xcrun simctl privacy` has no
# notifications service (calendar/contacts/location/photos/motion/... only),
# so there is no CLI grant for the simulator — authorization persists
# per-app across installs in the sim, and on a never-authorized sim the OS
# prompt appears when the generation-time explainer is allowed. The Maestro
# flows tolerate both (optional explainer-Allow and system-Allow taps) and
# the integration journey's generation path fails open. If a run ever hangs
# on the system prompt, allow it once by hand in the Simulator GUI; the sim
# remembers the choice for that app identity.
#
# Artifacts land in build/e2e/.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}"

export PATH="${HOME}/flutter/bin:${HOME}/Library/Android/sdk/platform-tools:${PATH}"

SUITE="${E2E_SUITE:-smoke}"
RUN_INTEGRATION="${E2E_INTEGRATION:-1}"
# The OCR suite is about native OCR on the simulator/emulator; the Dart
# integration journey is not part of it unless explicitly asked for.
if [[ "${SUITE}" == "ocr" && -z "${E2E_INTEGRATION:-}" ]]; then
  RUN_INTEGRATION=0
fi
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
  visual)
    run_flow .maestro/ios/visual_plan.yaml \
      build/e2e/maestro-visual-ios.xml build/e2e/maestro-visual-ios
    ;;
  ocr)
    run_flow .maestro/ios/ocr_samples.yaml \
      build/e2e/maestro-ocr-ios.xml build/e2e/maestro-ocr-ios
    ;;
  all)
    run_flow .maestro/ios/smoke_onboarding_to_plan.yaml \
      build/e2e/maestro-smoke-ios.xml build/e2e/maestro-smoke-ios
    run_flow .maestro/ios/full_timeline_tz.yaml \
      build/e2e/maestro-full-ios.xml build/e2e/maestro-full-ios
    run_flow .maestro/ios/visual_plan.yaml \
      build/e2e/maestro-visual-ios.xml build/e2e/maestro-visual-ios
    ;;
  *)
    echo "unknown E2E_SUITE=${SUITE} (smoke|full|visual|ocr|all)" >&2
    exit 1
    ;;
esac

# Integration runs LAST: `flutter test integration_test` installs its own
# test-variant app over the real one, and Maestro's clearState
# uninstall/reinstall can then capture that variant (blank surface, main()
# never runs — diagnosed via runner logs in CI). Maestro-first avoids the
# reinstall dance entirely.
#
# notification_delivery_test.dart is EXCLUDED from the wholesale glob
# (Task 4 fix round 1): it is a real-delivery timing proof whose OS-pending
# assertions require a pre-authorized sim, and no pre-authorization
# mechanism exists on a fresh sim — verified 2026-12-15: `simctl privacy`
# has no notifications service and the sim's TCC.db has no notification
# service either (authorization lives in SpringBoard/UNUserNotification-
# Center state behind a GUI prompt). On a notDetermined sim nothing is
# delivered and the test fails at its OS-pending assert. It runs only via
# the dedicated NOTIF_DELIVERY_IOS=1 step below, against a sim where the
# app was authorized once beforehand — the verified local recipe (Task 4
# fix round 1): install the signed simulator app, drive it once through
# generate → explainer Allow → system Allow with Maestro (authorization
# persists for the bundle id into the flutter-test upgrade install), then
# run the dedicated step. There is no CLI shortcut; the recipe is manual
# because the wholesale CI leg must stay deterministic on fresh sims.
# Android needs no such exclusion: pm grant + appops
# (scripts/e2e_android.sh / verify_notifications.sh) pre-authorize fully.
if [[ "${RUN_INTEGRATION}" == "1" ]]; then
  echo "==> integration_test (real app journey; notification_delivery excluded, see comment)"
  # Bash-3-compatible enumeration: stock macOS /bin/bash is 3.2, where
  # bash4 array-read builtins do not exist (rc127 killed this leg in review).
  INTEGRATION_TESTS=()
  for f in integration_test/*_test.dart; do
    [[ "${f}" == *notification_delivery_test.dart ]] && continue
    INTEGRATION_TESTS+=("${f}")
  done
  flutter test "${INTEGRATION_TESTS[@]}" -d "${SIM_UDID}" 2>&1 | tee build/e2e/integration-ios.log
  if [[ "${NOTIF_DELIVERY_IOS:-0}" == "1" ]]; then
    echo "==> notification_delivery_test (dedicated step; requires authorized sim — see comment above)"
    flutter test integration_test/notification_delivery_test.dart -d "${SIM_UDID}" 2>&1 | tee build/e2e/notification-delivery-ios.log
  fi
fi

echo "✓ e2e_ios (${SUITE}) passed; artifacts in build/e2e/"
