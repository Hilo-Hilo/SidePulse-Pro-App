# Release a signed Mac build

Use this guide to publish a disk image on GitHub. For a local build, see [BUILD.md](../BUILD.md).

## Prepare the release

1. Start from a clean checkout. Set the version and build number in `project.yml`. Run `xcodegen generate` and review the project changes.
2. Run the tests and firmware checks in the [build guide](../BUILD.md). Check the app and its controls on a supported Mac.
3. Sign in to Xcode with your developer team. Select a [Developer ID Application certificate](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) that has a private key in Keychain. Keep credentials and signing files outside the repository.

Run the following commands from the project root. Set the team ID, exact certificate name and local notary profile for your release.

```sh
export BUILD_ROOT="$(mktemp -d)"
export SIGN_TEAM='YOURTEAMID'
export SIGN_IDENTITY='Developer ID Application: Your Name (YOURTEAMID)'
export NOTARY_PROFILE='your-local-notary-profile'
xcodebuild -project SidePulseTuner.xcodeproj -scheme SidePulseTuner \
  -configuration Release -destination 'generic/platform=macOS' \
  -derivedDataPath "$BUILD_ROOT/Build" -archivePath "$BUILD_ROOT/Release.xcarchive" \
  ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="$SIGN_IDENTITY" DEVELOPMENT_TEAM="$SIGN_TEAM" \
  OTHER_CODE_SIGN_FLAGS=--timestamp archive
```

## Notarize the app

Open the archive in Xcode Organizer. Select **Distribute App** and **Direct Distribution**. Use the same team and Developer ID certificate. Submit the app to Apple for [notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution). Wait for acceptance. Export the notarized app to `$BUILD_ROOT/Notarized`.

```sh
app="$BUILD_ROOT/Notarized/SidePulse Tuner.app"
syspolicy_check distribution "$app"
Scripts/package.sh --notarized-app "$app"
```

The script checks both processor architectures, bundle IDs, version numbers, signing team, hardened runtime, timestamps and the app’s notarization ticket. It checks the app again from the mounted image. At this point the disk image still needs its own signature and ticket.

## Sign and notarize the disk image

Use a Keychain profile for Apple's notary service. To create one, run `xcrun notarytool store-credentials "$NOTARY_PROFILE"` and follow the prompts. Keep passwords out of the command line and logs.

```sh
cd "$BUILD_ROOT/Distribution"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
image="SidePulse-Tuner-$version-universal.dmg"
codesign --timestamp --sign "$SIGN_IDENTITY" \
  --identifier io.github.hilo-hilo.SidePulseTuner.dmg "$image"
xcrun notarytool submit "$image" --keychain-profile "$NOTARY_PROFILE" --wait
```

Continue only if Apple reports `Accepted`. If the submission fails, check the log with `xcrun notarytool log` and the submission ID.

```sh
xcrun stapler staple "$image"
xcrun stapler validate "$image"
codesign --verify --strict "$image"
spctl --assess --type open --context context:primary-signature -vv "$image"
hdiutil verify "$image"
shasum -a 256 "$image" > "$image.sha256"
shasum -a 256 -c "$image.sha256"
```

Signing and stapling change the file. Publish only the final image and its new checksum. Mount it read-only and verify the app again with `xcrun stapler validate` and `spctl --assess --type execute -vv`. Eject the disk image.

## Publish

Tag the exact source revision. Attach the DMG and SHA-256 file to a draft GitHub release. Check both assets before publishing. Download both files from the public release and repeat the [download checks](../BUILD.md#verify-a-download).
