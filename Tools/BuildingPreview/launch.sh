#!/bin/bash
# Build either a standalone snapshot or an app that only reads the live map.
# Usage: Tools/BuildingPreview/launch.sh /path/to/street.tiles [--source HTTPS_TEMPLATE]
set -euo pipefail
if [[ ( $# -ne 1 && $# -ne 3 ) || ! -f "$1/manifest.json" || "$1" != *.tiles || ( $# -eq 3 && "$2" != --source ) ]]; then
    echo "Expected a .tiles directory with manifest.json and optional --source HTTPS_TEMPLATE" >&2
    exit 2
fi
tiles=$(cd "$1" && pwd -P)
app="${tiles%.tiles}.app"
if [[ $# -eq 3 ]]; then app="${tiles%.tiles}.server.app"; fi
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
mkdir -p "$contents/MacOS" "$contents/Resources"
cp Info.plist "$contents/"
cp "$products/BuildingPreview" "$contents/MacOS/"
ditto "$products/ImmersiveMap_ImmersiveMap.bundle" "$contents/Resources/ImmersiveMap_ImmersiveMap.bundle"
if [[ $# -eq 3 ]]; then
    "$products/BuildingPreview" --tiles "$tiles" --source "$3" --save-guide "$contents/Resources/Server.json"
else
    mkdir -p "$contents/Resources/Preview.tiles"
    cp "$tiles/manifest.json" "$contents/Resources/Preview.tiles/"
    ditto "$tiles/buildings" "$contents/Resources/Preview.tiles/buildings"
fi
codesign --force --sign - "$stage/Preview.app"
if [[ -e "$app" ]]; then mv "$app" "$stage/Old.app"; fi
if ! mv "$stage/Preview.app" "$app"; then
    if [[ -d "$stage/Old.app" ]]; then mv "$stage/Old.app" "$app"; fi
    exit 1
fi
open -n "$app"
echo "$app"
