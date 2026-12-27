#!/usr/bin/env bash
# Runs the Maestro flows in .maestro/ against a release APK on the running
# emulator. Fails if the app crashes or stops responding, or if a flow fails
# twice: one retry absorbs a slow emulator, and a crash is never retried.
#
# Usage: tool/ci/core-check.sh <app.apk> <application-id>
set -uo pipefail

APK="${1:?path to the APK is required}"
APP_ID="${2:?application id is required}"
OUT=core-check
mkdir -p "$OUT"
export MAESTRO_CLI_NO_ANALYTICS=1 MAESTRO_DRIVER_STARTUP_TIMEOUT=120000

crashed() {
  adb logcat -d -b crash | grep -qF "$APP_ID" ||
    adb logcat -d | grep -qF "ANR in $APP_ID"
}

report() {
  adb logcat -d > "$OUT/logcat.txt" || true
  adb exec-out screencap -p > "$OUT/screen.png" || true
  echo "----- on screen -----"
  adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1
  adb shell cat /sdcard/ui.xml | sed 's/<node/\n&/g' | grep -E ' (text|content-desc|hint)="[^"]|Edit|Check' |
    sed -E 's/ (index|resource-id|package|focusable|scrollable|long-clickable|password|selected|focused|enabled|clickable|checkable|drawing-order|display-id)="[^"]*"//g; s/ [a-z-]+=""//g'
  echo "----- crash log -----"
  adb logcat -d -b crash | tail -n 100
  echo "----- app log -----"
  grep -E " flutter +:|ANR in" "$OUT/logcat.txt" | tail -n 40
}

# A slow emulator can show "isn't responding" for one of its own apps, on top of
# this one. A freeze of this app is still caught by crashed().
adb shell settings put global hide_error_dialogs 1
adb install -r "$APK" || exit 1
if [ -f .maestro/setup.sh ]; then
  bash .maestro/setup.sh || exit 1
fi

for flow in .maestro/*.yaml; do
  for try in 1 2; do
    adb logcat -b all -c
    echo "===== $flow (try $try) ====="
    maestro test --debug-output "$OUT/maestro" "$flow"
    passed=$?
    if crashed; then
      report
      echo "::error::$APP_ID crashed or stopped responding in $flow."
      exit 1
    fi
    [ "$passed" -eq 0 ] && continue 2
    report
  done
  echo "::error::$flow failed twice. The screen and logs are above."
  exit 1
done
echo "Core check passed."
