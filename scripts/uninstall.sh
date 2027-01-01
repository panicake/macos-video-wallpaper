#!/usr/bin/env bash
set -euo pipefail

APP_BUNDLE_ID="com.local.videowallpaper"
SUPPORT_DIR="${HOME}/Library/Application Support/VideoWallpaper"
APP_BUNDLE="${HOME}/Applications/VideoWallpaper.app"
LAUNCH_AGENT_PLIST="${HOME}/Library/LaunchAgents/${APP_BUNDLE_ID}.plist"
PURGE=false

if [[ "${1:-}" == "--purge" ]]; then
  PURGE=true
fi

UID_NUM="$(id -u)"
if [[ -f "${LAUNCH_AGENT_PLIST}" ]]; then
  launchctl bootout "gui/${UID_NUM}" "${LAUNCH_AGENT_PLIST}" 2>/dev/null || true
  rm -f "${LAUNCH_AGENT_PLIST}"
  echo "Removed LaunchAgent: ${LAUNCH_AGENT_PLIST}"
fi

pkill -f "${APP_BUNDLE}/Contents/MacOS/VideoWallpaper" 2>/dev/null || true

if [[ -d "${APP_BUNDLE}" ]]; then
  rm -rf "${APP_BUNDLE}"
  echo "Removed app bundle: ${APP_BUNDLE}"
fi

if [[ "${PURGE}" == "true" ]]; then
  if [[ -d "${SUPPORT_DIR}" ]]; then
    rm -rf "${SUPPORT_DIR}"
    echo "Removed data directory: ${SUPPORT_DIR}"
  fi
  defaults delete "${APP_BUNDLE_ID}" 2>/dev/null || true
  echo "Cleared preferences for: ${APP_BUNDLE_ID}"
else
  echo "Kept copied videos and logs in: ${SUPPORT_DIR} (pass --purge to remove everything)."
fi
