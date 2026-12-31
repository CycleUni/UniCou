#!/usr/bin/env bash
# Checks a Mac App Store package before it is uploaded (tool/build_native.sh macos): signed installer, and an app inside
# that is signed by the team, sandboxed, not debuggable, with its provisioning profile, for Intel and Apple silicon.
#   tool/check_macos_pkg.sh build/macos/pkg/UniCou.pkg
set -euo pipefail

PKG="${1:?usage: tool/check_macos_pkg.sh <file.pkg>}"
TEAM="$(plutil -extract teamID raw "$(dirname "$0")/../macos/ExportOptions.plist")"
fail() { echo "error: $PKG: $1" >&2; exit 1; }

pkgutil --check-signature "$PKG" || fail "the installer is not signed"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
pkgutil --expand-full "$PKG" "$TMP/pkg"
APP="$(find "$TMP/pkg" -type d -name '*.app' -prune)"
[[ -d "$APP" ]] || fail "there is not exactly one app inside"

codesign --verify --deep --strict "$APP" || fail "the app's signature is not valid"
INFO="$(codesign -dv "$APP" 2>&1)"
[[ "$INFO" == *"TeamIdentifier=$TEAM"* ]] || fail "the app is not signed by team $TEAM"
[[ -f "$APP/Contents/embedded.provisionprofile" ]] || fail "the app has no provisioning profile"

codesign -d --entitlements - --xml "$APP" > "$TMP/entitlements.plist" 2>/dev/null
entitlement() { /usr/libexec/PlistBuddy -c "Print :$1" "$TMP/entitlements.plist" 2>/dev/null || true; }
[[ "$(entitlement com.apple.security.app-sandbox)" == true ]] || fail "the app is not sandboxed"
[[ "$(entitlement com.apple.security.get-task-allow)" != true ]] || fail "the app allows debugging (get-task-allow)"

ARCHS="$(lipo -archs "$APP/Contents/MacOS/$(plutil -extract CFBundleExecutable raw "$APP/Contents/Info.plist")")"
[[ "$ARCHS" == *x86_64* && "$ARCHS" == *arm64* ]] || fail "built for $ARCHS only"
echo "checked $PKG: team $TEAM, sandboxed, $ARCHS"
