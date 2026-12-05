#!/usr/bin/env bash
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
run_step "Static analysis (flutter analyze)" flutter analyze
run_step "Full test suite (flutter test)" flutter test

if [[ "${FULL}" -eq 1 ]]; then
    # Explicit Ink Engine Non-Regression Suite
    run_step "Ink Engine non-regression suite" flutter test "${INK_REGRESSION_TESTS[@]}"

    # Platform Debug Build
    run_step "Platform debug build (flutter build ${PLATFORM} --debug)" flutter build "${PLATFORM}" --debug

    # Ink Pipeline Lock reminder
    check_ink_engine_diff
fi

echo ""
echo "PASSED: InkNotes ${GATE_NAME} completed successfully."
