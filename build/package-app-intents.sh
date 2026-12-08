#!/usr/bin/env bash
set -euo pipefail

app_contents=$1
swift_bin_dir=$2
deployment_target=$3
source_file="$PWD/app/Sources/Brim/Intents/BrimAppIntents.swift"
sdk_path=$(xcrun --sdk macosx --show-sdk-path)
target="arm64-apple-macos$deployment_target"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/brim-app-intents.XXXXXX")
trap 'rm -r "$scratch"' EXIT

# SwiftPM builds the executable. Extract App Intents metadata for the macOS app bundle.
printf '%s\n' '["AppIntent","AppEnum","AppShortcutsProvider"]' > "$scratch/protocols.json"
xcrun swiftc -c -parse-as-library -swift-version 6 -module-name Brim \
    -I "$swift_bin_dir" -I "$swift_bin_dir/Modules" -sdk "$sdk_path" -target "$target" \
    -emit-const-values -Xfrontend -const-gather-protocols-file -Xfrontend "$scratch/protocols.json" \
    -o "$scratch/BrimAppIntents.o" "$source_file"

printf '%s\n' "$source_file" > "$scratch/sources"
printf '%s\n' "$scratch/BrimAppIntents.swiftconstvalues" > "$scratch/constants"
xcrun appintentsmetadataprocessor --output "$app_contents/Resources" \
    --toolchain-dir "$(dirname "$(dirname "$(xcrun --find swiftc)")")" --module-name Brim \
    --sdk-root "$sdk_path" --xcode-version "$(xcodebuild -version | awk '/Build version/ {print $3}')" \
    --platform-family macOS --deployment-target "$deployment_target" --target-triple "$target" \
    --source-file-list "$scratch/sources" --swift-const-vals-list "$scratch/constants"

xcrun xcstringstool compile app/Localizations/AppShortcuts.xcstrings --output-directory "$app_contents/Resources"
