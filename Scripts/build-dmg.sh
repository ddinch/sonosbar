#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."

VERSION="${VERSION:-1.1.0}"
BUILD_NUMBER="${BUILD_NUMBER:-2}"
UNIVERSAL="${UNIVERSAL:-1}"
FINAL_DMG="build/SonosBar.dmg"

if [[ -n "${NOTARY_PROFILE:-}" && "${SIGN_IDENTITY:--}" == "-" ]]; then
    echo "Set SIGN_IDENTITY to a Developer ID Application identity for notarization." >&2
    exit 1
fi

notarize() {
    xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$2"
    xcrun stapler validate "$2"
}

# 1. Build SonosBar.app (universal by default for releases)
VERSION="${VERSION}" BUILD_NUMBER="${BUILD_NUMBER}" UNIVERSAL="${UNIVERSAL}" bash Scripts/build-app.sh
codesign --verify --strict --all-architectures "build/SonosBar.app"
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    ditto -c -k --keepParent build/SonosBar.app build/SonosBar-notary.zip
    notarize build/SonosBar-notary.zip build/SonosBar.app
    spctl --assess --type exec build/SonosBar.app
fi

# 2. Render installer backdrop (720x436 @1x + 1440x872 @2x)
if [[ -f "Scripts/render-backdrop.sh" ]]; then
    echo "→ Rendering DMG backdrop via Scripts/render-backdrop.sh..."
    bash Scripts/render-backdrop.sh
else
    echo "→ Rendering fallback DMG backdrop..."
    swift Scripts/generate-assets.swift Assets --fallback-backdrop build
fi

# 3. Build DMG headlessly with dmgbuild (exact 720x436 layout, Retina backdrop, badged volume icon, offscreen dotfiles)
rm -f "${FINAL_DMG}"
echo "→ Packaging ${FINAL_DMG}..."
uv run --no-project --with 'dmgbuild==2.0.0' --with pyobjc-framework-Quartz \
    dmgbuild -s Scripts/dmg-settings.py "SonosBar" "${FINAL_DMG}"

if [[ "${SIGN_IDENTITY:--}" != "-" ]]; then
    codesign --force --timestamp --sign "${SIGN_IDENTITY}" "${FINAL_DMG}"
    codesign --verify --strict "${FINAL_DMG}"
fi
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    notarize "$FINAL_DMG" "$FINAL_DMG"
    spctl --assess --type open --context context:primary-signature "$FINAL_DMG"
fi

hdiutil verify "${FINAL_DMG}" >/dev/null
SHA256="$(shasum -a 256 "${FINAL_DMG}" | awk '{print $1}')"
SIZE="$(du -h "${FINAL_DMG}" | awk '{print $1}')"

echo "✓ Built ${FINAL_DMG} (${SIZE})"
echo "  SHA-256: ${SHA256}"
