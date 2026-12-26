#!/usr/bin/env bash
set -euo pipefail

REPO="acshameless/voice-input"
APP_NAME="VoiceInput.app"
INSTALL_DIR="/Applications"

if [ "$(uname -s)" != "Darwin" ]; then
  echo "Error: VoiceInput only supports macOS 14.0+." >&2
  exit 1
fi

ARCH="$(uname -m)"
if [ "$ARCH" != "arm64" ]; then
  echo "Notice: Prebuilt releases target Apple Silicon (arm64). On Intel Macs, build from source with 'make install'." >&2
  exit 1
fi

echo "Fetching latest VoiceInput release from github.com/${REPO}..."
RELEASE_JSON="$(curl -fsSL "https://api.github.com/repos/${REPO}/releases/latest")"

ZIP_URL="$(echo "$RELEASE_JSON" | grep -Eo 'https://[^"]+macOS-arm64\.zip' | head -n 1)"
SUMS_URL="$(echo "$RELEASE_JSON" | grep -Eo 'https://[^"]+SHA256SUMS\.txt' | head -n 1)"

if [ -z "$ZIP_URL" ]; then
  echo "Error: Could not find macOS-arm64.zip asset in the latest release." >&2
  exit 1
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

ZIP_FILE="${TMP_DIR}/$(basename "$ZIP_URL")"
echo "Downloading $(basename "$ZIP_URL")..."
curl -fsSL "$ZIP_URL" -o "$ZIP_FILE"

if [ -n "$SUMS_URL" ]; then
  echo "Verifying SHA-256 checksum..."
  curl -fsSL "$SUMS_URL" -o "${TMP_DIR}/SHA256SUMS.txt"
  (cd "$TMP_DIR" && grep "$(basename "$ZIP_URL")" SHA256SUMS.txt | shasum -a 256 -c -)
fi

echo "Extracting ${APP_NAME}..."
ditto -x -k "$ZIP_FILE" "${TMP_DIR}/extracted"

APP_SRC="$(find "${TMP_DIR}/extracted" -maxdepth 2 -name "${APP_NAME}" -type d | head -n 1)"
if [ -z "$APP_SRC" ]; then
  echo "Error: ${APP_NAME} not found inside archive." >&2
  exit 1
fi

pkill -x VoiceInput 2>/dev/null || true
rm -rf "${INSTALL_DIR}/${APP_NAME}"
cp -R "$APP_SRC" "${INSTALL_DIR}/${APP_NAME}"
xattr -dr com.apple.quarantine "${INSTALL_DIR}/${APP_NAME}" 2>/dev/null || true

echo "Installed to ${INSTALL_DIR}/${APP_NAME}. Launching VoiceInput..."
open "${INSTALL_DIR}/${APP_NAME}"
echo "Done! Check the microphone icon in your menu bar."
