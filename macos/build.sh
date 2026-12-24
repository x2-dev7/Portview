#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
destination="${1:-$PWD/build}"
tempdir="$(mktemp -d)"
trap 'rm -rf "$tempdir"' EXIT
bundle="$tempdir/Portview.app"
mkdir -p "$destination" "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
for arch in arm64 x86_64; do
    xcrun swiftc -swift-version 5 -module-name Portview -O -target "$arch-apple-macos14.0" Sources/*.swift -o "$tempdir/$arch"
done
xcrun lipo -create "$tempdir/arm64" "$tempdir/x86_64" -output "$bundle/Contents/MacOS/Portview"
cp Resources/Info.plist "$bundle/Contents/Info.plist"
cp Resources/Portview.icns "$bundle/Contents/Resources/"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
ditto --noextattr --norsrc "$bundle" "$destination/Portview.app"
