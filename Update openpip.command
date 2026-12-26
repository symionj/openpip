#!/bin/bash
# Build from this folder and update the existing installation in place.
set -euo pipefail
cd "$(dirname "$0")"
app="$HOME/Applications/openpip.app"
fail() { echo "$*" >&2; exit 1; }
[[ -d "$app" && ! -L "$app" ]] || fail "No installed copy found in ~/Applications."
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")" == local.moonbook.Pinlight ]] || fail "This is a different app. Nothing changed."
identity="${OPENPIP_SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
    identity=$(security find-identity -v -p codesigning | awk '/"Apple Development: / {print $2}')
fi
[[ -n "$identity" ]] || fail "No Apple Development certificate found. In Xcode > Settings > Apple Accounts, choose your team, then Manage Certificates > + > Apple Development. Your installed app is unchanged."
[[ "$identity" != *$'\n'* && "$identity" != "-" ]] || fail "Choose one signing certificate with OPENPIP_SIGN_IDENTITY. Nothing changed."

stage=$(mktemp -d "$HOME/Applications/.openpip-update.XXXXXX")
next="$stage/openpip.app"
trap 'rm -rf "$next"; rmdir "$stage" 2>/dev/null || true' EXIT
OPENPIP_OUTPUT="$next" OPENPIP_SIGN_IDENTITY="$identity" ./build.sh
if ! codesign -dv "$app" 2>&1 | grep -q '^Signature=adhoc'; then
    requirement=$(codesign -dr - "$app" 2>&1 | sed -n 's/^designated => //p')
    [[ -n "$requirement" ]] && codesign --verify -R="$requirement" "$next" || fail "The signing identity changed. Keeping the installed version."
fi
backup="$HOME/Library/Application Support/openpip/Backups/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$backup"
ditto -c -k --keepParent "$app" "$backup/openpip.zip"
unzip -tq "$backup/openpip.zip"
echo "Backup saved in $backup"
swift - "$app" <<'SWIFT'
import AppKit
let url = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
for app in NSRunningApplication.runningApplications(withBundleIdentifier: "local.moonbook.Pinlight") {
    guard app.bundleURL?.standardizedFileURL == url else { continue }
    guard app.terminate() else { exit(1) }
    for _ in 0..<50 where !app.isTerminated { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1)) }
    guard app.isTerminated else { print("Quit openpip and try again."); exit(1) }
}
SWIFT
mv "$app" "$stage/previous.app"
if mv "$next" "$app" && codesign --verify --strict "$app" && open "$app"; then
    rm -rf "$stage/previous.app"
    echo "Updated and opened openpip."
else
    if [[ -e "$app" ]]; then mv "$app" "$stage/failed.app"; fi
    mv "$stage/previous.app" "$app"
    open "$app"
    fail "Update failed. Restored the previous app."
fi
