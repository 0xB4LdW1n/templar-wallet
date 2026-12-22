#!/bin/bash
# Package the unified macOS Testnet4 build without altering the release bundle.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${ENGINE:?Set ENGINE to the matching local templarlib checkout}"
source_app="apps/gui/build/macos/Build/Products/Release/templar_wallet.app"
out="${1:?Supply an unused path ending in .app}"
[[ "$out" == *.app && ! -e "$out" && ! -L "$out" ]] || { echo "Choose a new .app path" >&2; exit 1; }
scratch=$(mktemp -d)
name='Templar Wallet Testnet4'
id=dev.templarwallet.templarWallet.testnet4
entitlements=apps/gui/macos/Runner/Release.entitlements
cp "$entitlements" "$scratch/tor.plist"
entitlements="$scratch/tor.plist"
# Inherited by the helper, which binds only 127.0.0.1 on an ephemeral port.
plutil -insert com\\.apple\\.security\\.network\\.server -bool true "$entitlements"
plutil -extract com\\.apple\\.security\\.network\\.server raw "$entitlements" | grep -qx true
nm -gU "$source_app/Contents/Frameworks/libwallet_ffi.dylib" | grep ' _wallet_set_route$' >/dev/null
grep -q 'VEVNUExBUl9UT1I9dHJ1ZQ==' apps/gui/macos/Flutter/ephemeral/Flutter-Generated.xcconfig
app="$scratch/$name.app"
ditto "$source_app" "$app"
plist="$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$id" "$plist"
plutil -replace CFBundleDisplayName -string "$name" "$plist"
plutil -replace CFBundleName -string "$name" "$plist"
plutil -remove CFBundleURLTypes "$plist"
resources="$app/Contents/Frameworks/App.framework/Resources/flutter_assets/assets/images"
for svg in tor.svg tor-logo.svg; do cmp "apps/gui/assets/images/$svg" "$resources/$svg"; done
mkdir -p "$app/Contents/Helpers"
helper="$app/Contents/Helpers/tor_check"
lipo -create "$ENGINE/target/debug/examples/tor_check" "$ENGINE/target/x86_64-apple-darwin/debug/examples/tor_check" -output "$helper"
strip -S "$helper"
cat > "$scratch/inherit.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
  <key>com.apple.security.app-sandbox</key><true/>
  <key>com.apple.security.inherit</key><true/>
</dict></plist>
PLIST
codesign --force --sign - --entitlements "$scratch/inherit.plist" "$helper"
codesign --force --sign - --entitlements "$entitlements" "$app"
codesign --verify --deep --strict --verbose=1 "$app"
for file in "$helper" "$app/Contents/MacOS/templar_wallet" "$app/Contents/Frameworks/libwallet_ffi.dylib"; do
  lipo "$file" -verify_arch arm64 x86_64
done
for cpu in arm64 x86_64; do
  arch -"$cpu" /usr/bin/python3 scripts/check_testnet4.py "$app/Contents/Frameworks/libwallet_ffi.dylib"
done
[[ ! -e "$out" && ! -L "$out" ]] || exit 1
mv -n "$app" "$out"
codesign --verify --deep --strict --verbose=1 "$out"
echo "$out"
