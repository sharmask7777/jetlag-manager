#!/usr/bin/env bash
# Android device E2E: build + install the debug APK, optionally run the
# flutter integration journey, then run Maestro flows.
#
# Env:
#   E2E_SUITE       smoke | full | ocr | all | none   (default: smoke;
#                                         ocr = opt-in OCR sample pool, not
#                                         part of `all`; none =
#                                         build/install/integration only)
#   E2E_INTEGRATION 1 | 0                (default: 1; set 0 for the fast PR
#                                         Maestro-smoke gate)
#   E2E_SKIP_BUILD  1 | 0                (default: 0; set 1 to install a
#                                         prebuilt app-debug.apk, e.g. CI)
#   NOTIF_DELIVERY_ANDROID 1             after the wholesale leg, also run
#                                         notification_delivery_test.dart
#                                         as a dedicated single-file step
#                                         (grant immediately beforehand).
#                                         Canonical proof remains
#                                         scripts/verify_notifications.sh.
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
# The OCR suite is about native OCR on the simulator/emulator; the Dart
# integration journey is not part of it unless explicitly asked for.
if [[ "${SUITE}" == "ocr" && -z "${E2E_INTEGRATION:-}" ]]; then
  RUN_INTEGRATION=0
fi
SKIP_BUILD="${E2E_SKIP_BUILD:-0}"
APK="build/app/outputs/flutter-apk/app-debug.apk"
mkdir -p build/e2e

if [[ "${SKIP_BUILD}" != "1" || "${RUN_INTEGRATION}" == "1" ]]; then
  command -v flutter >/dev/null 2>&1 || { echo "flutter is not on PATH" >&2; exit 1; }
fi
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

echo "==> install debug APK"
if [[ "${SKIP_BUILD}" == "1" ]]; then
  if [[ ! -f "${APK}" ]]; then
    echo "E2E_SKIP_BUILD=1 but prebuilt APK not found: ${APK}" >&2
    exit 1
  fi
  echo "e2e_android: reusing prebuilt ${APK}"
else
  # Gradle plugin/artifact downloads flake occasionally on CI networks
  # ("Repository Gradle Central Plugin Repository is disabled due to earlier
  # error"); one retry absorbs the transient without masking real failures.
  if ! flutter build apk --debug; then
    echo "e2e_android: build attempt 1 failed; retrying once"
    flutter build apk --debug
  fi
fi
adb -s "${DEVICE_ID}" install -r "${APK}"
# Pre-grant notifications (Task 4): a fresh install's first generate now
# intercepts at the permission explainer (v1.0.1). Granting up front keeps
# the Maestro/integration journeys on the generate_confirm path; the flows
# also tolerate the explainer via optional taps. Grant survives -r installs,
# and the reinstall below re-grants in case the test-variant install resets it.
adb -s "${DEVICE_ID}" shell pm grant com.jetlagmanager.jetlag_manager android.permission.POST_NOTIFICATIONS || true
# Exact-alarm grant, mirrored EXACTLY from scripts/verify_notifications.sh
# and FAIL-LOUD (no || true). NOTE: this grant does NOT make the delivery
# test wholesale-safe — flutter test's per-file reinstall resets appops
# (retained wholesale log: exactAlarms=false, inexact batch, seek lag
# 67.6s). notification_delivery_test.dart is therefore EXCLUDED from the
# wholesale glob below and runs only via the dedicated
# NOTIF_DELIVERY_ANDROID=1 step (grant immediately before the single-file
# invocation) or scripts/verify_notifications.sh, the canonical proof.
adb -s "${DEVICE_ID}" shell appops set --uid com.jetlagmanager.jetlag_manager SCHEDULE_EXACT_ALARM allow

if [[ "${RUN_INTEGRATION}" == "1" ]]; then
  echo "==> integration_test (real app journey; notification_delivery excluded, see comment)"
  # Bash-3-compatible enumeration (stock macOS /bin/bash is 3.2; no bash4
  # array-read builtins — same constraint as scripts/e2e_ios.sh).
  INTEGRATION_TESTS=()
  for f in integration_test/*_test.dart; do
    [[ "${f}" == *notification_delivery_test.dart ]] && continue
    INTEGRATION_TESTS+=("${f}")
  done
  flutter test "${INTEGRATION_TESTS[@]}" -d "${DEVICE_ID}" 2>&1 | tee build/e2e/integration-android.log
  if [[ "${NOTIF_DELIVERY_ANDROID:-0}" == "1" ]]; then
    echo "==> notification_delivery_test (dedicated step; grant immediately before single-file run)"
    adb -s "${DEVICE_ID}" shell pm grant com.jetlagmanager.jetlag_manager android.permission.POST_NOTIFICATIONS
    adb -s "${DEVICE_ID}" shell appops set --uid com.jetlagmanager.jetlag_manager SCHEDULE_EXACT_ALARM allow
    flutter test integration_test/notification_delivery_test.dart -d "${DEVICE_ID}" 2>&1 | tee build/e2e/notification-delivery-android.log
  fi
  echo "==> reinstall real APK (integration_test overwrote it)"
  adb -s "${DEVICE_ID}" install -r "${APK}"
# Pre-grant notifications (Task 4): a fresh install's first generate now
# intercepts at the permission explainer (v1.0.1). Granting up front keeps
# the Maestro/integration journeys on the generate_confirm path; the flows
# also tolerate the explainer via optional taps. Grant survives -r installs,
# and the reinstall below re-grants in case the test-variant install resets it.
adb -s "${DEVICE_ID}" shell pm grant com.jetlagmanager.jetlag_manager android.permission.POST_NOTIFICATIONS || true
# Exact-alarm grant, mirrored EXACTLY from scripts/verify_notifications.sh
# and FAIL-LOUD (no || true). Wholesale delivery-proof safety does NOT come
# from this grant (per-file reinstall resets appops — see first install
# site); notification_delivery_test.dart is excluded from wholesale there
# and runs dedicated-only. This grant keeps exact-alarm state correct for
# the installed app the Maestro flows drive.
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
  ocr)
    run_flow .maestro/ocr_samples.yaml \
      build/e2e/maestro-ocr-android.xml build/e2e/maestro-ocr-android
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
    echo "unknown E2E_SUITE=${SUITE} (smoke|full|visual|ocr|all|none)" >&2
    exit 1
    ;;
esac

echo "==> Android SHA-256 golden smoke check"
unzip -l "${APK}" | grep -E "(ce_ffi|circadian_engine).*\.so" >/dev/null || { echo "circadian_engine native library missing from ${APK}" >&2; exit 1; }
if [[ -f integration_test/golden_sha256_smoke_test.dart ]]; then
  flutter test integration_test/golden_sha256_smoke_test.dart -d "${DEVICE_ID}" 2>&1 | tee build/e2e/golden-sha256-android.log
fi

echo "✓ e2e_android (${SUITE}) passed; artifacts in build/e2e/"
