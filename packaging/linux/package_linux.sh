#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) 2026 InkNotes Contributors
# Packages a Linux x64 release build of InkNotes into:
#   - dist/InkNotes-<version>-linux-x64.tar.gz
#   - dist/InkNotes-<version>-linux-x64.AppImage
#   - dist/SHA256SUMS-linux.txt
#
# Usage (from repository root after `flutter build linux --release`):
#   bash packaging/linux/package_linux.sh 0.9.2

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

BUNDLE_DIR="${BUNDLE_DIR:-build/linux/x64/release/bundle}"
DIST_DIR="${DIST_DIR:-dist}"
STAGE_DIR="build/linux/packaging-stage"
DESKTOP_SRC="packaging/linux/io.github.paoloojs.inknotes.desktop"
MIME_SRC="packaging/linux/io.github.paoloojs.inknotes.xml"
ICON_SRC="assets/branding/inknotes_icon_512.png"
APPIMAGETOOL_VERSION="${APPIMAGETOOL_VERSION:-1.9.1}"
APPIMAGETOOL_SHA256="${APPIMAGETOOL_SHA256:-ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0}"
APPIMAGETOOL_URL="https://github.com/AppImage/appimagetool/releases/download/${APPIMAGETOOL_VERSION}/appimagetool-x86_64.AppImage"

for required_file in \
  "${BUNDLE_DIR}/ink_notes" \
  "LICENSE" \
  "NOTICE" \
  "${DESKTOP_SRC}" \
  "${MIME_SRC}" \
  "${ICON_SRC}"; do
  if [[ ! -f "${required_file}" ]]; then
    echo "Missing required file: ${required_file}" >&2
    exit 1
  fi
done

for required_dir in "${BUNDLE_DIR}/lib" "${BUNDLE_DIR}/data"; do
  if [[ ! -d "${required_dir}" ]]; then
    echo "Missing required bundle directory: ${required_dir}" >&2
    exit 1
  fi
done

if command -v desktop-file-validate >/dev/null 2>&1; then
  desktop-file-validate "${DESKTOP_SRC}"
fi

rm -rf "${DIST_DIR}" "${STAGE_DIR}"
mkdir -p "${DIST_DIR}" "${STAGE_DIR}"

# ---------------------------------------------------------------------------
# 1. Portable tarball: InkNotes-<version>-linux-x64.tar.gz
# ---------------------------------------------------------------------------
TARBALL_ROOT="InkNotes-${VERSION}-linux-x64"
TARBALL_STAGE="${STAGE_DIR}/${TARBALL_ROOT}"
TARBALL_NAME="${TARBALL_ROOT}.tar.gz"
TARBALL_PATH="${DIST_DIR}/${TARBALL_NAME}"

mkdir -p "${TARBALL_STAGE}"
cp -a "${BUNDLE_DIR}/." "${TARBALL_STAGE}/"
cp "${DESKTOP_SRC}" "${TARBALL_STAGE}/io.github.paoloojs.inknotes.desktop"
cp "${MIME_SRC}" "${TARBALL_STAGE}/io.github.paoloojs.inknotes.xml"
cp "${ICON_SRC}" "${TARBALL_STAGE}/inknotes.png"
# MPL-2.0 compliance: accompany distributed binary archive with verbatim LICENSE and NOTICE.
cp "LICENSE" "${TARBALL_STAGE}/LICENSE"
cp "NOTICE" "${TARBALL_STAGE}/NOTICE"
chmod +x "${TARBALL_STAGE}/ink_notes"

tar -C "${STAGE_DIR}" -czf "${TARBALL_PATH}" "${TARBALL_ROOT}"
if [[ ! -s "${TARBALL_PATH}" ]]; then
  echo "Expected non-empty tarball not found: ${TARBALL_PATH}" >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# 2. AppImage: InkNotes-<version>-linux-x64.AppImage
# ---------------------------------------------------------------------------
APPDIR="${STAGE_DIR}/InkNotes.AppDir"
APPIMAGE_NAME="InkNotes-${VERSION}-linux-x64.AppImage"
APPIMAGE_PATH="${DIST_DIR}/${APPIMAGE_NAME}"

