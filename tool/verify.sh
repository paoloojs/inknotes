#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) 2026 InkNotes Contributors
# Runs InkNotes local verification gates (Fast Gate by default, Full Gate with --full).
# Matches the Two-Tier Verification Gates defined in AGENTS.md.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

FULL=0
PLATFORM=""

usage() {
    cat <<'EOF'
Usage: ./tool/verify.sh [OPTIONS]

Runs InkNotes local verification gates defined in AGENTS.md.

Options:
  --full                 Run Full Gate (Fast Gate + Ink Engine non-regression suite
                         + platform debug build + ink engine diff check).
  --platform <target>    Override Full Gate debug build target (linux, macos, windows, apk).
                         By default, auto-detected via uname -s.
  -h, --help             Show this help message and exit.
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --full)
            FULL=1
            shift
            ;;
        --platform)
            if [[ $# -lt 2 ]]; then
                echo "Error: --platform requires a value (linux, macos, windows, or apk)." >&2
                exit 2
            fi
            PLATFORM="$2"
            shift 2
            ;;
        --platform=*)
            PLATFORM="${1#*=}"
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Error: Unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

detect_platform() {
    local uname_out
    uname_out="$(uname -s 2>/dev/null || true)"
    case "${uname_out}" in
        Linux*)
            echo "linux"
            ;;
        Darwin*)
            echo "macos"
            ;;
        CYGWIN*|MINGW*|MSYS*)
            echo "windows"
            ;;
        *)
            echo "Error: Unable to auto-detect build platform from uname '${uname_out}'. Pass --platform <linux|macos|windows|apk>." >&2
            exit 2
            ;;
    esac
}

validate_platform() {
    case "$1" in
        linux|macos|windows|apk)
            ;;
        *)
            echo "Error: Unsupported platform '$1'. Expected one of: linux, macos, windows, apk." >&2
            exit 2
            ;;
    esac
}

run_step() {
    local label="$1"
    shift
    echo ""
    echo "==> ${label}"
    echo "    $*"
    "$@"
}

ACTIVE_TEST_REPORT=""
cleanup_test_report() {
    if [[ -n "${ACTIVE_TEST_REPORT}" && -f "${ACTIVE_TEST_REPORT}" ]]; then
        rm -f "${ACTIVE_TEST_REPORT}"
    fi
}
trap cleanup_test_report EXIT

print_test_summary() {
    local report_file="$1"
    if [[ ! -s "${report_file}" ]]; then
        echo "    Executed tests: unavailable (no JSON test report produced)"
        return 0
    fi

    if command -v python3 >/dev/null 2>&1; then
        python3 - "${report_file}" <<'PY'
import json
import sys

passed = failed = skipped = 0
with open(sys.argv[1], "r", encoding="utf-8", errors="replace") as fh:
    for raw in fh:
        line = raw.strip()
        if not line:
            continue
        try:
            ev = json.loads(line)
        except json.JSONDecodeError:
            continue
        if ev.get("type") != "testDone":
            continue
        hidden = bool(ev.get("hidden", False))
        if ev.get("skipped"):
            if not hidden:
                skipped += 1
        elif ev.get("result") == "success":
            if not hidden:
                passed += 1
        else:
            failed += 1

total = passed + failed + skipped
print(f"    Executed tests: {passed} passed, {failed} failed, {skipped} skipped ({total} total)")
PY
    else
        awk '
            /"type":"testDone"/ {
                hidden = ($0 ~ /"hidden":true/)
                skipped = ($0 ~ /"skipped":true/)
                success = ($0 ~ /"result":"success"/)
                if (skipped) {
                    if (!hidden) s++
                } else if (success) {
                    if (!hidden) p++
                } else {
                    f++
                }
            }
            END {
                printf "    Executed tests: %d passed, %d failed, %d skipped (%d total)\n", p + 0, f + 0, s + 0, p + f + s + 0
            }
        ' "${report_file}"
    fi
}

