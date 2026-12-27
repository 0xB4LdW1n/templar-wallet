#!/bin/bash
# Package the unified macOS Testnet4 build without altering the release bundle.
set -euo pipefail
cd "$(dirname "$0")/.."
source_app="apps/gui/build/macos/Build/Products/Release/templar_wallet.app"
out="${1:?Supply an unused path ending in .app}"
[[ "$out" == *.app && ! -e "$out" && ! -L "$out" ]] || { echo "Choose a new .app path" >&2; exit 1; }
scratch=$(mktemp -d)
name='Templar Wallet Testnet4'
id=dev.templarwallet.templarWallet.testnet4
entitlements=apps/gui/macos/Runner/Release.entitlements
plutil -extract com\\.apple\\.security\\.network\\.server raw "$entitlements" | grep -qx true
app="$scratch/$name.app"
ditto "$source_app" "$app"
plist="$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$id" "$plist"
plutil -replace CFBundleDisplayName -string "$name" "$plist"
plutil -replace CFBundleName -string "$name" "$plist"
plutil -remove CFBundleURLTypes "$plist"
resources="$app/Contents/Frameworks/App.framework/Resources/flutter_assets/assets/images"
for svg in tor.svg tor-logo.svg; do cmp "apps/gui/assets/images/$svg" "$resources/$svg"; done
codesign --force --sign - --entitlements "$entitlements" "$app"
codesign --verify --deep --strict --verbose=1 "$app"
for file in "$app/Contents/MacOS/templar_wallet" "$app/Contents/Frameworks/libwallet_ffi.dylib"; do
  lipo "$file" -verify_arch arm64 x86_64
done
for cpu in arm64 x86_64; do
  arch -"$cpu" /usr/bin/python3 scripts/check_testnet4.py "$app/Contents/Frameworks/libwallet_ffi.dylib"
done
[[ ! -e "$out" && ! -L "$out" ]] || exit 1
mv -n "$app" "$out"
codesign --verify --deep --strict --verbose=1 "$out"
echo "$out"
