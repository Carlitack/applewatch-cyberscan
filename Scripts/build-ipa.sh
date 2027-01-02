#!/bin/bash
# Construit CyberWatch.ipa (iPhone + Apple Watch, sans complications) sans certificat, pour AltStore-Watch.
# Produit aussi CyberWatch-coeur.ipa, dont l'app Watch demande HealthKit : AltStore-Watch lit cette demande dans le binaire,
# et refuse l'installation si le compte ne l'obtient pas. D'où deux fichiers.
# Usage, sur un Mac : Scripts/build-ipa.sh [numéro de build]
set -euo pipefail
cd "$(dirname "$0")/.."
build=${1:-1}; out=$PWD/CyberWatch.ipa; work=$PWD/build
rm -rf "$work" "$out"; mkdir -p "$work/Payload"
"$PWD/Scripts/watch-compiler.sh" & guard=$!; trap 'kill $guard 2>/dev/null || true' EXIT
xcodebuild archive -project Apps/CyberWatch.xcodeproj -scheme CyberWatch -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$work/CyberWatch.xcarchive" -derivedDataPath "$work/dd" \
  CURRENT_PROJECT_VERSION="$build" CODE_SIGN_IDENTITY= CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO "OTHER_SWIFT_FLAGS=\$(inherited) -Xfrontend -solver-expression-time-threshold=40" \
  > "$work/archive.log" 2>&1 || { grep -E 'error:|While running pass|^ for ' "$work/archive.log" | sort -u || true; tail -40 "$work/archive.log"; exit 1; }
kill $guard 2>/dev/null || true
cp -R "$work/CyberWatch.xcarchive/Products/Applications/CyberWatch.app" "$work/Payload/"
app="$work/Payload/CyberWatch.app"
watch="$app/Watch/CyberWatchRemote.app"
mv "$(find "$app/Watch" -maxdepth 1 -name '*.app')" "$watch"
# Structure acceptée sur un iPhone réel : sans extension, sans signature, noms sans espace.
# La première IPA (complications, signature ad hoc) était refusée par iOS (« intégrité non vérifiée »).
rm -rf "$watch/PlugIns"
mv "$watch/$(plutil -extract CFBundleExecutable raw "$watch/Info.plist")" "$watch/CyberWatchRemote"
for k in CFBundleExecutable CFBundleName; do plutil -replace $k -string CyberWatchRemote "$watch/Info.plist"; done
plutil -replace WKRunsIndependentlyOfCompanionApp -bool NO "$watch/Info.plist"
plutil -remove 'MinimumOSVersion~ipad' "$watch/Info.plist" 2>/dev/null || true
for f in "$app"/Frameworks/*.dylib; do
  [ -e "$f" ] || continue
  if lipo -archs "$f" | grep -q arm64e; then lipo "$f" -thin arm64 -output "$f.thin"; mv "$f.thin" "$f"; fi
done
for b in "$app/CyberWatch" "$watch/CyberWatchRemote"; do codesign --remove-signature "$b" 2>/dev/null || true; done
find "$app" -name _CodeSignature -prune -exec rm -rf {} +
id=$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")
[ "$(plutil -extract WKCompanionAppBundleIdentifier raw "$watch/Info.plist")" = "$id" ]
[ "$(plutil -extract CFBundleIdentifier raw "$watch/Info.plist")" = "$id.watchkitapp" ]
lipo -archs "$watch/$(plutil -extract CFBundleExecutable raw "$watch/Info.plist")"
# Une app dont une fonction écrit hors de sa place se ferme sur l'iPhone : on ne la livre pas.
python3 -I Scripts/async-frames.py "$app/CyberWatch" "$watch/CyberWatchRemote"
(cd "$work" && zip -qr -X "$out" Payload)
unzip -tq "$out"
ls -l "$out"; shasum -a 256 "$out"

# Signature ad hoc du seul exécutable de la montre, pour y inscrire la demande ; AltStore signe ensuite l'ensemble.
heart=${out%.ipa}-coeur.ipa; bin=$work/CyberWatchRemote
rm -f "$heart"; cp "$watch/CyberWatchRemote" "$bin"
codesign -f -s - -i "$id.watchkitapp" --entitlements Apps/Config/WatchHealth.entitlements "$bin"
codesign -d --entitlements - --xml "$bin" 2>/dev/null | grep -q com.apple.developer.healthkit
cp "$bin" "$watch/CyberWatchRemote"
(cd "$work" && zip -qr -X "$heart" Payload)
unzip -tq "$heart"
ls -l "$heart"
