#!/bin/bash
set -euo pipefail

APP_NAME="openOwl"
DISPLAY_NAME="OpenOwl"
SCHEME="openOwl"
TEAM_ID="${TEAM_ID:-C3NL524YS6}"
ASC_KEY_ID="${ASC_KEY_ID:-7S9R2PS464}"
ASC_ISSUER="${ASC_ISSUER:-d252893a-9fb8-47b9-8254-e62c7d8f76fd}"
ASC_KEY="${ASC_KEY:-$HOME/.private_keys/AuthKey_${ASC_KEY_ID}.p8}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
DEVELOPER_ID_APPLICATION="${DEVELOPER_ID_APPLICATION:-Developer ID Application: LU CANWEI ($TEAM_ID)}"

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$PROJECT_DIR/build"
ARCHIVE_PATH="$BUILD_DIR/$APP_NAME.xcarchive"
EXPORT_PATH="$BUILD_DIR/export"
APP_PATH="$EXPORT_PATH/$APP_NAME.app"
VERSION=$(grep 'MARKETING_VERSION' "$PROJECT_DIR/project.yml" | head -1 | sed 's/.*: *"\(.*\)"/\1/')
DMG_FINAL="$BUILD_DIR/${DISPLAY_NAME}-${VERSION}.dmg"
DMG_STAGING="$BUILD_DIR/dmg-staging"
MOUNT_POINT=""

run_apple_direct() {
    local apple_no_proxy="timestamp.apple.com,.apple.com,.amazonaws.com"
    if [ -n "${NO_PROXY:-}" ]; then
        apple_no_proxy="${NO_PROXY},${apple_no_proxy}"
    fi
    env NO_PROXY="$apple_no_proxy" no_proxy="$apple_no_proxy" "$@"
}

detach_mount() {
    local mount_point="$1"
    local attempt
    for attempt in 1 2 3 4 5; do
        if hdiutil detach "$mount_point" >/dev/null 2>&1; then
            return 0
        fi
        sleep 1
    done
    hdiutil detach -force "$mount_point" >/dev/null
}

detach_existing_dmg() {
    local mount_point
    while IFS= read -r mount_point; do
        if [ -n "$mount_point" ]; then
            echo ">>> Detach existing DMG at $mount_point..."
            detach_mount "$mount_point"
        fi
    done < <(
        hdiutil info | awk -v image="$DMG_FINAL" '
            $0 == "image-path      : " image { found = 1; next }
            found && index($0, "/Volumes/") {
                sub(/^.*\t/, "")
                print
                found = 0
            }
            /^=+$/ { found = 0 }
        '
    )
}

cleanup() {
    if [ -n "$MOUNT_POINT" ]; then
        detach_mount "$MOUNT_POINT" >/dev/null 2>&1 || true
    fi
    rm -rf "$DMG_STAGING"
}

assert_no_disallowed_xattrs() {
    local target="$1"
    local raw
    # Judge the scan and the match separately. Wrapping both in `|| true` (which
    # `grep` needs, since "no match" exits 1) also swallowed xattr's own
    # failures — a bad path or an unreadable bundle produced an empty result and
    # the gate reported success, shipping a package it had never actually
    # inspected.
    if ! raw=$(xattr -lr "$target" 2>&1); then
        echo "ERROR: could not scan extended attributes of $target"
        echo "$raw"
        exit 1
    fi

    local disallowed
    disallowed=$(printf '%s\n' "$raw" \
        | grep -E 'com\.apple\.(FinderInfo|ResourceFork)' \
        | head -20 \
        || true)
    if [ -n "$disallowed" ]; then
        echo "ERROR: Disallowed extended attributes found in $target"
        echo "$disallowed"
        exit 1
    fi
}

verify_dmg_app() {
    local attach_output
    local mounted_app
    attach_output=$(hdiutil attach -readonly -nobrowse "$DMG_FINAL")
    MOUNT_POINT=$(echo "$attach_output" | sed -n 's|^.*\(/Volumes/.*\)$|\1|p' | tail -1)
    if [ -z "$MOUNT_POINT" ]; then
        echo "ERROR: Unable to determine DMG mount point"
        exit 1
    fi

    mounted_app="$MOUNT_POINT/$APP_NAME.app"
    codesign --verify --deep --strict --verbose=2 "$mounted_app"
    assert_no_disallowed_xattrs "$mounted_app"

    detach_mount "$MOUNT_POINT"
    MOUNT_POINT=""
}

trap cleanup EXIT

echo "=== Building $DISPLAY_NAME v$VERSION ==="

# Bump CFBundleVersion (build number) so every archive/DMG is unique.
# Override with BUILD_NUMBER=123 to pin a specific value (e.g. CI restore).
# project.yml is the source of truth — xcodegen regenerates the pbxproj
# from it right below, so the archive carries the bumped value.
if [ -z "${BUILD_NUMBER:-}" ]; then
    BUILD_NUMBER=$(grep 'CURRENT_PROJECT_VERSION' "$PROJECT_DIR/project.yml" | head -1 | sed 's/.*: *"\(.*\)"/\1/')
    BUILD_NUMBER=$((BUILD_NUMBER + 1))
    echo ">>> Build number auto-bumped to $BUILD_NUMBER"
