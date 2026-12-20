<p align="center">
  <img src="Assets/Readme/banner.svg" width="100%" alt="TwinDial — brightness and volume from the macOS menu bar">
</p>

<p align="center">
  <a href="https://github.com/MNeroba/TwinDial/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/MNeroba/TwinDial?style=flat&amp;label=release&amp;color=6856bd"></a>
  <a href="https://github.com/MNeroba/TwinDial/actions/workflows/macos.yml"><img alt="macOS build and tests" src="https://github.com/MNeroba/TwinDial/actions/workflows/macos.yml/badge.svg?branch=main"></a>
  <img alt="macOS 14 or later" src="https://img.shields.io/badge/macOS-14%2B-343448?logo=apple&amp;logoColor=white">
  <img alt="Apple silicon" src="https://img.shields.io/badge/Apple_silicon-arm64-137b7e">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-c44c24?logo=swift&amp;logoColor=white">
  <a href="LICENSE"><img alt="GPL-3.0-or-later" src="https://img.shields.io/badge/license-GPL--3.0%2B-635794"></a>
</p>

<p align="center">
  <strong><a href="https://github.com/MNeroba/TwinDial/releases/download/v0.3.1/TwinDial-0.3.1-macos-arm64.zip">Download TwinDial 0.3.1</a></strong> ·
  <a href="https://github.com/MNeroba/TwinDial/releases/tag/v0.3.1">Release notes &amp; checksum</a> ·
  <a href="#install">Install</a> ·
  <a href="#architecture">Architecture</a> ·
  <a href="#troubleshooting">Troubleshooting</a>
</p>

**TwinDial** gives each external monitor its own brightness and speaker volume sliders. Move the pointer to the display you want to dim. Volume keys keep controlling the display playing your audio, even when the pointer is on another screen.

<p align="center">
  <a href="Assets/Readme/controls.png"><img src="Assets/Readme/controls.png" width="54%" alt="TwinDial with native HDR brightness on the Acer X27U, hardware DDC/CI controls on the Dell E2422HS and the Acer selected for sound"></a>
  &nbsp;
  <a href="Assets/Readme/timer.png"><img src="Assets/Readme/timer.png" width="35%" alt="Keep Awake menu with a choice of timed sessions from five minutes to five hours or an indefinite session"></a>
</p>

<p align="center"><sub>Actual screens from version 0.3.1, build 7. Orange controls brightness, teal controls volume and the waveform marks the active audio output.</sub></p>

## Everyday controls

| Action | What happens |
| --- | --- |
| Click the menu bar icon | Open a card for each external display in extended mode. |
| Press a brightness key | Adjust the screen under the pointer. macOS handles the built-in display. |
| Press volume up, volume down or mute | Control the current HDMI or DisplayPort output if it matches one DDC-capable display. Headphones, built-in audio and ambiguous matches pass through to macOS. |
| Hold <kbd>Shift</kbd> + <kbd>Option</kbd> while adjusting | Use a smaller step, with a minimum of one hardware unit. |
| Click a speaker icon | Set that monitor to zero or restore the previous volume. |
| Right-click the menu bar icon | Toggle Keep Awake without opening the panel. |
| Click Refresh | Detect displays again after reconnecting a cable, changing HDR or enabling DDC/CI. |

**Keep Awake** keeps the Mac and displays awake during idle time. Choose 5, 10, 15 or 30 minutes, 1, 2 or 5 hours, or an indefinite session. A filled cup marks an active session. Open the panel to see the countdown. The switch starts an indefinite session, and quitting ends it. Manual sleep and lid closure still work. Keeping displays on uses more battery.

## Install

Requires **macOS 14 or later** on **Apple silicon**. Quit other apps that intercept display keys before launching TwinDial.

### Prebuilt app

