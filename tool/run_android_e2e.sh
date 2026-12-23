#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) 2026 InkNotes Contributors
set -euo pipefail

DEVICE_ID="emulator-5554"
LOG_DIR="${RUNNER_TEMP:-/tmp}/android-e2e-logs"
LOGCAT_FILE="$LOG_DIR/adb-logcat.log"
FLUTTER_LOG_FILE="$LOG_DIR/flutter-e2e.log"
HOST_DIAG_FILE="$LOG_DIR/host-diagnostics.log"
mkdir -p "$LOG_DIR"

logcat_pid=""

cleanup() {
  if [[ -n "$logcat_pid" ]]; then
    local pid="$logcat_pid"
    logcat_pid=""
    if kill -0 "$pid" 2>/dev/null; then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
    fi
  fi
}
trap cleanup EXIT

timeout 10s adb -s "$DEVICE_ID" logcat -c || true
adb -s "$DEVICE_ID" logcat -v time '*:W' flutter:V FlutterJNI:D AndroidRuntime:E libc:F DEBUG:F > "$LOGCAT_FILE" 2>&1 &
logcat_pid=$!

test_exit=0
set +e
timeout --kill-after=30s 15m flutter test \
  integration_test/all_e2e_test.dart \
  -d "$DEVICE_ID" \
  --no-enable-impeller \
  --reporter=expanded \
  2>&1 | tee "$FLUTTER_LOG_FILE"
test_exit=${PIPESTATUS[0]}
set -e

if [[ "$test_exit" -eq 0 ]]; then
  cleanup
  rm -f "$LOGCAT_FILE"
else
  {
    echo "=== adb devices -l ==="
    timeout 10s adb devices -l 2>&1 || true
    echo ""
    echo "=== free -h ==="
    free -h 2>&1 || true
    echo ""
    echo "=== dmesg (tail -n 40) ==="
    dmesg 2>/dev/null | tail -n 40 || true
  } > "$HOST_DIAG_FILE" || true
fi

exit "$test_exit"
