#!/usr/bin/env bash
set -euo pipefail

APP_BUNDLE_ID="com.local.videowallpaper"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

SUPPORT_DIR="${HOME}/Library/Application Support/VideoWallpaper"
APP_BUNDLE="${HOME}/Applications/VideoWallpaper.app"
APP_MACOS_DIR="${APP_BUNDLE}/Contents/MacOS"
APP_BINARY="${APP_MACOS_DIR}/VideoWallpaper"
LAUNCH_AGENTS_DIR="${HOME}/Library/LaunchAgents"
LAUNCH_AGENT_PLIST="${LAUNCH_AGENTS_DIR}/${APP_BUNDLE_ID}.plist"

VIDEO_ARG="${1:-}"

if ! command -v swiftc >/dev/null 2>&1; then
  echo "Error: swiftc not found. Please install Xcode Command Line Tools (xcode-select --install)." >&2
  exit 1
fi

mkdir -p "${SUPPORT_DIR}" "${APP_MACOS_DIR}" "${LAUNCH_AGENTS_DIR}"

echo "Building VideoWallpaper.app..."
swiftc -O -swift-version 5 \
  -framework Cocoa \
  -framework AVFoundation \
  -framework QuartzCore \
  -framework UniformTypeIdentifiers \
  "${REPO_ROOT}/Sources/VideoWallpaper/main.swift" \
  -o "${APP_BINARY}"

cp -f "${REPO_ROOT}/Resources/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
codesign --force --deep --sign - "${APP_BUNDLE}"

if [[ -n "${VIDEO_ARG}" ]]; then
  if [[ ! -f "${VIDEO_ARG}" ]]; then
    echo "Error: video file not found: ${VIDEO_ARG}" >&2
    exit 1
  fi
  VIDEO_BASENAME="$(basename "${VIDEO_ARG}")"
  DEST_VIDEO="${SUPPORT_DIR}/${VIDEO_BASENAME}"
  SRC_ABS="$(cd "$(dirname "${VIDEO_ARG}")" && pwd)/${VIDEO_BASENAME}"
  if [[ "${SRC_ABS}" != "${DEST_VIDEO}" ]]; then
    cp -f "${SRC_ABS}" "${DEST_VIDEO}"
  fi
  defaults write "${APP_BUNDLE_ID}" videoPath "${DEST_VIDEO}"
  echo "Copied wallpaper video to: ${DEST_VIDEO}"
fi

cat > "${LAUNCH_AGENT_PLIST}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${APP_BUNDLE_ID}</string>
    <key>ProgramArguments</key>
    <array>
        <string>${APP_BINARY}</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <false/>
    <key>LimitLoadToSessionType</key>
    <string>Aqua</string>
    <key>StandardOutPath</key>
    <string>${SUPPORT_DIR}/stdout.log</string>
    <key>StandardErrorPath</key>
    <string>${SUPPORT_DIR}/stderr.log</string>
</dict>
</plist>
EOF

UID_NUM="$(id -u)"
launchctl bootout "gui/${UID_NUM}" "${LAUNCH_AGENT_PLIST}" 2>/dev/null || true
if ! launchctl bootstrap "gui/${UID_NUM}" "${LAUNCH_AGENT_PLIST}" 2>/dev/null; then
  echo "Warning: launchctl bootstrap failed; launching app directly." >&2
  open "${APP_BUNDLE}"
fi

echo "Installed and started: ${APP_BUNDLE}"
echo "Logs: ${SUPPORT_DIR}/stdout.log"