else
    echo ">>> Build number pinned to $BUILD_NUMBER"
fi
sed -i '' "s/CURRENT_PROJECT_VERSION: *\"[0-9]*\"/CURRENT_PROJECT_VERSION: \"$BUILD_NUMBER\"/" "$PROJECT_DIR/project.yml"

detach_existing_dmg
mkdir -p "$BUILD_DIR"
find "$BUILD_DIR" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
cd "$PROJECT_DIR"

if [ -z "$NOTARY_PROFILE" ] && [ ! -f "$ASC_KEY" ]; then
    echo "ERROR: App Store Connect API key not found: $ASC_KEY"
    echo "Set ASC_KEY=/path/to/AuthKey_${ASC_KEY_ID}.p8 or NOTARY_PROFILE=<keychain-profile>."
    exit 1
fi

echo ">>> xcodegen..."
xcodegen generate

echo ">>> Archive..."
xcodebuild archive \
    -scheme "$SCHEME" \
    -configuration Release \
    -archivePath "$ARCHIVE_PATH" \
    CODE_SIGN_STYLE=Automatic \
    DEVELOPMENT_TEAM="$TEAM_ID" \
    | tail -5

echo ">>> Export (Developer ID + automatic notarization)..."
mkdir -p "$EXPORT_PATH"
cat > "$BUILD_DIR/export-options.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>developer-id</string>
    <key>teamID</key>
    <string>$TEAM_ID</string>
    <key>signingStyle</key>
    <string>automatic</string>
</dict>
</plist>
PLIST

# The export step signs inside Xcode's distribution pipeline, whose codesign
# occasionally fails to fetch an RFC3161 timestamp ("A timestamp was expected
# but was not found") even when timestamp.apple.com is reachable from a plain
# `codesign` call. It is transient: one retry has always cleared it, so retry
# instead of making a human re-run the whole archive.
export_attempt=1
export_max=3
while true; do
    if run_apple_direct xcodebuild -exportArchive \
        -archivePath "$ARCHIVE_PATH" \
        -exportOptionsPlist "$BUILD_DIR/export-options.plist" \
        -exportPath "$EXPORT_PATH" \
        > "$BUILD_DIR/export.log" 2>&1; then
        tail -10 "$BUILD_DIR/export.log"
        break
    fi

    tail -10 "$BUILD_DIR/export.log"
    if grep -q "A timestamp was expected but was not found" "$BUILD_DIR/export.log" \
        && [ "$export_attempt" -lt "$export_max" ]; then
        export_attempt=$((export_attempt + 1))
        echo ">>> Timestamp fetch failed during export; retry $export_attempt/$export_max..."
        rm -rf "$EXPORT_PATH"
        sleep 3
        continue
    fi
    echo "ERROR: export failed (see $BUILD_DIR/export.log)"
    exit 1
done

if [ ! -d "$APP_PATH" ]; then
    echo "ERROR: App not found"; ls -la "$EXPORT_PATH/"; exit 1
fi

echo ">>> Verify signature..."
codesign --verify --deep --strict "$APP_PATH"
codesign -dvv "$APP_PATH" 2>&1 | grep "Authority"

echo ">>> Create DMG..."
rm -rf "$DMG_STAGING"
rm -f "$DMG_FINAL"
mkdir -p "$DMG_STAGING"
ditto --norsrc --noextattr --noqtn --noacl "$APP_PATH" "$DMG_STAGING/$APP_NAME.app"
assert_no_disallowed_xattrs "$DMG_STAGING/$APP_NAME.app"
codesign --verify --deep --strict "$DMG_STAGING/$APP_NAME.app"
ln -s /Applications "$DMG_STAGING/Applications"
hdiutil create \
    -ov \
    -format UDZO \
    -fs "HFS+" \
    -volname "$DISPLAY_NAME" \
    -srcfolder "$DMG_STAGING" \
    -imagekey zlib-level=9 \
    "$DMG_FINAL"
rm -rf "$DMG_STAGING"

echo ">>> Verify packaged app..."
verify_dmg_app

echo ">>> Sign DMG..."
run_apple_direct codesign --sign "$DEVELOPER_ID_APPLICATION" "$DMG_FINAL"
codesign --verify --verbose=2 "$DMG_FINAL"

echo ">>> Notarize..."
if [ -n "$NOTARY_PROFILE" ]; then
    run_apple_direct xcrun notarytool submit "$DMG_FINAL" \
        --keychain-profile "$NOTARY_PROFILE" \
        --wait
else
    run_apple_direct xcrun notarytool submit "$DMG_FINAL" \
        --key "$ASC_KEY" \
        --key-id "$ASC_KEY_ID" \
        --issuer "$ASC_ISSUER" \
        --wait
fi

echo ">>> Staple..."
xcrun stapler staple "$DMG_FINAL"
xcrun stapler validate "$DMG_FINAL"

echo ">>> Gatekeeper assessment..."
if ! spctl --assess --type open --context context:primary-signature --verbose "$DMG_FINAL" 2>&1; then
    echo "ERROR: Gatekeeper rejected $DMG_FINAL"
    exit 1
fi

echo ""
echo "=== Done: $DMG_FINAL ==="
ls -lh "$DMG_FINAL"
