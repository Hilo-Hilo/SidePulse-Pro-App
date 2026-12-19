#!/bin/bash
# Keep local builds and notarized exports separate. Never package development signatures.
set -euo pipefail
cd "$(dirname "$0")/.."
out="${BUILD_ROOT:-$HOME/Library/Developer/Xcode/DerivedData/SidePulseTuner-local}"
src="$out/Build/Products/Release/SidePulse Tuner.app"
dist="$out/Distribution"
readme=docs/INSTALL.txt
mode=local
if [[ $# -eq 2 && "$1" == --notarized-app ]]; then
    mode=notarized
    src="$2"
    readme=docs/INSTALL-signed.txt
    if [[ ! "${SIGN_TEAM:-}" =~ ^[A-Z0-9]{10}$ ]]; then
        echo "Set SIGN_TEAM to the expected Developer ID team." >&2
        exit 2
    fi
elif [[ $# -ne 0 ]]; then
    echo "Usage: Scripts/package.sh [--notarized-app /path/to/SidePulse\\ Tuner.app]" >&2
    exit 2
fi
bundle=io.github.hilo-hilo.SidePulseTuner
plugin=Contents/PlugIns/PulseControls.appex
version=$(plutil -extract CFBundleShortVersionString raw "$src/Contents/Info.plist")
build=$(plutil -extract CFBundleVersion raw "$src/Contents/Info.plist")
if [[ ! "$version" =~ ^[0-9]+(\.[0-9]+){1,2}$ || ! "$build" =~ ^[0-9]+$ ]]; then
    echo "Invalid app version or build number." >&2
    exit 1
fi
name="SidePulse-Tuner-$version-universal.dmg"
mkdir -p "$dist"
if [[ -e "$dist/$name" || -e "$dist/$name.sha256" ]]; then
    echo "Choose an empty build directory. Existing release files will not be replaced." >&2
    exit 1
fi

work=$(mktemp -d)
mounted=0
cleanup() {
    if (( mounted )); then
        diskutil eject "$work/volume" >/dev/null || return 1
    fi
    rm -rf -- "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

check_value() {
    local actual
    actual=$(plutil -extract "$2" raw "$1")
    if [[ "$actual" != "$3" ]]; then
        echo "Unexpected $2. Expected $3." >&2
        exit 1
    fi
}

check_target() {
    local path="$1" identifier="$2" executable="$3" info architectures signature
    info="$path/Contents/Info.plist"
    check_value "$info" CFBundleIdentifier "$identifier"
    check_value "$info" CFBundleShortVersionString "$version"
    check_value "$info" CFBundleVersion "$build"
    check_value "$info" LSMinimumSystemVersion "26.0"
    check_value "$info" CFBundleExecutable "$executable"
    architectures=$(lipo -archs "$path/Contents/MacOS/$executable")
    if [[ " $architectures " != *" arm64 "* || " $architectures " != *" x86_64 "* ]]; then
        echo "Missing architecture in $executable." >&2
        exit 1
    fi
    for arch in arm64 x86_64; do
        signature=$(codesign -d --arch "$arch" -vv "$path" 2>&1)
        if [[ "$mode" == notarized ]]; then
            if ! grep -q '^Authority=Developer ID Application: ' <<<"$signature" ||
                ! grep -Fxq "TeamIdentifier=$SIGN_TEAM" <<<"$signature" ||
                ! grep -Fxq "Identifier=$identifier" <<<"$signature" ||
                ! grep -q '^Timestamp=' <<<"$signature" ||
                ! grep -q '^CodeDirectory .*flags=.*runtime' <<<"$signature"; then
                echo "Invalid Developer ID signature on $identifier ($arch)." >&2
                exit 1
            fi
        elif ! grep -qx "Signature=adhoc" <<<"$signature"; then
            echo "Local images require ad hoc signatures. Use --notarized-app for a verified export." >&2
            exit 1
        fi
    done
    echo "Verified $identifier $version ($build) for $architectures"
}

check_app() {
    local app="$1"
    codesign --verify --all-architectures --strict --deep "$app"
    check_target "$app" "$bundle" "SidePulse Tuner"
    check_target "$app/$plugin" "$bundle.Controls" PulseControls
    if [[ "$mode" == notarized ]]; then
        xcrun stapler validate "$app"
        spctl --assess --type execute --verbose=2 "$app"
    fi
    cmp LICENSE "$app/Contents/Resources/LICENSE"
    if [[ -n "$(find "$app" \( -type l -o -name '*.provisionprofile' -o -name '*.mobileprovision' \
        -o -name '*.p12' -o -name '*.p8' -o -name '*.key' -o -name '*.certSigningRequest' \
        -o -name 'settings.json' -o -name 'Calibration.json' \) -print -quit)" ]]; then
        echo "Unexpected files in the app bundle." >&2
        exit 1
    fi
    # Search binary data too. Debug paths can survive a normal strings scan.
    if LC_ALL=C grep -arlE '/Users/|/private/tmp/|/DerivedData/|BEGIN .*PRIVATE KEY' "$app"; then
        echo "Remove build paths and private data before packaging." >&2
        exit 1
    else
        [[ $? -eq 1 ]] || exit 1
    fi
}

mkdir "$work/image" "$work/volume"
app="$work/image/SidePulse Tuner.app"
ditto --norsrc --noextattr "$src" "$app"
check_app "$app"
ln -s /Applications "$work/image/Applications"
cp "$app/Contents/Resources/AppIcon.icns" "$work/image/.VolumeIcon.icns"
xcrun SetFile -a C "$work/image"
cp "$readme" "$work/image/Read Me.txt"
hdiutil create -quiet -fs HFS+ -format UDZO -volname "SidePulse Tuner $version" \
    -srcfolder "$work/image" "$work/$name"
hdiutil verify -quiet "$work/$name"
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$work/volume" "$work/$name"
mounted=1
check_app "$work/volume/SidePulse Tuner.app"
[[ "$(readlink "$work/volume/Applications")" == /Applications ]] || exit 1
cmp "$readme" "$work/volume/Read Me.txt"
diskutil eject "$work/volume" >/dev/null
mounted=0

mv "$work/$name" "$dist/$name"
cd "$dist"
shasum -a 256 "$name" > "$name.sha256"
shasum -a 256 -c "$name.sha256"
if [[ "$mode" == notarized ]]; then
    echo "Verified notarized app in disk image. Files in $dist"
else
    echo "Local ad hoc build, without Apple notarization. Files in $dist"
fi
