#!/bin/bash
# Builds build/DogTags.pkg, an installer that puts DogTags.app in /Applications for all users.
#
#   Tools/make-installer.sh
#
# By default the app is ad-hoc signed and the installer is unsigned. That's fine on the Mac that built
# it, but macOS blocks a downloaded copy until the user clicks Open Anyway. To sign for distribution
# with a Developer ID, set these first (the release workflow does this on GitHub):
#
#   DEVELOPER_ID_APPLICATION   the identity that signs the app, "Developer ID Application: Name (TEAMID)"
#   DEVELOPER_ID_INSTALLER     the identity that signs the installer, "Developer ID Installer: Name (TEAMID)"
#
# To also notarize the signed installer with Apple and staple the ticket to it, set either
#
#   NOTARY_PROFILE             a profile saved with `xcrun notarytool store-credentials`, or
#   NOTARY_KEY_PATH, NOTARY_KEY_ID, NOTARY_ISSUER_ID
#                              an App Store Connect API key: the .p8 file, its key ID and its issuer ID
set -euo pipefail

cd "$(dirname "$0")/.."
WORK="$PWD/build/Installer"
OUTPUT="$PWD/build/DogTags.pkg"
fail() { echo "make-installer: $*" >&2; exit 1; }

NOTARIZE=false
if [ -n "${NOTARY_PROFILE:-}" ] || [ -n "${NOTARY_KEY_PATH:-}" ]; then
    NOTARIZE=true
    [ -n "${DEVELOPER_ID_APPLICATION:-}" ] && [ -n "${DEVELOPER_ID_INSTALLER:-}" ] \
        || fail "notarizing needs both DEVELOPER_ID_APPLICATION and DEVELOPER_ID_INSTALLER"
    if [ -z "${NOTARY_PROFILE:-}" ]; then
        [ -f "$NOTARY_KEY_PATH" ] && [ -n "${NOTARY_KEY_ID:-}" ] && [ -n "${NOTARY_ISSUER_ID:-}" ] \
            || fail "an API key needs NOTARY_KEY_PATH (an existing .p8 file), NOTARY_KEY_ID and NOTARY_ISSUER_ID"
    fi
fi

rm -rf "$WORK" "$OUTPUT"
mkdir -p "$WORK/root" "$WORK/packages"

# 1. A Release archive of the app, for Macs with Apple silicon. The build log is only shown if it fails.
echo "Building DogTags.app…"
if ! xcodebuild -project DogTags.xcodeproj -scheme DogTags -configuration Release \
        -derivedDataPath "$WORK/DerivedData" -archivePath "$WORK/DogTags.xcarchive" \
        ARCHS=arm64 ONLY_ACTIVE_ARCH=NO archive > "$WORK/build.log" 2>&1; then
    grep -E "error:|\*\* ARCHIVE FAILED" "$WORK/build.log" || tail -40 "$WORK/build.log"
    echo "The build failed. The full log is in $WORK/build.log" >&2
    exit 1
fi
APP="$WORK/DogTags.xcarchive/Products/Applications/DogTags.app"
codesign --verify --strict --deep "$APP"

# The update installer service inside the app installs updates, which the app's sandbox can't: it must be there,
# and not sandboxed itself.
INSTALLER_SERVICE="$APP/Contents/XPCServices/UpdateInstaller.xpc"
[ -d "$INSTALLER_SERVICE" ] || fail "the app has no update installer service ($INSTALLER_SERVICE)"
if codesign -d --entitlements - --xml "$INSTALLER_SERVICE" 2>/dev/null | grep -q "com.apple.security.app-sandbox"; then
    fail "the update installer service is sandboxed, so it couldn't install updates"
fi
# It must also run in the app's security session: in one of its own, macOS can't show the password dialog.
[ "$(/usr/libexec/PlistBuddy -c "Print :XPCService:JoinExistingSession" "$INSTALLER_SERVICE/Contents/Info.plist" 2>/dev/null)" = "true" ] \
    || fail "the update installer service doesn't join the app's session, so macOS couldn't ask for the password"

