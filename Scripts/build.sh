#!/bin/bash
# Build locally from the checked-in project. Do not request a profile or contact a signing server.
set -euo pipefail
cd "$(dirname "$0")/.."
out="${BUILD_ROOT:-$HOME/Library/Developer/Xcode/DerivedData/SidePulseTuner-local}"
args=(-project SidePulseTuner.xcodeproj -derivedDataPath "$out")

case "${1:-build}" in
    test)
        exec xcodebuild "${args[@]}" -destination "platform=macOS,arch=$(uname -m)" -scheme SidePulseCoreTests -configuration Debug test
        ;;
    build) ;;
    *) echo "Usage: Scripts/build.sh [build|test]" >&2; exit 2 ;;
esac

if [[ -n "${TUNER_BUNDLE_ID:-}" ]]; then
    args+=("TUNER_BUNDLE_ID=$TUNER_BUNDLE_ID")
fi
if [[ -n "${SIGN_IDENTITY:-}" || -n "${SIGN_TEAM:-}" ]]; then
    args+=("CODE_SIGN_IDENTITY=${SIGN_IDENTITY:?Set a local signing identity}"
           "DEVELOPMENT_TEAM=${SIGN_TEAM:?Set its development team}")
else
    echo "Local ad hoc build. Use a matching development team to use Control Center actions." >&2
fi

xcodebuild "${args[@]}" -destination 'generic/platform=macOS' -scheme SidePulseTuner \
    -configuration Release ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO build
app="$out/Build/Products/Release/SidePulse Tuner.app"
# A file provider can attach FinderInfo to a valid, signed build. Verify the same
# clean copy that the installer creates, even when BUILD_ROOT is a synced folder.
check=$(mktemp -d)
trap 'rm -rf -- "$check"' EXIT
ditto --norsrc --noextattr "$app" "$check/SidePulse Tuner.app"
codesign --verify --strict --deep "$check/SidePulse Tuner.app"
for executable in "MacOS/SidePulse Tuner" "PlugIns/PulseControls.appex/Contents/MacOS/PulseControls"; do
    architectures=$(lipo -archs "$app/Contents/$executable")
    if [[ " $architectures " != *" arm64 "* || " $architectures " != *" x86_64 "* ]]; then
        echo "Missing architecture in $executable ($architectures)" >&2
        exit 1
    fi
done
echo "Built universal app from source at $app"
