#!/bin/bash
# Build locally from the checked-in project. Do not request a profile or contact a signing server.
set -euo pipefail
cd "$(dirname "$0")/.."
out="${BUILD_ROOT:-$HOME/Library/Developer/Xcode/DerivedData/SidePulseTuner-local}"
args=(-project SidePulseTuner.xcodeproj -destination 'platform=macOS,arch=arm64' -derivedDataPath "$out")

case "${1:-build}" in
    test)
        exec xcodebuild "${args[@]}" -scheme SidePulseCoreTests -configuration Debug test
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

xcodebuild "${args[@]}" -scheme SidePulseTuner -configuration Release build
app="$out/Build/Products/Release/SidePulse Tuner.app"
# A file provider can attach FinderInfo to a valid, signed build. Verify the same
# clean copy that the installer creates, even when BUILD_ROOT is a synced folder.
check=$(mktemp -d)
trap 'rm -rf -- "$check"' EXIT
ditto --norsrc --noextattr "$app" "$check/SidePulse Tuner.app"
codesign --verify --strict --deep "$check/SidePulse Tuner.app"
echo "Built from source at $app"