# The two extensions that show badges in Finder: macOS only runs them sandboxed, with an identifier that starts with the app's, and
# goes by their version to tell new ones from the ones it knows.
EXTENSIONS=("$APP/Contents/PlugIns/Thumbnails.appex" "$APP/Contents/PlugIns/Preview.appex")
plist() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist" 2>/dev/null; }
entitled() { codesign -d --entitlements - --xml "$1" 2>/dev/null | plutil -extract "${2//./\\.}" raw -o - - 2>/dev/null; }
check_extensions() {
    local extension key
    # The app itself is signed again with what's read from it, and if that were nothing, it would have no sandbox.
    [ "$(entitled "$APP" com.apple.security.app-sandbox)" = "true" ] || fail "the app isn't sandboxed, so it lost its entitlements"
    for extension in "${EXTENSIONS[@]}"; do
        [ -d "$extension" ] || fail "the app has no $(basename "$extension"), so Finder couldn't show badges"
        [ "$(entitled "$extension" com.apple.security.app-sandbox)" = "true" ] || fail "$(basename "$extension") isn't sandboxed, so macOS wouldn't run it"
        case "$(plist "$extension" CFBundleIdentifier)" in
            "$(plist "$APP" CFBundleIdentifier)".*) ;;
            *) fail "$(basename "$extension")'s identifier doesn't start with the app's" ;;
        esac
        for key in CFBundleShortVersionString CFBundleVersion LSMinimumSystemVersion; do
            [ -n "$(plist "$APP" $key)" ] && [ "$(plist "$extension" $key)" = "$(plist "$APP" $key)" ] || fail "$(basename "$extension")'s $key isn't the app's"
        done
    done
}
check_extensions

info() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Contents/Info.plist"; }
IDENTIFIER=$(info CFBundleIdentifier)
VERSION=$(info CFBundleShortVersionString)
MIN_OS=$(info LSMinimumSystemVersion)
HOST_ARCHS=$(lipo -archs "$APP/Contents/MacOS/DogTags" | tr ' ' ',')

# 2. With a Developer ID, sign the app again for distribution: the hardened runtime, a secure timestamp, and the same
#    entitlements the build gave it. Its nested code, the update installer service and the Finder extensions, is signed first, the
#    same way with its own entitlements (the service has none), so the app's signature seals theirs. The entitlements are all read
#    before anything is signed again.
if [ -n "${DEVELOPER_ID_APPLICATION:-}" ]; then
    SIGNED=("$INSTALLER_SERVICE" "${EXTENSIONS[@]}" "$APP")
    for bundle in "${SIGNED[@]}"; do
        codesign -d --entitlements - --xml "$bundle" > "$WORK/$(basename "$bundle").entitlements" 2>/dev/null || true
    done
    for bundle in "${SIGNED[@]}"; do
        echo "Signing $(basename "$bundle") with the Developer ID…"
        if [ -s "$WORK/$(basename "$bundle").entitlements" ]; then
            codesign --force --options runtime --timestamp --entitlements "$WORK/$(basename "$bundle").entitlements" \
                --sign "$DEVELOPER_ID_APPLICATION" "$bundle"
        else
            codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APPLICATION" "$bundle"
        fi
    done
    codesign --verify --strict --deep "$APP"
    # Still what they were, now that they're signed again.
    check_extensions
    for bundle in "${SIGNED[@]}"; do
        [[ "$(codesign -d --verbose "$bundle" 2>&1)" =~ flags=[^\ ]*runtime ]] || fail "$(basename "$bundle") was signed without the hardened runtime"
        # Apple doesn't notarize what a debugger may be attached to.
        [ "$(entitled "$bundle" com.apple.security.get-task-allow)" != "true" ] || fail "$(basename "$bundle") is signed for debugging"
    done
fi

# 3. The app package. Installers normally update any other copy of an app they find on the disk
#    (in a build folder, say) instead of installing it where they should, so relocation is turned off.
echo "Packaging…"
ditto "$APP" "$WORK/root/DogTags.app"
pkgbuild --quiet --analyze --root "$WORK/root" "$WORK/components.plist"
index=0
while plutil -extract "$index" xml1 -o /dev/null "$WORK/components.plist" 2>/dev/null; do
    plutil -replace "$index.BundleIsRelocatable" -bool NO "$WORK/components.plist"
    index=$((index + 1))
