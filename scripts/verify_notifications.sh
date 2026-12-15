#!/usr/bin/env bash
# On-device notification DELIVERY verification (Android only).
#
# Proves the rolling scheduler's notifications actually POST on a real
# Android emulator, not merely that they schedule: builds+installs the
# debug APK, pre-grants POST_NOTIFICATIONS + SCHEDULE_EXACT_ALARM, runs
# integration_test/notification_delivery_test.dart (real gateway, real
# clock, manufactured near-future blocks), and captures
# `dumpsys notification` before, during (poll), and after the trigger
# window into build/notification-evidence/. Exits nonzero unless the
# posted shade state contains our titles ('Seek light',
# 'Avoid bright light', 'Light avoidance soon') AND the in-process test
# observed the ids leaving the OS pending list.
#
# Evidence contract (the actual gate in check_posted below): API 37 dumpsys
# redacts title strings (`android.title=String [length=N]`), so posted-state
# proof correlates the test-logged OS ids (NOTIF_IDS line) with the dumpsys
# NotificationRecord line that carries ALL of: our package, that id
# (tag=null), and channel=jetlag_alerts — plus the record's exact title
# length ('Seek light'=10, 'Avoid bright light'=18,
# 'Light avoidance soon'=20). The before-baseline must contain NO records
# for our package (stale shade entries fail the run; the app is force-
# stopped after install to clear them). The in-process test cleans up by
# canceling still-pending ids only; already-posted notifications stay in
# the shade, so the after-run capture still sees them.
#
# iOS limits (why this script is Android-only): the iOS simulator has no
# `dumpsys notification` equivalent and no reliable CLI to assert what
# UNUserNotificationCenter posted/presented; `simctl` cannot grant the
# notification authorization (the OS prompt needs a GUI tap). The same
# integration test runs on the iOS sim (see scripts/e2e_ios.sh notes and
# the Task 4 report for exactly what was proven there: pending-list +
# fired-transition observation, best-effort log/screenshot capture), but
# posted-state evidence is an Android-only assertion by platform design.
#
# Env:
#   ANDROID_DEVICE_ID <adb serial>  (default: first attached device, else
#                                    boot the first available AVD headless;
#                                    prefers Medium_Phone_API_37*)
#   SKIP_BUILD=1                    reuse an already-installed debug APK
#
# Artifacts: build/notification-evidence/ (dumpsys-before/poll-*/after,
# logcat.txt, integration log).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}"

export PATH="${HOME}/flutter/bin:${HOME}/Library/Android/sdk/platform-tools:${HOME}/Library/Android/sdk/emulator:${PATH}"

PKG="com.jetlagmanager.jetlag_manager"
EVIDENCE="build/notification-evidence"
mkdir -p "${EVIDENCE}"
# Rerun hygiene: stale poll captures from a previous run must never satisfy
# this run's posted-state gate.
rm -f "${EVIDENCE}"/dumpsys-poll-*.txt

command -v flutter >/dev/null 2>&1 || { echo "flutter is not on PATH" >&2; exit 1; }
command -v adb >/dev/null 2>&1 || { echo "adb is not on PATH" >&2; exit 1; }
command -v emulator >/dev/null 2>&1 || { echo "emulator is not on PATH" >&2; exit 1; }

pick_device() {
  adb devices | awk 'NR > 1 && $2 == "device" { print $1; exit }'
}

DEVICE_ID="${ANDROID_DEVICE_ID:-}"
if [[ -z "${DEVICE_ID}" ]]; then
  DEVICE_ID="$(pick_device || true)"
fi
if [[ -z "${DEVICE_ID}" ]]; then
  AVD="$(emulator -list-avds 2>/dev/null | grep -E '^Medium_Phone_API_37' | head -1 || true)"
  if [[ -z "${AVD}" ]]; then
    AVD="$(emulator -list-avds 2>/dev/null | head -1 || true)"
  fi
  if [[ -z "${AVD}" ]]; then
    echo "no attached device and no emulator AVD available (emulator -list-avds)" >&2
    exit 1
  fi
  echo "verify_notifications: booting AVD ${AVD} headless"
  nohup emulator -avd "${AVD}" -no-window -no-audio -no-snapshot-save \
    > "${EVIDENCE}/emulator.log" 2>&1 &
  deadline=$((SECONDS + 300))
  while [[ "${SECONDS}" -lt "${deadline}" ]]; do
    DEVICE_ID="$(pick_device || true)"
    if [[ -n "${DEVICE_ID}" ]]; then
      boot_completed="$(adb -s "${DEVICE_ID}" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r' || true)"
      if [[ "${boot_completed}" == "1" ]]; then
        break
      fi
    fi
    sleep 5
  done
