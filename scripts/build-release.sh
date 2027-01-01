#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-v1.0.0}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
OUT_DIR="${2:-${REPO_ROOT}/dist}"

if ! command -v swiftc >/dev/null 2>&1; then
  echo "Error: swiftc not found. Please install Xcode Command Line Tools (xcode-select --install)." >&2
  exit 1
fi

BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/videowallpaper-build.XXXXXX")"
trap 'rm -rf "${BUILD_DIR}"' EXIT

APP_BUNDLE="${OUT_DIR}/VideoWallpaper.app"
APP_MACOS_DIR="${APP_BUNDLE}/Contents/MacOS"
APP_BINARY="${APP_MACOS_DIR}/VideoWallpaper"
ZIP_PATH="${OUT_DIR}/VideoWallpaper-${VERSION}-macos-universal.zip"

mkdir -p "${OUT_DIR}"
rm -rf "${APP_BUNDLE}" "${ZIP_PATH}"
mkdir -p "${APP_MACOS_DIR}"

FRAMEWORKS=(
  -framework Cocoa
  -framework AVFoundation
  -framework QuartzCore
  -framework UniformTypeIdentifiers
)

echo "Compiling arm64 slice (macOS 12.0+)..."
swiftc -O -swift-version 5 \
  -target arm64-apple-macosx12.0 \
  "${FRAMEWORKS[@]}" \
  "${REPO_ROOT}/Sources/VideoWallpaper/main.swift" \
  -o "${BUILD_DIR}/VideoWallpaper-arm64"

echo "Compiling x86_64 slice (macOS 12.0+)..."
swiftc -O -swift-version 5 \
  -target x86_64-apple-macosx12.0 \
  "${FRAMEWORKS[@]}" \
  "${REPO_ROOT}/Sources/VideoWallpaper/main.swift" \
  -o "${BUILD_DIR}/VideoWallpaper-x86_64"

echo "Creating universal binary..."
lipo -create -output "${APP_BINARY}" \
  "${BUILD_DIR}/VideoWallpaper-arm64" \
  "${BUILD_DIR}/VideoWallpaper-x86_64"
chmod +x "${APP_BINARY}"

cp -f "${REPO_ROOT}/Resources/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"

echo "Signing app bundle (ad-hoc)..."
codesign --force --deep --sign - "${APP_BUNDLE}"
codesign --verify --deep --strict "${APP_BUNDLE}"

echo "Archiving release zip..."
ditto -c -k --sequesterRsrc --keepParent "${APP_BUNDLE}" "${ZIP_PATH}"

lipo -info "${APP_BINARY}"
shasum -a 256 "${ZIP_PATH}"
echo "Release artifact created: ${ZIP_PATH}"
