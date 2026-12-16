#!/bin/bash
# Build a universal Mquota.app and zip it for download. Usage: ./release.sh  ->  dist/Mquota-<version>.zip
set -euo pipefail
cd "$(dirname "$0")"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)"
APP="dist/Mquota.app"
rm -rf dist
mkdir -p "$APP/Contents/MacOS"
for ARCH in arm64 x86_64; do
    swiftc -O -swift-version 5 -target "$ARCH-apple-macosx14.0" Sources/main.swift -o "dist/Mquota-$ARCH"
done
lipo -create dist/Mquota-arm64 dist/Mquota-x86_64 -output "$APP/Contents/MacOS/Mquota"
rm dist/Mquota-arm64 dist/Mquota-x86_64
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
ditto -c -k --norsrc --noextattr --keepParent "$APP" "dist/Mquota-$VERSION.zip"
echo "Built dist/Mquota-$VERSION.zip"