fi
if [[ -z "${DEVICE_ID}" ]]; then
  echo "no usable Android device/emulator after boot attempt" >&2
  exit 1
fi
boot_completed="$(adb -s "${DEVICE_ID}" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r' || true)"
if [[ "${boot_completed}" != "1" ]]; then
  echo "waiting for ${DEVICE_ID} to finish booting..."
  adb -s "${DEVICE_ID}" wait-for-device
  deadline=$((SECONDS + 300))
  while [[ "${SECONDS}" -lt "${deadline}" ]]; do
    boot_completed="$(adb -s "${DEVICE_ID}" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r' || true)"
    [[ "${boot_completed}" == "1" ]] && break
    sleep 5
  done
fi
echo "verify_notifications: device=${DEVICE_ID} boot_completed=${boot_completed}"

# Keep the device awake for the timed trigger window.
adb -s "${DEVICE_ID}" shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
adb -s "${DEVICE_ID}" shell svc power stayon true >/dev/null 2>&1 || true
adb -s "${DEVICE_ID}" shell settings put system screen_off_timeout 1800000 >/dev/null 2>&1 || true

echo "==> build + install debug APK"
APK="build/app/outputs/flutter-apk/app-debug.apk"
if [[ "${SKIP_BUILD:-0}" != "1" ]]; then
  if ! flutter build apk --debug; then
    echo "verify_notifications: build attempt 1 failed; retrying once"
    flutter build apk --debug
  fi
fi
adb -s "${DEVICE_ID}" install -r "${APK}"

# Pre-grants (deterministic scheduling instead of first-run explainer/OS prompts):
#  - POST_NOTIFICATIONS: without it Android silently drops posted alerts.
#  - SCHEDULE_EXACT_ALARM via appops: the in-process timing assertions need
#    exact alarms; the emulator otherwise lacks the grant and Android batches
#    inexact alarms (README exact-alarm fallback note).
echo "==> pm grant POST_NOTIFICATIONS + appops SCHEDULE_EXACT_ALARM"
adb -s "${DEVICE_ID}" shell pm grant "${PKG}" android.permission.POST_NOTIFICATIONS || true
# Fail-loud (no || true): without exact alarms Android batches inexact
# alarms and the delivery test's bounded poll times out spuriously — a
# grant failure must abort here, not masquerade as a delivery failure.
adb -s "${DEVICE_ID}" shell appops set --uid "${PKG}" SCHEDULE_EXACT_ALARM allow
adb -s "${DEVICE_ID}" shell dumpsys package "${PKG}" | grep -E "POST_NOTIFICATIONS|SCHEDULE_EXACT_ALARM" | head -5 || true

adb -s "${DEVICE_ID}" logcat -c >/dev/null 2>&1 || true
# Clear any stale posted notifications from a previous run's shade (posted
# notifications survive reinstalls), so the baseline below proves absence.
adb -s "${DEVICE_ID}" shell am force-stop "${PKG}" >/dev/null 2>&1 || true
echo "==> dumpsys before (baseline: NO records for our package allowed)"
adb -s "${DEVICE_ID}" shell dumpsys notification > "${EVIDENCE}/dumpsys-before.txt" 2>&1 || true
if grep -q "pkg=${PKG}" "${EVIDENCE}/dumpsys-before.txt"; then
  echo "FAIL: baseline dumpsys already contains records for ${PKG} (stale shade from a previous run?)" >&2
  grep -n "pkg=${PKG}" "${EVIDENCE}/dumpsys-before.txt" | head -3 >&2
  exit 1
fi
echo "baseline clean: no ${PKG} records before the run"

