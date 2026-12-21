#!/usr/bin/env bash
set -euo pipefail

LOG_DIR="${RUNNER_TEMP:-/tmp}/android-e2e-logs"
mkdir -p "$LOG_DIR"

adb -s emulator-5554 logcat -c || true

test_exit=0
flutter test \
  integration_test/e2e_notebook_and_pdf_test.dart \
  integration_test/e2e_intent_and_sync_test.dart \
  -d emulator-5554 \
  --reporter=expanded \
  2>&1 | tee "$LOG_DIR/flutter-e2e.log" || test_exit=$?

if [[ "$test_exit" -ne 0 ]]; then
  adb -s emulator-5554 logcat -d > "$LOG_DIR/adb-logcat.log" || true
fi

exit "$test_exit"
