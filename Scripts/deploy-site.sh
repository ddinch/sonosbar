#!/bin/bash
# Publish the same DMG that GitHub distributes, without checking it into Git.
set -euo pipefail
cd "$(dirname "$0")/.."

repo=ddinch/sonosbar
asset=$(gh release view --repo "$repo" --json assets \
    --jq '.assets[] | select(.name == "SonosBar.dmg") | [.url, .digest] | @tsv')
read -r url digest <<< "$asset"
[[ "$url" == "https://github.com/$repo/releases/download/"* && "$digest" == sha256:* ]] || {
    echo "No SonosBar.dmg with a SHA-256 digest on the latest GitHub release." >&2
    exit 1
}
mkdir -p build site/downloads
dmg=build/download-check.dmg
curl --fail --silent --show-error --location "$url?sha256=${digest#sha256:}" --output "$dmg"
printf '%s  %s\n' "${digest#sha256:}" "$dmg" | shasum -a 256 --check
xcrun stapler validate "$dmg"
spctl --assess --type open --context context:primary-signature "$dmg"
mv "$dmg" site/downloads/SonosBar.dmg
node --test Tests/Website/*.test.mjs
npx --yes wrangler@4.173.1 deploy "$@"