echo "==> integration test (real gateway delivery leg)"
TEST_LOG="${EVIDENCE}/integration.log"
set +e
flutter test integration_test/notification_delivery_test.dart -d "${DEVICE_ID}" 2>&1 | tee "${TEST_LOG}" &
TEST_PID=$!
poll_n=0
while kill -0 "${TEST_PID}" 2>/dev/null; do
  sleep 10
  poll_n=$((poll_n + 1))
  adb -s "${DEVICE_ID}" shell dumpsys notification \
    > "${EVIDENCE}/dumpsys-poll-$(printf '%03d' "${poll_n}").txt" 2>&1 || true
  # Keep vsync alive for the test's pump() calls: a sleeping screen stops
  # frame production and the live binding's pump future never completes
  # (observed on device: tap-phase pump hung after the long poll window).
  adb -s "${DEVICE_ID}" shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
done
wait "${TEST_PID}"
TEST_RC=$?
set -e
echo "verify_notifications: integration test rc=${TEST_RC}"

echo "==> dumpsys after + logcat"
adb -s "${DEVICE_ID}" shell dumpsys notification > "${EVIDENCE}/dumpsys-after.txt" 2>&1 || true
adb -s "${DEVICE_ID}" logcat -d > "${EVIDENCE}/logcat.txt" 2>&1 || true

fail=0
if [[ "${TEST_RC}" -ne 0 ]]; then
  echo "FAIL: integration test exited ${TEST_RC} (see ${TEST_LOG})" >&2
  fail=1
fi
# Posted-state proof: correlate test-logged OS ids with dumpsys records.
# API 37 redacts title text to `android.title=String [length=N]`; check the
# exact title lengths for the three production titles.
seek_id="$(grep -o 'seekStart=[0-9]*' "${TEST_LOG}" | head -1 | cut -d= -f2 || true)"
avoid_id="$(grep -o 'avoidStart=[0-9]*' "${TEST_LOG}" | head -1 | cut -d= -f2 || true)"
prealert_id="$(grep -o 'preAlert=[0-9]*' "${TEST_LOG}" | head -1 | cut -d= -f2 || true)"
check_posted() {
  local expect_id="$1" expect_len="$2" expect_title="$3"
  if [[ -z "${expect_id}" ]]; then
    echo "FAIL: no OS id logged for '${expect_title}'" >&2
    fail=1
    return
  fi
  for f in "${EVIDENCE}/dumpsys-after.txt" "${EVIDENCE}"/dumpsys-poll-*.txt; do
    [[ -f "${f}" ]] || continue
    if awk -v id="${expect_id}" -v len="${expect_len}" -v pkg="${PKG}" '
        /NotificationRecord\(/ {
          rec = (index($0, "pkg=" pkg) > 0) && (index($0, "id=" id " tag=null") > 0) \
                && (index($0, "channel=jetlag_alerts") > 0)
        }
        rec && index($0, "android.title=String [length=" len "]") > 0 { found = 1 }
        END { exit(found ? 0 : 1) }' "${f}"; then
      echo "POSTED evidence: '${expect_title}' id=${expect_id} titleLength=${expect_len} in ${f}"
      return
    fi
  done
  echo "FAIL: posted notification '${expect_title}' (id=${expect_id} titleLength=${expect_len}) not observed in any dumpsys capture" >&2
  fail=1
}
check_posted "${seek_id}" 10 "Seek light"
check_posted "${avoid_id}" 18 "Avoid bright light"
check_posted "${prealert_id}" 20 "Light avoidance soon"
for marker in "NOTIF_DELIVERED seekStart" "NOTIF_DELIVERED avoidStart" "NOTIF_DELIVERED preAlert"; do
  if grep -Fq "${marker}" "${TEST_LOG}"; then
    echo "DELIVERY evidence: ${marker}"
    grep -F "${marker}" "${TEST_LOG}" | head -1
  else
    echo "FAIL: missing '${marker}' in integration log" >&2
    fail=1
  fi
done

if [[ "${fail}" -ne 0 ]]; then
  echo "verify_notifications: FAIL — evidence in ${EVIDENCE}/" >&2
  exit 1
fi
echo "✓ verify_notifications passed; evidence in ${EVIDENCE}/"
