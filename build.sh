#!/bin/bash
# Compiles keys.swift and Sources/ into keys.app next to this script.
#
# Signs ad hoc by default. macOS ties privacy permissions to the signature, so an ad-hoc rebuild
# loses them. To keep them, sign with your own certificate (see: security find-identity -v -p codesigning):
#   CODESIGN_IDENTITY="Apple Development" ./build.sh
set -euo pipefail
cd "$(dirname "$0")"

APP="keys.app"
MIN_MACOS="13.0"
TARGET="$(uname -m)-apple-macos${MIN_MACOS}"
SOURCES=("$PWD/keys.swift" "$PWD"/Sources/*.swift)

BUILD="$(mktemp -d -t keys)"
trap 'rm -rf "$BUILD"' EXIT

# App Intents are only visible to Shortcuts through metadata, which needs a tool from full Xcode.
SWIFTC="$(xcrun --find swiftc)"
TOOLCHAIN="${SWIFTC%/usr/bin/swiftc}"
PROTOCOLS="$TOOLCHAIN/usr/share/swift/SwiftConstantValues/AppIntents.json"
INTENT_FLAGS=()
if xcrun --find appintentsmetadataprocessor >/dev/null 2>&1 && [[ -f "$PROTOCOLS" ]]; then
    # The compiler wants just the list of protocol names, not the versioned file around it.
    plutil -extract constValueProtocols json -o "$BUILD/protocols.json" "$PROTOCOLS"
    INTENT_FLAGS=(-emit-const-values-path "$BUILD/keys.swiftconstvalues"
                  -Xfrontend -const-gather-protocols-file -Xfrontend "$BUILD/protocols.json")
fi

# Compile first, so a failed build leaves any existing keys.app untouched.
swiftc -O -wmo -swift-version 6 -parse-as-library \
    -module-name keys \
    -target "$TARGET" \
    ${INTENT_FLAGS[@]+"${INTENT_FLAGS[@]}"} \
    -o "$BUILD/keys" \
    "${SOURCES[@]}"

if [[ ${#INTENT_FLAGS[@]} -gt 0 ]]; then
    printf '%s\n' "${SOURCES[@]}" > "$BUILD/sources.txt"
    echo "$BUILD/keys.swiftconstvalues" > "$BUILD/constvalues.txt"
    if ! xcrun appintentsmetadataprocessor \
        --output "$BUILD" \
        --toolchain-dir "$TOOLCHAIN" \
        --module-name keys \
        --sdk-root "$(xcrun --show-sdk-path)" \
        --xcode-version "$(xcodebuild -version | awk 'END { print $NF }')" \
        --platform-family macOS \
        --deployment-target "$MIN_MACOS" \
        --target-triple "$TARGET" \
        --source-file-list "$BUILD/sources.txt" \
        --swift-const-vals-list "$BUILD/constvalues.txt" \
        --force > "$BUILD/intents.log" 2>&1; then
        cat "$BUILD/intents.log" >&2
        exit 1
    fi
    grep -iE 'warning|error' "$BUILD/intents.log" >&2 || true
else
    echo "Note: full Xcode not found, so Shortcuts actions are left out of this build."
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
install -m 755 "$BUILD/keys" "$APP/Contents/MacOS/keys"
install -m 644 AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
if [[ -d "$BUILD/Metadata.appintents" ]]; then
    cp -R "$BUILD/Metadata.appintents" "$APP/Contents/Resources/"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>keys</string>
    <key>CFBundleExecutable</key>
    <string>keys</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>local.keys</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>2.0</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>local.keys</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>keys</string>
            </array>
        </dict>
    </array>
    <key>LSMinimumSystemVersion</key>
    <string>${MIN_MACOS}</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>keys listens to the microphone to pulse the keyboard in time with music. Nothing is recorded.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>keys lets other apps and shortcuts control the keyboard light.</string>
</dict>
</plist>
PLIST

# The signature seals the bundle and its Info.plist.
codesign --force --sign "${CODESIGN_IDENTITY:--}" "$APP"

echo "Built $PWD/$APP"
