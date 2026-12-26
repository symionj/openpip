#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="${OPENPIP_OUTPUT:-openpip.app}"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp Info.plist "$app/Contents/"
cp openpip.icns "$app/Contents/Resources/"
cp Symbols/*.png "$app/Contents/Resources/"
swiftc -O -target arm64-apple-macos15.0 main.swift PictureActivity.swift Capture.swift Preview.swift Picker.swift Interaction.swift BrowserTab.swift LiveApp.swift Shortcut.swift PinSession.swift -o "$app/Contents/MacOS/openpip"
codesign --force -s "${OPENPIP_SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
