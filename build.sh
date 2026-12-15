#!/bin/bash
set -eu
cd "$(dirname "$0")"
a=build/SpotJSON.app/Contents
mkdir -p "$a/MacOS" "$a/Resources"
cp Info.plist "$a/"
if test -f AppIcon.icns; then cp AppIcon.icns "$a/Resources/"; fi
swiftc -O Core.swift main.swift -o "$a/MacOS/SpotJSON"
codesign --force -s - build/SpotJSON.app
codesign --verify --strict build/SpotJSON.app
