#!/bin/bash
set -eu
cd "$(dirname "$0")"
app=Pinlight.app
mkdir -p "$app/Contents/"{MacOS,Resources}
cp Info.plist "$app/Contents/"
cp Pinlight.icns "$app/Contents/Resources/"
cp Symbols/*.png "$app/Contents/Resources/"
obj=$(mktemp -d "${TMPDIR:-/tmp}/pinlight-build.XXXXXX")
trap 'rm -f "$obj/Virtual.o"; rmdir "$obj"' EXIT
clang -target arm64-apple-macos15.0 -fobjc-arc -c Virtual.m -o "$obj/Virtual.o"
swiftc -O -import-objc-header Virtual.h "$obj/Virtual.o" Stage.swift -target arm64-apple-macos15.0 main.swift Capture.swift Preview.swift Picker.swift Interaction.swift BrowserTab.swift -o "$app/Contents/MacOS/Pinlight"
codesign --force -s - "$app"
codesign --verify --strict "$app"