done
pkgbuild --quiet --root "$WORK/root" --component-plist "$WORK/components.plist" --install-location /Applications \
    --identifier "$IDENTIFIER" --version "$VERSION" "$WORK/packages/DogTagsApp.pkg"

# 4. The installer: the startup disk only, macOS $MIN_OS or later, and Macs with Apple silicon only (Installer refuses
#    any other Mac). Signed when there's a Developer ID.
cat > "$WORK/Distribution.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
    <title>DogTags</title>
    <options customize="never" require-scripts="false" hostArchitectures="$HOST_ARCHS"/>
    <domains enable_anywhere="false" enable_currentUserHome="false" enable_localSystem="true"/>
    <volume-check>
        <allowed-os-versions>
            <os-version min="$MIN_OS"/>
        </allowed-os-versions>
    </volume-check>
    <choices-outline>
        <line choice="default">
            <line choice="$IDENTIFIER"/>
        </line>
    </choices-outline>
    <choice id="default"/>
    <choice id="$IDENTIFIER" visible="false">
        <pkg-ref id="$IDENTIFIER"/>
    </choice>
    <pkg-ref id="$IDENTIFIER" version="$VERSION" onConclusion="none">#DogTagsApp.pkg</pkg-ref>
</installer-gui-script>
EOF
if [ -n "${DEVELOPER_ID_INSTALLER:-}" ]; then
    echo "Signing the installer with the Developer ID…"
    productbuild --quiet --distribution "$WORK/Distribution.xml" --package-path "$WORK/packages" \
        --sign "$DEVELOPER_ID_INSTALLER" --timestamp "$OUTPUT"
    pkgutil --check-signature "$OUTPUT" > /dev/null
else
    productbuild --quiet --distribution "$WORK/Distribution.xml" --package-path "$WORK/packages" "$OUTPUT"
fi

# 5. Notarization: Apple checks the installer and the app inside it, then the ticket is stapled to the
#    installer so Gatekeeper accepts it even offline.
notary() {
    if [ -n "${NOTARY_PROFILE:-}" ]; then
        xcrun notarytool "$@" --keychain-profile "$NOTARY_PROFILE"
    else
        xcrun notarytool "$@" --key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID"
    fi
}
if $NOTARIZE; then
    echo "Notarizing with Apple (usually a few minutes)…"
    notary submit "$OUTPUT" --wait --timeout 1h --output-format json > "$WORK/notary.json" || true
    STATUS=$(plutil -extract status raw -o - "$WORK/notary.json" 2>/dev/null || echo "no answer")
    if [ "$STATUS" != Accepted ]; then
        SUBMISSION=$(plutil -extract id raw -o - "$WORK/notary.json" 2>/dev/null || true)
        [ -n "$SUBMISSION" ] && notary log "$SUBMISSION" "$WORK/notary-log.json" > /dev/null 2>&1 && cat "$WORK/notary-log.json"
        fail "notarization failed ($STATUS). Apple's answer is in $WORK/notary.json"
    fi
    xcrun stapler staple -q "$OUTPUT"
    xcrun stapler validate -q "$OUTPUT"
    spctl --assess --type install "$OUTPUT" 2>/dev/null || fail "Gatekeeper doesn't accept the notarized installer"
fi

if $NOTARIZE; then STATE="signed with the Developer ID and notarized"
elif [ -n "${DEVELOPER_ID_APPLICATION:-}" ] && [ -n "${DEVELOPER_ID_INSTALLER:-}" ]; then STATE="signed with the Developer ID, not notarized"
elif [ -n "${DEVELOPER_ID_APPLICATION:-}" ]; then STATE="app signed with the Developer ID, installer unsigned, not notarized"
elif [ -n "${DEVELOPER_ID_INSTALLER:-}" ]; then STATE="app ad-hoc signed, installer signed with the Developer ID, not notarized"
else STATE="ad-hoc signed, not notarized"
fi
echo "Built $OUTPUT (DogTags $VERSION, $IDENTIFIER, $HOST_ARCHS, $STATE)"