mkdir -p \
  "${APPDIR}/usr/share/applications" \
  "${APPDIR}/usr/share/mime/packages" \
  "${APPDIR}/usr/share/icons/hicolor/512x512/apps"

# Keep ink_notes, lib/, and data/ together at AppDir root so both the
# $ORIGIN/lib RPATH in linux/CMakeLists.txt and Flutter's sibling data/
# lookup work identically to the native release bundle.
cp -a "${BUNDLE_DIR}/." "${APPDIR}/"
chmod +x "${APPDIR}/ink_notes"

cat > "${APPDIR}/AppRun" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
HERE="$(dirname "$(readlink -f "${0}")")"
export APPDIR="${HERE}"
export LD_LIBRARY_PATH="${HERE}/lib${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"
exec "${HERE}/ink_notes" "$@"
EOF
chmod +x "${APPDIR}/AppRun"

cp "${DESKTOP_SRC}" "${APPDIR}/io.github.paoloojs.inknotes.desktop"
cp "${DESKTOP_SRC}" "${APPDIR}/usr/share/applications/io.github.paoloojs.inknotes.desktop"
cp "${MIME_SRC}" "${APPDIR}/usr/share/mime/packages/io.github.paoloojs.inknotes.xml"
cp "${ICON_SRC}" "${APPDIR}/inknotes.png"
cp "${ICON_SRC}" "${APPDIR}/usr/share/icons/hicolor/512x512/apps/inknotes.png"
ln -sf "inknotes.png" "${APPDIR}/.DirIcon"
# MPL-2.0 compliance: include verbatim LICENSE and NOTICE inside the AppImage bundle.
cp "LICENSE" "${APPDIR}/LICENSE"
cp "NOTICE" "${APPDIR}/NOTICE"

APPIMAGETOOL_CMD="${APPIMAGETOOL_BIN:-}"
if [[ -z "${APPIMAGETOOL_CMD}" ]]; then
  if command -v appimagetool >/dev/null 2>&1; then
    APPIMAGETOOL_CMD="$(command -v appimagetool)"
  else
    APPIMAGETOOL_CMD="${STAGE_DIR}/appimagetool-x86_64.AppImage"
    curl -fsSL -o "${APPIMAGETOOL_CMD}" "${APPIMAGETOOL_URL}"
    if ! printf '%s  %s\n' "${APPIMAGETOOL_SHA256}" "${APPIMAGETOOL_CMD}" | sha256sum -c -; then
      rm -f "${APPIMAGETOOL_CMD}"
      echo "SHA-256 verification failed for appimagetool (${APPIMAGETOOL_URL})." >&2
      exit 1
    fi
    chmod +x "${APPIMAGETOOL_CMD}"
  fi
fi

# APPIMAGE_EXTRACT_AND_RUN=1 avoids requiring FUSE on CI runners.
# ARCH=x86_64 is required when AppRun is a shell script rather than an ELF binary.
APPIMAGE_EXTRACT_AND_RUN=1 ARCH=x86_64 "${APPIMAGETOOL_CMD}" --no-appstream "${APPDIR}" "${APPIMAGE_PATH}"
chmod +x "${APPIMAGE_PATH}"

if [[ ! -s "${APPIMAGE_PATH}" ]]; then
  echo "Expected non-empty AppImage not found: ${APPIMAGE_PATH}" >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# 3. Per-platform SHA256SUMS-linux.txt
# ---------------------------------------------------------------------------
(
  cd "${DIST_DIR}"
  LC_ALL=C sha256sum "${APPIMAGE_NAME}" "${TARBALL_NAME}" \
    | LC_ALL=C sort -k2,2 > SHA256SUMS-linux.txt
  sha256sum -c SHA256SUMS-linux.txt
)

while IFS= read -r line; do
  if [[ ! "${line}" =~ ^[0-9a-f]{64}[[:space:]][[:space:]][^/\\]+$ ]]; then
    echo "Malformed SHA256SUMS-linux.txt line: '${line}'" >&2
    exit 1
  fi
done < "${DIST_DIR}/SHA256SUMS-linux.txt"

cat "${DIST_DIR}/SHA256SUMS-linux.txt"
