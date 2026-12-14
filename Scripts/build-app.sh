#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."

VERSION="${VERSION:-1.2.0}"
BUILD_NUMBER="${BUILD_NUMBER:-3}"
UNIVERSAL="${UNIVERSAL:-0}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
APP_DIR="build/SonosBar.app"

if [[ ! -f "Assets/AppIcon.icns" ]]; then
    echo "→ Generating Assets/AppIcon.icns..."
    swift Scripts/generate-assets.swift Assets
fi

if [[ "${UNIVERSAL}" == "1" ]]; then
    echo "→ Building SonosBar ${VERSION} (universal release: arm64 + x86_64)..."
    swift build -c release --arch arm64 --arch x86_64
    BIN_PATH="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/SonosBar"
else
    echo "→ Building SonosBar ${VERSION} (release)..."
    swift build -c release
    BIN_PATH="$(swift build -c release --show-bin-path)/SonosBar"
fi

rm -rf "${APP_DIR}"
mkdir -p "${APP_DIR}/Contents/MacOS" "${APP_DIR}/Contents/Resources"

cp "${BIN_PATH}" "${APP_DIR}/Contents/MacOS/SonosBar"
cp "Assets/AppIcon.icns" "${APP_DIR}/Contents/Resources/AppIcon.icns"

# Ensure the Mach-O header records the active macOS SDK version (e.g. 27.0) so macOS 26+
# enables native Liquid Glass controls while preserving the macOS 15.0 deployment floor.
SDK_VERSION="$(xcrun --show-sdk-version 2>/dev/null || true)"
if [[ -n "${SDK_VERSION}" ]] && command -v vtool >/dev/null 2>&1; then
    vtool -set-build-version macos 15.0 "${SDK_VERSION}" \
        -replace -output "${APP_DIR}/Contents/MacOS/SonosBar" \
        "${APP_DIR}/Contents/MacOS/SonosBar"
fi

cat > "${APP_DIR}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>SonosBar</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>io.github.ddinch.sonosbar</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>SonosBar</string>
    <key>CFBundleDisplayName</key>
    <string>SonosBar</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>SonosBar discovers and controls Sonos speakers on your local Wi-Fi network.</string>
    <key>NSBonjourServices</key>
    <array>
        <string>_sonos._tcp</string>
    </array>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key>
        <true/>
    </dict>
</dict>
</plist>
PLIST

echo "→ Signing ${APP_DIR}..."
if [[ "${SIGN_IDENTITY}" == "-" ]]; then
    codesign --force --sign - "${APP_DIR}"
else
    codesign --force --options runtime --timestamp --sign "${SIGN_IDENTITY}" "${APP_DIR}"
fi

echo "✓ Built ${APP_DIR} (${VERSION}, build ${BUILD_NUMBER})"
lipo -info "${APP_DIR}/Contents/MacOS/SonosBar" || true
