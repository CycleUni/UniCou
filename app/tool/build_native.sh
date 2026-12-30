#!/usr/bin/env bash
# Store builds of the native apps (app/README.md, 原生正式版). Run from app/:
#   tool/build_native.sh android   # build/app/outputs/bundle/release/app-release.aab (Play Console)
#   tool/build_native.sh ios       # build/ios/ipa/*.ipa (App Store Connect; needs Xcode and the signing team)
#   tool/build_native.sh macos     # build/macos/pkg/*.pkg (App Store Connect; needs Xcode and the signing team)
# Same config source as tool/build_web.sh: the production vars of api/wrangler.jsonc (tool/defines.dart --production),
# here with the native API_BASE (SITE_ORIGIN). UNICOU_STORE_BUILD=1 makes the Android build stop without the upload
# key (android/key.properties) or google-services.json; the iOS Release build stops without GoogleService-Info.plist.
# Dart is obfuscated and its symbols are split off, so they are not in the bundle: they go to
# symbols/<platform>/<version>/ (gitignored, outside build/ so `flutter clean` keeps them). Keep that folder for every
# uploaded version: `flutter symbolize -d <file>.symbols -i <stack trace>` is the only way to read a crash stack from
# that build. Icon fonts keep only the glyphs the code uses (--tree-shake-icons, the release default, made explicit).
# Android also writes R8's build/app/outputs/mapping/release/mapping.txt: upload it with the bundle in Play Console
# (App bundle explorer > Downloads) so Java/Kotlin stacks of plugins are readable.
set -euo pipefail

PLATFORM="${1:-}"
[[ "$PLATFORM" == android || "$PLATFORM" == ios || "$PLATFORM" == macos ]] || { echo "usage: tool/build_native.sh android|ios|macos" >&2; exit 64; }

VERSION="$(sed -n 's/^version: *//p' pubspec.yaml)"
SYMBOLS="symbols/$PLATFORM/$VERSION"
export UNICOU_STORE_BUILD=1

dart run tool/defines.dart --production
ARGS=(--release --obfuscate --split-debug-info="$SYMBOLS" --tree-shake-icons --dart-define-from-file=build/dart-defines.json)
if [[ "$PLATFORM" == android ]]; then
  flutter build appbundle "${ARGS[@]}"
elif [[ "$PLATFORM" == ios ]]; then
  # geolocator_apple (Swift Package Manager) leaves out its "always" location request, which would need an
  # NSLocationAlways… usage string the app does not have (App Store Connect rejection ITMS-90683). Its Package.swift
  # reads this variable when Xcode resolves the package, so an Archive started from Xcode itself does not get it.
  # firebase_analytics reads its variable the same way: the SDK without advertising-id support.
  BYPASS_PERMISSION_LOCATION_ALWAYS=1 FIREBASE_ANALYTICS_WITHOUT_ADID=true flutter build ipa "${ARGS[@]}"
  # A package resolution cached from a build without the variable would keep the call: check the archive itself.
  if grep -rqF requestAlwaysAuthorization build/ios/archive/Runner.xcarchive/Products/Applications; then
    echo "error: the archive still calls requestAlwaysAuthorization (ITMS-90683); run flutter clean and build again" >&2
    exit 1
  fi
  if grep -rqF ASIdentifierManager build/ios/archive/Runner.xcarchive/Products/Applications; then
    echo "error: the archive can read the advertising id (IDFA); run flutter clean and build again" >&2
    exit 1
  fi
else
  # Flutter has no `build ipa` for the Mac: it writes the settings, Xcode archives. The project's ad-hoc signature stays
  # on the archive, because it carries the sandbox entitlements; the export replaces it with the store's.
  # Unlike on iOS, requestAlwaysAuthorization stays in: on a Mac it is the only request geolocator makes, and its usage
  # string is NSLocationUsageDescription, which the app has.
  ARCHIVE=build/macos/archive/Runner.xcarchive
  export FIREBASE_ANALYTICS_WITHOUT_ADID=true
  rm -rf "$ARCHIVE" build/macos/pkg
  flutter build macos --config-only "${ARGS[@]}"
  xcodebuild -workspace macos/Runner.xcworkspace -scheme Runner -configuration Release \
    -destination 'generic/platform=macOS' -archivePath "$ARCHIVE" archive
  if grep -rqF ASIdentifierManager "$ARCHIVE/Products/Applications"; then
    echo "error: the archive can read the advertising id (IDFA); run flutter clean and build again" >&2
    exit 1
  fi
  # Certificates and the profile come from Apple: through the account in Xcode's settings, or in the cloud through the
  # App Store Connect API key when ASC_KEY_ID and ASC_ISSUER_ID are set (.github/workflows/release-native.yml).
  SIGNING=(-allowProvisioningUpdates)
  if [[ -n "${ASC_KEY_ID:-}" ]]; then
    SIGNING+=(-authenticationKeyPath "$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8"
      -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
  fi
  xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist macos/ExportOptions.plist \
    -exportPath build/macos/pkg "${SIGNING[@]}"
  tool/check_macos_pkg.sh build/macos/pkg/*.pkg
fi
echo "built $PLATFORM $VERSION; Dart symbols in $SYMBOLS (keep them)"
