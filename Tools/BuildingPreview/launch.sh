#!/bin/bash
# Build a native preview with a private copy of one recipe's local layer.
# Usage: Tools/BuildingPreview/launch.sh /path/to/street.tiles
set -euo pipefail
if [[ $# -ne 1 || ! -f "$1/manifest.json" || "$1" != *.tiles ]]; then
    echo "Expected a .tiles directory with manifest.json" >&2
    exit 2
fi
tiles=$(cd "$1" && pwd -P)
app="${tiles%.tiles}.app"
cd "$(dirname "$0")"
if [[ -e "$app" ]] && [[ $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist" 2>/dev/null || true) != dev.immersivemap.BuildingPreview ]]; then
    echo "A different app already exists at $app" >&2
    exit 1
fi

xcodebuild -scheme BuildingPreview -destination "platform=macOS,arch=$(uname -m)" \
    -configuration Release -derivedDataPath .build/xcode -skipPackagePluginValidation -quiet build
products=".build/xcode/Build/Products/Release"
stage=$(mktemp -d "${app%/*}/.building-preview.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
contents="$stage/Preview.app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources/Preview.tiles"
cp Info.plist "$contents/"
cp "$products/BuildingPreview" "$contents/MacOS/"
ditto "$products/ImmersiveMap_ImmersiveMap.bundle" "$contents/Resources/ImmersiveMap_ImmersiveMap.bundle"
cp "$tiles/manifest.json" "$contents/Resources/Preview.tiles/"
ditto "$tiles/buildings" "$contents/Resources/Preview.tiles/buildings"
codesign --force --sign - "$stage/Preview.app"
if [[ -e "$app" ]]; then mv "$app" "$stage/Old.app"; fi
if ! mv "$stage/Preview.app" "$app"; then
    if [[ -d "$stage/Old.app" ]]; then mv "$stage/Old.app" "$app"; fi
    exit 1
fi
open -n "$app"
echo "$app"