run_flutter_test_step() {
    local label="$1"
    shift

    local report_file
    report_file="$(mktemp "${TMPDIR:-/tmp}/inknotes-test-results.XXXXXX")"
    ACTIVE_TEST_REPORT="${report_file}"

    local reporter_path="${report_file}"
    if command -v cygpath >/dev/null 2>&1; then
        reporter_path="$(cygpath -m "${report_file}")"
    fi

    echo ""
    echo "==> ${label}"
    if [[ $# -gt 0 ]]; then
        echo "    flutter test $*"
    else
        echo "    flutter test"
    fi

    local test_exit=0
    flutter test --file-reporter="json:${reporter_path}" "$@" || test_exit=$?

    print_test_summary "${report_file}"
    rm -f "${report_file}"
    ACTIVE_TEST_REPORT=""

    if [[ "${test_exit}" -ne 0 ]]; then
        echo "" >&2
        echo "FAILED: ${label} (exit code ${test_exit})" >&2
        exit "${test_exit}"
    fi
}

check_ink_engine_diff() {
    echo ""
    echo "==> Ink Engine Lock Check (lib/core/ink_engine/)"

    if ! command -v git >/dev/null 2>&1; then
        echo "    git not found; skipping ink engine diff check."
        return 0
    fi

    if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        echo "    Not a git working tree; skipping ink engine diff check."
        return 0
    fi

    local changed
    changed="$({
        git diff --name-only -- lib/core/ink_engine/
        git diff --cached --name-only -- lib/core/ink_engine/
    } | awk 'NF' | sort -u)"

    if [[ -n "${changed}" ]]; then
        echo "    WARNING: Modified files detected under lib/core/ink_engine/:"
        while IFS= read -r file; do
            echo "      - ${file}"
        done <<< "${changed}"
        echo "    Reminder (AGENTS.md): Confirm any ink pipeline edits are intentional and"
        echo "    that all ink non-regression tests pass before committing."
    else
        echo "    OK: No modified files under lib/core/ink_engine/."
    fi
}

INK_REGRESSION_TESTS=(
    "test/core/ink_engine_invariants_test.dart"
    "test/core/incremental_outline_equivalence_test.dart"
    "test/core/incremental_outline_prefix_stability_test.dart"
    "test/core/incremental_outline_no_side_effects_test.dart"
    "test/core/handwriting_cursive_fidelity_test.dart"
    "test/features/live_vs_committed_test.dart"
)

cd "${REPO_ROOT}"

if [[ "${FULL}" -eq 1 ]]; then
    if [[ -z "${PLATFORM}" ]]; then
        PLATFORM="$(detect_platform)"
    fi
    validate_platform "${PLATFORM}"
    GATE_NAME="Full Gate"
else
    GATE_NAME="Fast Gate"
fi

echo "InkNotes Verification (${GATE_NAME})"
echo "Repository: ${REPO_ROOT}"

# Fast Gate
run_step "Generate localizations (flutter gen-l10n)" flutter gen-l10n
run_step "Verify SPDX license headers (check_spdx_headers.dart)" dart run tool/check_spdx_headers.dart
run_step "Verify docs, schema, and l10n sync (check_docs_sync.dart)" dart run tool/check_docs_sync.dart
run_step "Check architectural ratchets (check_arch_ratchets.dart)" dart run tool/check_arch_ratchets.dart
run_step "Check Dart formatting (dart format)" dart format --output=none --set-exit-if-changed lib test tool integration_test
run_step "Static analysis (flutter analyze)" flutter analyze
run_flutter_test_step "Full test suite (flutter test)"

if [[ "${FULL}" -eq 1 ]]; then
    # Explicit Ink Engine Non-Regression Suite
    run_flutter_test_step "Ink Engine non-regression suite" "${INK_REGRESSION_TESTS[@]}"

    # Platform Debug Build
    run_step "Platform debug build (flutter build ${PLATFORM} --debug)" flutter build "${PLATFORM}" --debug

    # Ink Pipeline Lock reminder
    check_ink_engine_diff
fi

echo ""
echo "PASSED: InkNotes ${GATE_NAME} completed successfully."
