#!/bin/bash
# Construit CyberWatch.ipa (iPhone + Apple Watch + complications) sans certificat, pour AltStore-Watch.
# Usage, sur un Mac : Scripts/build-ipa.sh [numéro de build]
set -euo pipefail
cd "$(dirname "$0")/.."
build=${1:-1}; out=$PWD/CyberWatch.ipa; work=$PWD/build
rm -rf "$work" "$out"; mkdir -p "$work/Payload"
xcodebuild archive -project Apps/CyberWatch.xcodeproj -scheme CyberWatch -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$work/CyberWatch.xcarchive" -derivedDataPath "$work/dd" \
  CURRENT_PROJECT_VERSION="$build" CODE_SIGN_IDENTITY= CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO \
  > "$work/archive.log" 2>&1 || { grep -E 'error:' "$work/archive.log" | sort -u; tail -40 "$work/archive.log"; exit 1; }
cp -R "$work/CyberWatch.xcarchive/Products/Applications/CyberWatch.app" "$work/Payload/"
app="$work/Payload/CyberWatch.app"
watch=$(find "$app/Watch" -maxdepth 1 -name '*.app'); widget=$(find "$watch/PlugIns" -maxdepth 1 -name '*.appex')
# Signature ad hoc : AltStore y lit l'App Group des complications, puis signe avec votre compte.
# L'entitlement Wi-Fi est omis, un compte gratuit ne peut pas l'obtenir.
codesign -f -s - --entitlements Apps/Config/watchOS.entitlements "$widget"
codesign -f -s - --entitlements Apps/Config/watchOS.entitlements "$watch"
codesign -f -s - "$app"
codesign --verify --deep --strict "$app"
for b in "$widget" "$watch"; do codesign -d --entitlements - --xml "$b" 2>/dev/null | grep -q group.com.carlitack.cyberwatch; done
id=$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")
[ "$(plutil -extract WKCompanionAppBundleIdentifier raw "$watch/Info.plist")" = "$id" ]
[ "$(plutil -extract CFBundleIdentifier raw "$widget/Info.plist")" = "$id.watchkitapp.widgets" ]
lipo -archs "$watch/$(plutil -extract CFBundleExecutable raw "$watch/Info.plist")"
(cd "$work" && zip -qr -X "$out" Payload)
unzip -tq "$out"
ls -l "$out"; shasum -a 256 "$out"
