# Build SidePulse Tuner from source

The project includes a native SwiftUI and AppKit app, a WidgetKit extension and a separate test target. The checked-in Xcode project contains two shared schemes. You can build it with Xcode alone. The [signed download](https://github.com/Hilo-Hilo/SidePulse-Pro-App/releases/latest) includes the Control Center extension and needs no development tools.

## Before you start

- Use a Mac that can run Xcode 27. The release targets macOS 26 and later. A single app contains both arm64 and x86_64 code. The test scheme runs on the host architecture.
- Install Xcode 27 with the macOS 27 SDK. Open Xcode once to complete installation. This project was tested with Xcode 27.3.
- To use the lights, set up the [official SidePulse software](https://sidepulse.io/setup) and connect one [SidePulse Pro](https://sidepulse.io/pro). You can compile and run the Swift tests without the card.
- For Control Center actions in your own build, use macOS 27 or later and an Apple Development signing identity on this Mac. The editor and menu bar can also run with local ad hoc signing.

## 1. Get the source and test it

```sh
git clone --branch v1.0.1 https://github.com/Hilo-Hilo/SidePulse-Pro-App.git
cd SidePulse-Pro-App
xcodebuild -version
xcrun --sdk macosx --show-sdk-version
Scripts/build.sh test
```

The test scheme uses a simulated device and temporary files. Review [the build script](Scripts/build.sh) and [the installer](Scripts/install.sh) before use. If an agent is doing the build, it should report failed checks and keep credentials and device settings on this Mac.

## 2. Choose a build

### With Control Center

List local code signing identities. Use the identity name and its development **team ID** from Xcode. The code signing certificate name can contain a different identifier.

```sh
security find-identity -v -p codesigning
export SIGN_IDENTITY='Apple Development: Your Name (certificate ID)'
export SIGN_TEAM='YOURTEAMID'
Scripts/build.sh build
```

The script uses the same team for the app and its extension. It does not request a provisioning profile or export a signing key. Keep these values out of the repository. If you use a different bundle identifier, set `TUNER_BUNDLE_ID` for the build. The extension uses that identifier plus `.Controls`.

### Editor and menu bar only

If the Mac has no development identity, use a local build.

```sh
unset SIGN_IDENTITY SIGN_TEAM
Scripts/build.sh build
```

Control Center can list buttons from an ad hoc build even when the system cannot run their actions. Rebuild with a development identity to enable those actions.

## 3. Install and calibrate

Save your edits and quit an earlier Tuner with **⌘Q**. Leave the official SidePulse software running.

```sh
Scripts/install.sh
```

The installer checks the app and extension, compares their signing teams, and verifies the staged copy before it replaces an existing installation. It keeps the previous build in `Previous` under the build directory. It registers the extension for team-signed builds on macOS 27 or later and opens `/Applications/SidePulse Tuner.app`. Use the main Applications folder for menu bar visibility.

The default build directory is `~/Library/Developer/Xcode/DerivedData/SidePulseTuner-local`. To choose another, export `BUILD_ROOT` as an absolute path before the build and use the same value for the installer.

**Run [guided calibration](docs/CALIBRATION.md) first.** A person at the card should select the closest lights and confirm the result. To repeat setup, open Tuner and press **⌘,**, then select **Guided calibration**.

## 4. Check the installed app

- Close the window. Select the sliders icon in the menu bar and choose **Settings**.
- For a team-signed build on macOS 27 or later, go to **Control Center → Edit Controls**. Add **Open SidePulse Tuner** and click it. The editor should come forward.
- If another app with the same name or a different signing team is present, the installer stops. Save a copy of that app before switching builds.

## Optional firmware checks

```sh
Scripts/validate.sh
```

These additional tests use the installed SidePulse Python environment and its WebAssembly LED interpreter. The default interpreter is `~/.local/share/sidepulse/venv/bin/python`. Set `SIDEPULSE_PYTHON` to a different interpreter from your SidePulse installation if needed. No physical card commands are sent.

If the interpreter or a compatible SidePulse module is missing, the Swift tests still run independently. The integration checks use local SidePulse implementation details that may change between versions.

## Package a local disk image

Use a clean checkout of the release tag. Run these commands from the project root. They build an ad hoc version with the public bundle identifier. The packaging script rejects development signatures, personal provisioning profiles and missing processor architectures.

```sh
unset SIGN_IDENTITY SIGN_TEAM TUNER_BUNDLE_ID
export BUILD_ROOT="$(mktemp -d)"
Scripts/build.sh test
Scripts/build.sh build
Scripts/package.sh
ls "$BUILD_ROOT/Distribution"
```

The script verifies the app, the extension and the embedded MIT license. It mounts the finished image read-only, checks the contents, ejects it and writes a SHA-256 file. It does not install the app, notarize it or upload anything.

For a public release, follow the [Developer ID and notarization guide](docs/RELEASE.md).

## Verify a download

Save the DMG and its matching `.sha256` file in one folder. In that folder, check the file and ask Gatekeeper to verify the disk image.

```sh
shasum -a 256 -c SidePulse-Tuner-1.0.1-universal.dmg.sha256
spctl --assess --type open --context context:primary-signature -vv SidePulse-Tuner-1.0.1-universal.dmg
```

Look for `OK` from the checksum check and `accepted` with `source=Notarized Developer ID` from Gatekeeper. If either check fails, stop and download a fresh copy from the release page. Keep your Mac’s security settings enabled. See [Apple’s guide to opening apps](https://support.apple.com/en-us/102445).
