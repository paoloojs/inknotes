#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) 2026 InkNotes Contributors
# Packages a macOS release build of InkNotes into:
#   - dist/InkNotes-<version>-macos.dmg
#   - dist/SHA256SUMS-macos.txt
#
# Usage (from repository root after `flutter build macos --release`):
#   bash packaging/macos/package_macos.sh 0.9.2

set -euo pipefail

VERSION="${1:-${RELEASE_VERSION:-}}"
if [[ -z "${VERSION}" ]]; then
  echo "Usage: $0 <version> (or set RELEASE_VERSION)" >&2
  exit 1
fi
if [[ ! "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]]; then
  echo "Invalid SemVer release version '${VERSION}' (expected X.Y.Z or X.Y.Z-prerelease)." >&2
  exit 1
fi

APP_BUNDLE="${APP_BUNDLE:-build/macos/Build/Products/Release/InkNotes.app}"
DIST_DIR="${DIST_DIR:-dist}"
STAGE_DIR="build/macos/dmg-stage"
DMG_NAME="InkNotes-${VERSION}-macos.dmg"
DMG_PATH="${DIST_DIR}/${DMG_NAME}"

if [[ ! -d "${APP_BUNDLE}" ]]; then
  echo "Missing macOS app bundle: ${APP_BUNDLE}" >&2
  exit 1
fi
if [[ ! -f "LICENSE" ]]; then
  echo "Missing required file: LICENSE" >&2
  exit 1
fi
if [[ ! -f "NOTICE" ]]; then
  echo "Missing required file: NOTICE" >&2
  exit 1
fi

rm -rf "${DIST_DIR}" "${STAGE_DIR}"
mkdir -p "${DIST_DIR}" "${STAGE_DIR}"

# Use ditto to preserve macOS bundle metadata, symlinks, and frameworks.
ditto "${APP_BUNDLE}" "${STAGE_DIR}/InkNotes.app"
ln -s /Applications "${STAGE_DIR}/Applications"
# MPL-2.0 compliance: accompany distributed binary image with verbatim LICENSE and NOTICE.
cp "LICENSE" "${STAGE_DIR}/LICENSE"
cp "NOTICE" "${STAGE_DIR}/NOTICE"

hdiutil create \
  -volname "InkNotes" \
  -srcfolder "${STAGE_DIR}" \
  -ov \
  -format UDZO \
  "${DMG_PATH}"

if [[ ! -s "${DMG_PATH}" ]]; then
  echo "Expected non-empty DMG not found: ${DMG_PATH}" >&2
  exit 1
fi

(
  cd "${DIST_DIR}"
  shasum -a 256 "${DMG_NAME}" > SHA256SUMS-macos.txt
  shasum -a 256 -c SHA256SUMS-macos.txt
)

while IFS= read -r line; do
  if [[ ! "${line}" =~ ^[0-9a-f]{64}[[:space:]][[:space:]][^/\\]+$ ]]; then
    echo "Malformed SHA256SUMS-macos.txt line: '${line}'" >&2
    exit 1
  fi
done < "${DIST_DIR}/SHA256SUMS-macos.txt"

cat "${DIST_DIR}/SHA256SUMS-macos.txt"
