#!/usr/bin/env bash
# Produce the same macOS bundle as build_debug_app.sh plus the phone APK.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build_debug_app.sh
# Avoid carrying native DWARF and skip the emulator ABI on development Macs.
CARGO_PROFILE_DEV_DEBUG=0 CARGO_PROFILE_DEV_INCREMENTAL=false ./scripts/build_android.sh --debug --phone-only
dest="$HOME/Desktop/Templar Wallet Debug-arm64-v8a.apk"
cp apps/gui/build/app/outputs/flutter-apk/app-arm64-v8a-debug.apk "$dest"
printf 'Android → %s\n' "$dest"
