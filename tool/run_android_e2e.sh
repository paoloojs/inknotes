#!/usr/bin/env bash
set -euo pipefail

DEVICE_ID="emulator-5554"
LOG_DIR="${RUNNER_TEMP:-/tmp}/android-e2e-logs"
LOGCAT_FILE="$LOG_DIR/adb-logcat.log"
FLUTTER_LOG_FILE="$LOG_DIR/flutter-e2e.log"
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
adb -s "$DEVICE_ID" logcat -v time > "$LOGCAT_FILE" 2>&1 &
logcat_pid=$!

test_exit=0
set +e
timeout --kill-after=30s 15m flutter test \
  integration_test/all_e2e_test.dart \
  -d "$DEVICE_ID" \
  --reporter=expanded \
  2>&1 | tee "$FLUTTER_LOG_FILE"
test_exit=${PIPESTATUS[0]}
set -e

if [[ "$test_exit" -eq 0 ]]; then
  cleanup
  rm -f "$LOGCAT_FILE"
fi

exit "$test_exit"
