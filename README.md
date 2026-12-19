<p align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/Pulse-128@2x.png" width="96" alt="">
</p>
<h1 align="center">SidePulse Pro App</h1>
<p align="center">
  <strong>SidePulse Tuner</strong> · A native macOS companion for the eight lights on your SidePulse Pro.
</p>
<p align="center">
  <a href="https://github.com/Hilo-Hilo/SidePulse-Pro-App/releases/latest">Download for Mac</a> ·
  <a href="https://sidepulse.io/">SidePulse</a> ·
  <a href="https://sidepulse.io/pro">Pro hardware</a> ·
  <a href="https://sidepulse.io/setup">Official setup</a> ·
  <a href="BUILD.md">Build from source</a> ·
  <a href="LICENSE">MIT license</a>
</p>

<p align="center">
  <img src="docs/images/editor.png" width="744" alt="The Ocean preset in SidePulse Tuner. A cyan wave indicates work, amber requests input, and green indicates completion.">
</p>

Give each agent status a color and a pattern you can recognize across the room. Adjust brightness, set dark hours, and choose when the lights go out after the last task. The menu bar gives you quick access to live agent status, battery level and Lights Off.

This independent, open-source project supports **SidePulse Pro only**. It uses the official SidePulse software on your Mac. SidePulse Dot is unsupported.

## Get started

Use **macOS 26 or later** and one eight-light SidePulse Pro. Follow the [official setup guide](https://sidepulse.io/setup) first. Check that the SidePulse software detects the card.

### Download the universal app

[**Download SidePulse Tuner 1.0 for Mac**](https://github.com/Hilo-Hilo/SidePulse-Pro-App/releases/download/v1.0/SidePulse-Tuner-1.0-universal.dmg) · [Release notes and checksum](https://github.com/Hilo-Hilo/SidePulse-Pro-App/releases/tag/v1.0)

One disk image contains Apple silicon and Intel code. We tested the app on Apple silicon and ran the Intel build under Rosetta. We have not tested a physical Intel Mac. Your Mac must support the official SidePulse software and the Pro card.

1. Quit any previous copy of SidePulse Tuner. Keep the official SidePulse software running.
2. Open the disk image. Drag **SidePulse Tuner** to **Applications**, then eject the disk image.
3. Open **SidePulse Tuner** from Applications. Start with [guided calibration](docs/CALIBRATION.md).

**Signing and Control Center**

The download uses an ad hoc signature. Apple has not notarized the app. macOS may block it on first launch. See [Apple’s guidance on opening apps](https://support.apple.com/en-us/102445) or [build from source](BUILD.md). Use the editor and menu bar with the download. Control Center actions require a team-signed source build on macOS 27 or later. Keep an existing team-signed build if you rely on those controls.

### Build with a coding agent

To enable Control Center, use Xcode 27 and an Apple Development signing identity. Give your coding agent this prompt.

```text
Clone https://github.com/Hilo-Hilo/SidePulse-Pro-App.git at tag v1.0.
Read BUILD.md.
Review the build scripts, check my Mac and Xcode, and run the unit tests.
Compile SidePulse Tuner from source. Use a local Apple Development identity
for both targets if available. Tell me if Control Center needs signing.
Preserve my existing SidePulse settings. Install the verified build in
/Applications and open it. Start with guided calibration and let me
choose the lights on my own card. Do not choose or save colors for me.
```

Prefer Terminal? The [build guide](BUILD.md) includes the commands, signing options and checks.

## Calibrate first

<p align="center">
  <img src="docs/images/match.png" width="670" alt="A guided comparison of four green and four amber LEDs. Numbered buttons select a physical light for each target color.">
</p>

1. Choose **Agent colors** for a short pass or **All 8 colors** for the full set. Select **Show Test Lights**.
2. Count from the white end of the card. For each swatch on screen, select the number of the physical light that matches it best. Keep counting from the same end on later pairs.
3. Select **Preview Colors**. Check the lights on your card, then select **Save & Finish**. Use **Back** to change a choice.

Lights **1** and **5** keep the current output for each pair. The numbers in the screenshots are examples. A fresh setup has no saved corrections. You can repeat the [guided comparison](docs/CALIBRATION.md) in **Settings → Guided calibration**.

## Everyday controls

| To do this | Use |
| --- | --- |
| See which session controls the lights | **⌘,** → **Status priority** while Tuner is active |
| Change a color, pattern or speed | Select a status in **Agent lights** |
| Switch to live agent activity | **Follow Agents** or **⌘1** |
| Show battery level or switch off the lights | **⌘2** or **⌘0** |
| Set the delay after a task ends | **Auto-off** or **⌘T** |
| Add a quick action in a team-signed build on macOS 27 | **Control Center → Edit Controls → SidePulse Tuner** |

The card runs the light patterns and the auto-off countdown. Tuner adds no login service or network listener. See [how the app works](docs/BEHAVIOR.md) for session priority, local data, and timing.

## Project

The screenshots show the native app with a simulated Pro. [Contributions](CONTRIBUTING.md) are welcome. The source is available under the [MIT license](LICENSE). The hardware and the official SidePulse software are separate projects. For device setup and support, visit [SidePulse](https://sidepulse.io/).
