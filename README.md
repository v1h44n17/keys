<img src="docs/icon.png" width="128" alt="keys app icon">

# keys

[![Build](https://github.com/v1h44n17/keys/actions/workflows/build.yml/badge.svg)](https://github.com/v1h44n17/keys/actions/workflows/build.yml)
[![Release](https://img.shields.io/github/v/release/v1h44n17/keys)](https://github.com/v1h44n17/keys/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

A lightweight, native macOS menu bar utility that pulses, blinks and animates your MacBook's keyboard backlight. It is written in Swift with no third-party dependencies, and puts your original brightness and auto-brightness back when it stops or quits.

Requires macOS 13 or later and a MacBook with a backlit keyboard.

![The four tabs of the control panel: Patterns, Reactive, Timer and Settings](docs/panel.png)

## Install

1. Download the zip from the [latest release](https://github.com/v1h44n17/keys/releases/latest). It is built for Apple silicon; on an Intel MacBook, [build from source](#build-and-run).
2. Unzip it and move `keys.app` to your Applications folder.
3. Open it. macOS blocks it the first time because it isn't notarized: see [how to allow it](#opening-a-downloaded-build).

`keys` has no Dock icon. Look for the keyboard symbol in the menu bar.

## Features

**Seven light patterns:** Blink, Breathe, Heartbeat, SOS, Candle, Lightning, and Morse, which flashes any message you type. Speed and peak brightness are adjustable.

**Four reactive modes**

- **Typing:** glows with each key press, then fades. It never sees which keys you press.
- **Audio:** follows the beat of system audio or the microphone. Nothing is recorded.
- **Battery:** pulses slowly while charging, glows steadily when plugged in and not charging, and double-blinks when low.
- **Alerts:** pulses twice when a call starts (microphone or camera in use) or a notification banner appears.

**And also**

- Countdown timer that flashes the keyboard when time is up
- Global shortcut, `⇧⌘K` by default
- Optional auto-stop and launch at login
- Shortcuts actions to start, stop and toggle the light
- `keys://` links for scripts and launchers

## Controls

| Action | Result |
|---|---|
| Left-click the menu bar icon | Start or stop the light |
| Right-click the menu bar icon | Open the control panel |
| `⇧⌘K` | Start or stop from any app |
| `⌘B` / `⌘Q` in the panel | Start or stop / quit |

You can swap the two clicks and change the global shortcut in the panel's Settings tab.

### URL scheme

```sh
open "keys://start?mode=breathe"
open "keys://morse?text=HELLO"
open "keys://toggle"
open "keys://stop"
```

Modes: `blink`, `breathe`, `heartbeat`, `sos`, `candle`, `lightning`, `morse`, `typing`, `audio`, `battery`, `calls`. Leave out `mode` to use the last one selected.

## Build and run

You need Xcode or its Command Line Tools. The Shortcuts actions are only included when building with full Xcode.

```sh
./build.sh
open keys.app
```

Builds are signed ad hoc by default, and macOS ties privacy permissions to the signature, so each rebuild loses them. To keep them, sign with your own certificate:

```sh
security find-identity -v -p codesigning
CODESIGN_IDENTITY="Apple Development" ./build.sh
```

## Permissions

Each permission is only needed for the feature that uses it.

| Permission | Needed for |
|---|---|
| Accessibility | Typing mode |
| Screen Recording | Audio mode with system audio |
| Microphone | Audio mode with the microphone |

## Opening a downloaded build

The app isn't notarized by Apple, so Gatekeeper blocks it the first time.

- **macOS 15 and later:** try to open it, then go to **System Settings > Privacy & Security** and click **Open Anyway**.
- **macOS 13 and 14:** right-click the app and choose **Open**.

## Notes

- **Not on the App Store:** the backlight is controlled through Apple's private `CoreBrightness.framework`, which App Store apps can't use. A macOS update could break it.
- **Flashing lights:** fast speeds can exceed three flashes a second, which may trigger seizures in people with photosensitive epilepsy. The panel warns you when a pattern's set speed goes over that limit.
- **After a crash or force quit:** your keyboard settings may not be restored. Turn auto-brightness back on in **System Settings > Keyboard**.

## Project layout

- `keys.swift`: the backlight bridge, the controller that saves and restores keyboard state, and the entry point
- `Sources/`: light modes, control panel and system integration
- `build.sh`: compiles, bundles and signs `keys.app`

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
