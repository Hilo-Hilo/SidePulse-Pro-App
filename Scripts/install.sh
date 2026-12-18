#!/bin/bash
# Install the local release without overwriting another application or an active editor.
set -euo pipefail
cd "$(dirname "$0")/.."
out="${BUILD_ROOT:-$HOME/Library/Developer/Xcode/DerivedData/SidePulseTuner-local}"
src="$out/Build/Products/Release/SidePulse Tuner.app"
dest="/Applications/SidePulse Tuner.app"
if [[ -e "$HOME/Applications/SidePulse Tuner.app" ]]; then
    echo "Quit the previous copy in ~/Applications and move it to /Applications before updating." >&2
    exit 1
fi
extension="Contents/PlugIns/PulseControls.appex"
team() {
    codesign -dv "$1" 2>&1 | sed -n 's/^TeamIdentifier=//p'
}
bundle_id() {
    plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist"
}
identifier=$(bundle_id "$src")
if [[ -z "$identifier" || "$(bundle_id "$src/$extension")" != "$identifier.Controls" ]]; then
    echo "App and extension identifiers do not match." >&2
    exit 1
fi
identity=$(team "$src")
if [[ -z "$identity" || "$identity" != "$(team "$src/$extension")" ]]; then
    echo "Control Center needs matching team signatures. Rebuild with SIGN_IDENTITY and SIGN_TEAM." >&2
    exit 1
fi
if [[ "$identity" == "not set" ]]; then
    echo "Ad hoc signature. Control Center actions need a team-signed build." >&2
fi
if [[ -e "$dest" ]]; then
    [[ ! -L "$dest" && "$(bundle_id "$dest")" = "$identifier" ]] || {
        echo "Another app uses the same name." >&2
        exit 1
    }
    if [[ "$(team "$dest")" != "$identity" ]]; then
        echo "A different team signed the installed copy. Move it out of Applications before switching teams." >&2
        exit 1
    fi
    if pgrep -x "SidePulse Tuner" >/dev/null; then
        echo "Save any edits and quit SidePulse Tuner before installing." >&2
        exit 1
    fi
fi
stage=$(mktemp -d "/Applications/.TunerInstall.XXXXXXXX")
ditto --norsrc --noextattr "$src" "$stage/SidePulse Tuner.app"
codesign --verify --strict --deep "$stage/SidePulse Tuner.app"
if [[ -d "$dest" ]]; then mv "$dest" "$stage/previous"; fi
if ! mv "$stage/SidePulse Tuner.app" "$dest"; then
    if [[ -d "$stage/previous" && ! -e "$dest" ]]; then mv "$stage/previous" "$dest"; fi
    exit 1
fi
if [[ -d "$stage/previous" ]]; then
    mkdir -p "$out/Previous"
    mv "$stage/previous" "$out/Previous/$(date +%Y%m%d-%H%M%S)"
fi
rmdir "$stage"
codesign --verify --strict --deep --verbose=2 "$dest"
registrar="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "$registrar" ]]; then
    for variant in Debug Release; do
        product="$out/Build/Products/$variant/SidePulse Tuner.app"
        if [[ -d "$product" ]]; then "$registrar" -u "$product" >/dev/null 2>&1 || true; fi
    done
    "$registrar" -f "$dest"
fi
pluginkit -a "$dest/$extension"
open "$dest"
