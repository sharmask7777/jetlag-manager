#!/usr/bin/env bash
# Android device E2E: build + install the debug APK, optionally run the
# flutter integration journey, then run Maestro flows.
#
# Env:
#   E2E_SUITE       smoke | full | all | none   (default: smoke; none =
#                                         build/install/integration only)
#   E2E_INTEGRATION 1 | 0                (default: 1; set 0 for the fast PR
#                                         Maestro-smoke gate)
#   ANDROID_DEVICE_ID <adb serial>       (default: first attached device)
#
# Artifacts land in build/e2e/ (JUnit XML + Maestro output dirs + logs);
# CI uploads them with if: always().
#
# NOTE: `flutter test integration_test` installs its own test-variant APK
# over the real one, so the real debug APK is re-installed before Maestro.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}"

export PATH="${HOME}/flutter/bin:${HOME}/Library/Android/sdk/platform-tools:${HOME}/Library/Android/sdk/emulator:${PATH}"

SUITE="${E2E_SUITE:-smoke}"
RUN_INTEGRATION="${E2E_INTEGRATION:-1}"
APK="build/app/outputs/flutter-apk/app-debug.apk"
mkdir -p build/e2e

command -v flutter >/dev/null 2>&1 || { echo "flutter is not on PATH" >&2; exit 1; }
command -v adb >/dev/null 2>&1 || { echo "adb is not on PATH" >&2; exit 1; }
command -v maestro >/dev/null 2>&1 || { echo "maestro is not on PATH" >&2; exit 1; }

DEVICE_ID="${ANDROID_DEVICE_ID:-}"
if [[ -z "${DEVICE_ID}" ]]; then
  DEVICE_ID="$(adb devices | awk 'NR > 1 && $2 == "device" { print $1; exit }')"
fi
if [[ -z "${DEVICE_ID}" ]]; then
  echo "no Android device/emulator attached (adb devices)" >&2
  exit 1
fi
echo "e2e_android: device=${DEVICE_ID} suite=${SUITE} integration=${RUN_INTEGRATION}"

echo "==> build + install debug APK"
# Gradle plugin/artifact downloads flake occasionally on CI networks
# ("Repository Gradle Central Plugin Repository is disabled due to earlier
# error"); one retry absorbs the transient without masking real failures.
if ! flutter build apk --debug; then
  echo "e2e_android: build attempt 1 failed; retrying once"
  flutter build apk --debug
fi
adb -s "${DEVICE_ID}" install -r "${APK}"
# Pre-grant notifications (Task 4): a fresh install's first generate now
# intercepts at the permission explainer (v1.0.1). Granting up front keeps
# the Maestro/integration journeys on the generate_confirm path; the flows
# also tolerate the explainer via optional taps. Grant survives -r installs,
# and the reinstall below re-grants in case the test-variant install resets it.
adb -s "${DEVICE_ID}" shell pm grant com.jetlagmanager.jetlag_manager android.permission.POST_NOTIFICATIONS || true
# Exact-alarm grant, mirrored EXACTLY from scripts/verify_notifications.sh
# and FAIL-LOUD (no || true): the wholesale integration_test run includes
# notification_delivery_test.dart, whose bounded delivery poll requires
# deterministic exact alarms (its header documents this). Without the
# grant the emulator batches inexact alarms and that test flakes/times out.
adb -s "${DEVICE_ID}" shell appops set --uid com.jetlagmanager.jetlag_manager SCHEDULE_EXACT_ALARM allow

if [[ "${RUN_INTEGRATION}" == "1" ]]; then
  echo "==> integration_test (real app journey)"
  flutter test integration_test -d "${DEVICE_ID}" 2>&1 | tee build/e2e/integration-android.log
  echo "==> reinstall real APK (integration_test overwrote it)"
  adb -s "${DEVICE_ID}" install -r "${APK}"
# Pre-grant notifications (Task 4): a fresh install's first generate now
# intercepts at the permission explainer (v1.0.1). Granting up front keeps
# the Maestro/integration journeys on the generate_confirm path; the flows
# also tolerate the explainer via optional taps. Grant survives -r installs,
# and the reinstall below re-grants in case the test-variant install resets it.
adb -s "${DEVICE_ID}" shell pm grant com.jetlagmanager.jetlag_manager android.permission.POST_NOTIFICATIONS || true
# Exact-alarm grant, mirrored EXACTLY from scripts/verify_notifications.sh
# and FAIL-LOUD (no || true): the wholesale integration_test run includes
# notification_delivery_test.dart, whose bounded delivery poll requires
# deterministic exact alarms (its header documents this). Without the
# grant the emulator batches inexact alarms and that test flakes/times out.
adb -s "${DEVICE_ID}" shell appops set --uid com.jetlagmanager.jetlag_manager SCHEDULE_EXACT_ALARM allow
fi

run_flow() {
  local flow="$1" junit="$2" outdir="$3"
  echo "==> maestro ${flow}"
  maestro test "${flow}" \
    --udid "${DEVICE_ID}" \
    --format JUNIT --output "${junit}" \
    --test-output-dir "${outdir}"
}

case "${SUITE}" in
  none)
    echo "==> suite=none: build/install/integration only, no Maestro flows"
    ;;
  smoke)
    run_flow .maestro/smoke_onboarding_to_plan.yaml \
      build/e2e/maestro-smoke-android.xml build/e2e/maestro-smoke-android
    ;;
  full)
    run_flow .maestro/full_timeline_tz.yaml \
      build/e2e/maestro-full-android.xml build/e2e/maestro-full-android
    ;;
  visual)
    run_flow .maestro/visual_plan.yaml \
      build/e2e/maestro-visual-android.xml build/e2e/maestro-visual-android
    ;;
  all)
    run_flow .maestro/smoke_onboarding_to_plan.yaml \
      build/e2e/maestro-smoke-android.xml build/e2e/maestro-smoke-android
    run_flow .maestro/full_timeline_tz.yaml \
      build/e2e/maestro-full-android.xml build/e2e/maestro-full-android
    run_flow .maestro/visual_plan.yaml \
      build/e2e/maestro-visual-android.xml build/e2e/maestro-visual-android
    ;;
  *)
    echo "unknown E2E_SUITE=${SUITE} (smoke|full|all)" >&2
    exit 1
    ;;
esac

echo "✓ e2e_android (${SUITE}) passed; artifacts in build/e2e/"