1. [Download the Apple silicon ZIP](https://github.com/MNeroba/TwinDial/releases/download/v0.3.1/TwinDial-0.3.1-macos-arm64.zip) and quit any running copy of TwinDial.
2. Extract the archive, move `TwinDial.app` to `/Applications` and launch it there.
3. For media keys, allow TwinDial in **System Settings → Privacy & Security → Accessibility**. Sliders work without this permission.

> [!NOTE]
> The release is ad hoc signed and has not been notarized. macOS may block the download from launching. You can [build from source](#build-from-source) instead.

<details>
<summary>Verify the downloaded ZIP</summary>

Download the [SHA-256 file](https://github.com/MNeroba/TwinDial/releases/download/v0.3.1/TwinDial-0.3.1-macos-arm64.zip.sha256) into the same folder as the ZIP. In that folder, run

```sh
shasum -a 256 -c TwinDial-0.3.1-macos-arm64.zip.sha256
```

The result should end in `OK`.

</details>

**Privacy.** TwinDial handles system media events. It does not collect typed text, remap your keyboard, request raw keyboard access or contact a network service.

**Uninstall.** Disable **Open at login** if enabled, quit TwinDial and remove the app.

## Tested displays

The following checks used the installed GitHub release on an M1 Max Mac with both displays in extended mode. The reported levels came from the display interfaces. They do not measure luminance or sound pressure.

| Display | Brightness | Speaker volume | Connection notes |
| --- | --- | --- | --- |
| Acer X27U | Native macOS HDR | DDC/CI | DisplayPort, active audio output |
| Dell E2422HS | DDC/CI | DDC/CI | DisplayPort through a Thunderbolt dock |

Both monitors returned the changed brightness and volume levels and confirmed restoration. Brightness keys followed the pointer between displays.

<details>
<summary>Why the Dell E2422HS sometimes needs two requests</summary>

On the tested dock, a single Get VCP request repeatedly produced a DDC null reply. A single write could also succeed at the transport level while the monitor kept its old brightness.

For this model, TwinDial starts with a normal request. After a null reply, it sends the same request twice, 50 ms apart, before reading. Only a valid paired response enables paired absolute writes on that connection. A new binding starts with ordinary requests again.

</details>

## Architecture

<img src="Assets/Readme/architecture.svg" width="100%" alt="Media keys and display events feed Controls. The menu and Controls act on one Panel per monitor. Brightness uses DisplayServices, DDC/CI or an overlay. Keep Awake manages a separate power assertion.">

1. **Select the display.** [MediaKeyTap](Sources/MediaKeyTap.swift) decodes system events. [Controls](Sources/TwinDial.swift) uses pointer position for brightness and [CoreAudio](Sources/AudioOutputInfo.swift) for volume. The [menu](Sources/Menu.swift) also lets you adjust an individual monitor directly.
2. **Choose the route.** Each [Panel](Sources/Panel.swift) tries [DisplayServices](Sources/BrightnessControl.swift) for adjustable, active HDR. Otherwise it reads DDC/CI brightness (`0x10`). If neither works, a click-through overlay dims the screen by up to 90%. Setting brightness to 100% or quitting removes it. Speaker volume (`0x62`) always requires DDC/CI.
3. **Send and verify.** [DDCServiceMatcher](Sources/DDCServiceMatcher.swift) rejects conflicts and ambiguous display identities. [DDCControl](Sources/DDCControl.swift) serializes transactions per physical service across reconnects. A new key sequence starts with a live hardware reading. If it fails, TwinDial cancels the relative change. The menu bar shows an ellipsis while awaiting confirmation.
4. **Recover.** On wake or a display change, TwinDial probes the displays again. It retries missing DDC controls after 1, 3 and 9 seconds. If native HDR brightness fails three readback checks, the next adjustment uses DDC or software dimming. Failed writes are never replayed on another display.

[KeepAwake](Sources/KeepAwake.swift) manages an independent macOS power assertion. If a replacement timer cannot start, the previous session remains active.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| A screen is missing | Use extended mode. TwinDial skips mirrored and built-in displays. |
| The card says **Software** or volume is unavailable | Enable DDC/CI in the monitor menu, check the cable or dock and click **Refresh**. Try a direct connection to isolate the dock. Software dimming cannot control speakers. |
| Media keys stopped working after an update | Remove the old Accessibility entry, add `/Applications/TwinDial.app` again and enable it. TwinDial checks the listener every 30 seconds. |
| Volume keys affect a different device | Check the default macOS audio output and the waveform in TwinDial. Identical names may prevent an unambiguous match. |
| HDR stopped responding | Click **Refresh** to retry native control. Support depends on macOS, the monitor and the connection. |

TwinDial uses undocumented CoreDisplay, DisplayServices and IOAVService APIs. Some displays acknowledge a command without physically changing their output.

To inspect the last 15 minutes of display and media-key events, run

```sh
log show --last 15m --info --predicate 'subsystem == "lv.mneroba.TwinDial"'
```

## Build from source

Use Xcode 26 or newer with Swift 6. The build downloads no additional packages.

```sh
git clone https://github.com/MNeroba/TwinDial.git
cd TwinDial
bash test.sh && bash build.sh && bash Install.command --check
```

This runs the tests, builds `.build/TwinDial.zip` and verifies the package without installing it. [GitHub Actions](.github/workflows/macos.yml) runs the same checks. Tests cover routing, DDC frames, simulated transport failures, power requests and installer rollback.

<details>
<summary>Install a local build and migrate a previous copy</summary>

After a successful build, run `/bin/bash ./Install.command` from the full project directory as your usual user. The installer uses the existing ZIP, so rebuild after source changes. Avoid `sudo`. Your account needs write access to `/Applications`.

The installer verifies the signature, backs up an existing installation, installs the app and launches it. It migrates an older copy from `~/Applications`. Backups live in `~/Library/Application Support/TwinDial/` as `Previous.zip` and `PreviousUser.zip`. After a move, check Accessibility and Open at login.

</details>

## License

[GPL-3.0-or-later](LICENSE). TwinDial includes adapted code from [OpenDisplay](https://github.com/aquitaine/OpenDisplay). See [NOTICE](NOTICE) for attribution and the upstream revision.
