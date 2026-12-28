#!/bin/bash
# Builds an unsigned AltStore Classic IPA that can install Apple Watch apps with a free account:
# GambleGuy/AltStore-Watch-WireGuard (AltStore Classic 2.3.1 + draft PR #1859 + watch registration
# and transfer), WITHOUT its WireGuard part (LocalDevVPN is used instead), plus its dependency
# patches (AltSign watchOS devices, ldid arm64_32, idevice watch install), the Apple sign-in fixes
# and a first-launch UDID prompt. Pinned to reviewed commits. Run on a Mac with Xcode and rustup. Output: AltStore-Watch.ipa
set -euo pipefail

FORK=https://github.com/GambleGuy/AltStore-Watch-WireGuard
FORK_COMMIT=a6bbeff094410a76420eccf960c5a042e4513b44   # reviewed 2026-12-21
WIREGUARD_COMMIT=d853801                                 # reverted
ALTSIGN_SIGNIN_BASE=e639bdfbea185d5c229b11f62e25c5d78649d5c4      # rileytestut/AltSign the fork starts from
ALTSIGN_SIGNIN_COMMIT=c1619b50afcca49213ea57e62755e2fa2688a1e4    # reviewed 2026-12-22
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-$PWD/altstore-build}
OUT=${OUT:-$PWD/AltStore-Watch.ipa}

rm -rf "$WORK"
git clone -q "$FORK" "$WORK"
cd "$WORK"
git checkout -q "$FORK_COMMIT"
git -c user.name=build -c user.email=build@localhost revert --no-edit "$WIREGUARD_COMMIT"
git submodule update --init --recursive --depth 50 || git submodule update --init --recursive

P=$WORK/docs/watch-and-wireguard/patches
(cd Dependencies/AltSign && git apply "$P/AltSign-watchos-devices.patch")
(cd Dependencies/AltSign/Dependencies/ldid && git apply "$P/ldid-arm64_32.patch")
(cd Dependencies/idevice && git apply "$P/idevice-1-watch-install.patch")
# Apple sign-in: official AltSign fixes of November-December 2026 (SMS code, User-Agent). The fork's
# own AltSign commit does not touch this file, checked below.
SIGNIN=AltSign/Sources/ALTAppleAPI+Authentication.swift
(
  cd Dependencies/AltSign
  git fetch -q --depth 50 https://github.com/rileytestut/AltSign.git "$ALTSIGN_SIGNIN_COMMIT"
  git diff --quiet "$ALTSIGN_SIGNIN_BASE" HEAD -- "$SIGNIN"
  git checkout -q "$ALTSIGN_SIGNIN_COMMIT" -- "$SIGNIN"
)
python3 "$HERE/patch_signin.py" AltStore/Operations/FetchAnisetteDataOperation.swift
python3 "$HERE/patch_app_name.py" "Dependencies/AltSign/$SIGNIN" AltStore/Operations/AuthenticationOperation.swift \
  AltStore/Operations/FetchAnisetteDataOperation.swift
python3 "$HERE/patch_appdelegate.py" AltStore/AppDelegate.swift
# The upstream Info.plist carries its developer's UDID: remove it, AltStore asks for this iPhone's.
/usr/libexec/PlistBuddy -c "Delete :ALTDeviceID" AltStore/Info.plist || true
# Xcode 26's clang flags a negation in corecrypto under -Werror=conversion: keep it a warning.
sed -i '' 's/^\(WARNINGS_AS_ERRORS = -Werror=conversion.*\)$/\1 -Wno-error=implicit-int-conversion-on-negation/' \
  Dependencies/AltSign/Dependencies/corecrypto/config/corecrypto.xcconfig
grep -q "Wno-error=implicit-int-conversion-on-negation" Dependencies/AltSign/Dependencies/corecrypto/config/corecrypto.xcconfig

# idevice FFI for the iPhone only, as a local xcframework instead of the release download.
rustup target add aarch64-apple-ios
(
  cd Dependencies/idevice/ffi
  BINDGEN_EXTRA_CLANG_ARGS="--sysroot=$(xcrun --sdk iphoneos --show-sdk-path)" \
    IPHONEOS_DEPLOYMENT_TARGET=17.0 \
    cargo build --release --target aarch64-apple-ios --features obfuscate
)
cd Dependencies/idevice
cp ffi/idevice.h swift/include/idevice.h
rm -rf swift/IDevice.xcframework
xcodebuild -create-xcframework \
  -library target/aarch64-apple-ios/release/libidevice_ffi.a -headers swift/include \
  -output swift/IDevice.xcframework
python3 - <<'PY'
import re
path = "swift/Package.swift"
s = open(path).read()
s, n = re.subn(r'\.binaryTarget\(\s*name: "IDevice",\s*url: "[^"]+",\s*checksum: "[^"]+"\s*\)',
               '.binaryTarget(name: "IDevice", path: "IDevice.xcframework")', s)
assert n == 1, "IDevice binaryTarget not found"
open(path, "w").write(s)
PY
cd "$WORK"

xcodebuild archive \
  -workspace AltStore.xcworkspace \
  -scheme AltStore \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath build/AltStore.xcarchive \
  -skipPackagePluginValidation -skipMacroValidation \
  CODE_SIGN_IDENTITY= CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO DEVELOPMENT_TEAM= \
  | tail -n 300

rm -rf Payload && mkdir Payload
cp -R build/AltStore.xcarchive/Products/Applications/AltStore.app Payload/
# No UDID, certificate or account data in the IPA.
if plutil -extract ALTDeviceID raw Payload/AltStore.app/Info.plist >/dev/null 2>&1; then
  echo "ALTDeviceID encore présent dans l'IPA"; exit 1
fi
plutil -extract CFBundleIdentifier raw Payload/AltStore.app/Info.plist
rm -f "$OUT"
zip -qr -X "$OUT" Payload
unzip -tq "$OUT"
ls -l "$OUT"
