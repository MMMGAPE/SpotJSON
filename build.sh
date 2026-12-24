#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
a=build/SpotJSON.app/Contents
mkdir -p "$a/MacOS" "$a/Resources"
cp Info.plist "$a/"
cp AppIcon.icns "$a/Resources/"
minimum=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Info.plist)
for arch in arm64 x86_64; do
  swiftc -O -target "${arch}-apple-macosx${minimum}" Core.swift main.swift -o "build/SpotJSON-$arch"
done
xcrun lipo -create build/SpotJSON-arm64 build/SpotJSON-x86_64 -output "$a/MacOS/SpotJSON"
archs=$(xcrun lipo -archs "$a/MacOS/SpotJSON")
[[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]] || exit 1
codesign --force -s - build/SpotJSON.app
codesign --verify --strict --all-architectures build/SpotJSON.app
