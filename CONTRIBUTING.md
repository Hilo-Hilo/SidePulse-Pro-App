# Contributing

Start with the [build guide](BUILD.md). Report issues with the macOS, Xcode and SidePulse versions, the steps you took, and the expected and actual results. A screenshot of the relevant window helps. Remove private details, including serial numbers and session names.

## Project layout

| Directory | Purpose |
| --- | --- |
| `App` | SwiftUI windows, AppKit menu, color wheel and guided setup |
| `Core` | State selection for the display, calibration, pattern generation, local socket and settings transactions |
| `Shared` | App Intents shared by the app and extension |
| `Controls` | WidgetKit controls for Control Center |
| `Tests` | XCTest cases with a simulated Pro and temporary settings |
| `Scripts` | Local builds, installation and firmware checks |
| `Design` | AppKit source for the original app icon |

The Xcode project is checked in. If you add files or change targets, update `project.yml` and run `xcodegen generate` with XcodeGen 2.42 or later. Keep the generated project and shared schemes in the same change.

## Check your change

```sh
Scripts/build.sh test
Scripts/build.sh build
```

If you changed an LED program or the session display, also run `Scripts/validate.sh` with a compatible local SidePulse installation. For UI changes, exercise first launch, a disconnected card, cancellation and reopening Settings. Separate simulator results from observations on real hardware.

Use synthetic colors and device IDs for tests. Keep local settings, signing files, build products and app archives out of commits. Publish verified disk images and their checksums as GitHub release assets. See the [packaging instructions](BUILD.md).
