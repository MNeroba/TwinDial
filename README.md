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
  <strong><a href="https://github.com/MNeroba/TwinDial/releases/download/v0.6.0/TwinDial-0.6.0-macos-arm64.dmg">Download TwinDial 0.6.0 · DMG</a></strong> ·
  <a href="https://github.com/MNeroba/TwinDial/releases/tag/v0.6.0">Release notes &amp; checksum</a> ·
  <a href="#profiles">Profiles</a> ·
  <a href="#automation">Automation</a> ·
  <a href="#install">Install</a> ·
  <a href="#architecture">Architecture</a> ·
  <a href="#troubleshooting">Troubleshooting</a>
</p>

**TwinDial** controls external monitor brightness, sound, microphone input and sleep from the macOS menu bar. Save your setup as a profile, then switch with a click, a keyboard shortcut or an automation rule.

### New in 0.6.0

| Open | Try |
| --- | --- |
| **Audio** | Choose a USB microphone for Bluetooth listening, remember volume per output and set an initial volume limit. |
| **Keep Awake** | Keep the Mac running during a transfer or a long build. The standard speaker-and-sun icon turns orange while active. |
| **Automation** | Combine a workday time range with a connected display and restore the old setup when you leave. |
| **Appearance** | Reorder sections, switch to compact mode and customize the on-screen indicator. |

Upgrading from 0.5.x keeps saved profiles, rules and update preferences. New permissions are requested when you start the input meter or enable notifications.

## Install

Requires **macOS 14 or later** on **Apple silicon**. Quit other apps that intercept display keys before launching TwinDial.

1. [Download the Apple silicon DMG](https://github.com/MNeroba/TwinDial/releases/download/v0.6.0/TwinDial-0.6.0-macos-arm64.dmg) and quit any running copy of TwinDial.
2. Open the disk image and drag **TwinDial** onto **Applications**. Replace any previous copy, eject the disk image and launch TwinDial from Applications.
3. For media keys, allow TwinDial in **System Settings → Privacy & Security → Accessibility**. After an update, you may need to remove the old entry and add the app again. Sliders work without this permission.

> [!NOTE]
> The release is ad hoc signed and has not been notarized. macOS may block the download from launching. You can [build from source](#build-from-source) instead.

<details>
<summary>Verify the downloaded DMG</summary>

Download the [SHA-256 file](https://github.com/MNeroba/TwinDial/releases/download/v0.6.0/TwinDial-0.6.0-macos-arm64.dmg.sha256) into the same folder as the disk image. In that folder, run

```sh
shasum -a 256 -c TwinDial-0.6.0-macos-arm64.dmg.sha256
```

The result should end in `OK`.

</details>

**Privacy.** Settings and automation data stay on the Mac. TwinDial listens to media events and registers chosen shortcuts without collecting typed text. Input selection and mute use Core Audio properties. The opt-in microphone meter computes signal levels locally while visible and discards audio buffers. CPU and network sessions use aggregate system counters. Download sessions inspect filenames in the selected folders. Bluetooth charge detection uses the local system report. Only enabled process rules inspect executable names. Update checks and downloads connect to GitHub. No profiles, device lists or process names are included in these requests.

**Uninstall.** Disable **Open at login** if enabled, quit TwinDial and remove the app.

## Everyday controls

| Action | What happens |
| --- | --- |
| Click the menu bar icon | Open the panel with your saved profiles and visible controls. |
| Press a brightness key | Adjust the external display under the pointer, or all external displays when linked. macOS handles the built-in display. |
| Press volume up, volume down or mute | Control the current HDMI or DisplayPort output if it matches one DDC-capable display. Headphones, built-in audio and ambiguous matches pass through to macOS. |
| Hold <kbd>Shift</kbd> + <kbd>Option</kbd> with a media key | Use a smaller step, with a minimum of one hardware unit. |
| Click a speaker icon | Mute or restore the active output when supported. |
| Right-click the menu bar icon | Open quick actions for Keep Awake, microphone mute, profiles, automation, compact mode and settings. |
| Option-click the menu bar icon | Toggle Keep Awake in the selected mode. |
| Click the pin | Keep the panel above other windows until you close it. |
| Click a section chevron | Collapse or expand the section. |
| Scroll over a slider | Adjust the level in 2-point steps. Hold Option for 1-point steps. |
| Double-click a percentage | Enter a whole number and press Return. Escape cancels. Extra Dim accepts negative levels on supported displays. |
| Click the gear | Choose General, Audio, Keep Awake, Profiles, Automation, Appearance or Updates. |
| Press <kbd>⌥</kbd> + <kbd>⌘</kbd> + <kbd>1</kbd>–<kbd>9</kbd> | Apply the profile assigned to that number. |
| Click Refresh | Detect displays again after reconnecting a cable, changing HDR or enabling DDC/CI. |

Open **Settings → General** to choose which controls appear and set the language to English, Русский, Latviešu or the system default. TwinDial falls back to English.

**Settings → Appearance** lets you drag sections into order or use the arrow buttons. Adjust panel opacity and preview the HUD size, position and duration. Compact mode hides battery details, monitor badges and microphone gain and meter controls.

### Brightness and Extra Dim

Use the **link** icon to control multiple displays together. Dragging a slider sets a common level. Brightness keys move each monitor by the same step, preserving differences until a display reaches its limit. Profiles always apply the individual levels you saved.

| Slider | What changes |
| --- | --- |
| 0% to 100% | On supported displays TwinDial adjusts brightness using DDC/CI or native HDR controls. |
| −90% to 0% | **Extra Dim** keeps hardware brightness at its minimum and draws a click-through black overlay. A moon marks negative values. |
| **Software** badge | The display has no available hardware control. Its 0–100% slider adjusts only the overlay. |

Open **…** beside a monitor to turn off Extra Dim, reset brightness to 50% or retry detection. Software dimming leaves the display powered on.

### Keep Awake

Click the icon next to **Timer** to switch modes. Two displays mean **Mac + displays**, the default each time TwinDial launches. A laptop means **Mac only**, which lets displays sleep. Hover over the icon for the mode names. Switching preserves an active countdown or stop condition and leaves an inactive session off. Profiles keep their saved modes.

The switch starts an indefinite session. Use **Timer** for 5–30 minutes, 1, 2, 5 or 8 hours, a future date and time, a running app, a PID or AC power. For a running timer, open its menu to add 15, 30 or 60 minutes.

| Session | Stop condition |
| --- | --- |
| **While downloading** | No more files ending in .download, .crdownload or .part in Downloads and the folders you added. Checks only the top level. A leftover partial file can keep a session open. |
| **Network** | Combined upload and download across active non-loopback interfaces stays below the threshold for the chosen idle period. VPN traffic can count more than once. |
| **CPU** | System-wide CPU usage stays below the selected percentage for the idle period. Background work can keep the session active. |

**Settings → Keep Awake** sets thresholds, the idle period and additional download folders. Enable low-battery protection to end or block sessions at your chosen charge level when unplugged. You can also show the countdown in the menu bar and request a notification on completion. The speaker-and-sun icon turns orange throughout a session and returns to the system tint when it ends.

System sleep and quitting always end a session. Locking ends sessions unless you specifically allow **Mac only** to continue in Settings. Closing a laptop lid, low battery and explicit sleep can still put the Mac to sleep.

### Sound and microphone

Choose a device in **Sound** to change the Mac’s default audio output. A checkmark follows the current device, including changes made in macOS. Connecting or disconnecting a device updates the list. TwinDial leaves the separate sound effects setting alone.

| Output | How volume works |
| --- | --- |
| HDMI or DisplayPort monitor | TwinDial uses DDC/CI when the output matches one monitor. Switching monitors moves the volume control to the new output. |
| Mac speakers, headphones, USB or Bluetooth | The slider adjusts system volume when the device supports it. macOS handles the volume keys. |
| AirPlay | Connected receivers appear when Core Audio exposes them as outputs. The slider appears if the receiver supports volume control. |

Click the device name beside **Sound** or **Microphone** to choose an output or input. Both menus mark the current device. The button next to **Microphone** toggles mute when Core Audio supports it. An app with its own input selection may ignore the system default. When macOS reports battery levels for the selected Bluetooth device, TwinDial shows them below the volume slider.

**Settings → Audio** adds optional device policies. The first available device in the priority list wins when a listed output connects or disconnects. Choose a preferred microphone for Bluetooth playback. A profile that explicitly selects a microphone takes precedence.

- Remember volume by device UID on supported outputs. With the initial limit enabled, TwinDial caps restored and automated levels for Bluetooth and recognized headphones. This applies when macOS reports the active route. It cannot guarantee the level of the first sound or limit later manual adjustments.
- Enable the global **Control–Option–M** shortcut for the default input. Gain and hardware mute are available only when the device exposes writable controls.
- Click **Input meter** to request microphone permission and view the live signal. Stop it by clicking again or closing the panel. Switching microphones also stops the meter.
- Enable low Bluetooth battery notifications for the current output. Reporting depends on the device and macOS. TwinDial samples about once per minute and suppresses repeated alerts.

**Connecting an AirPlay receiver.** If the receiver is missing from the list, choose **AirPlay & Sound Settings…** and select it in [Sound → Output](https://support.apple.com/en-gb/guide/mac-help/mchlp2256/mac). macOS handles discovery and pairing. A TV may wake when selected. The connected receiver may appear as **AirPlay** in TwinDial.

You can hide the macOS Sound icon in menu bar settings if you prefer to use TwinDial alone. TwinDial leaves that preference unchanged.

### On-screen feedback

<p align="center">
  <a href="Assets/Readme/brightness.png"><img src="Assets/Readme/brightness.png" width="180" alt="Dell E2422HS brightness at 10 percent"></a>
  &nbsp;&nbsp;&nbsp;
  <a href="Assets/Readme/volume.png"><img src="Assets/Readme/volume.png" width="180" alt="Acer X27U volume at 20 percent"></a>
</p>

Adjust a slider or press a media key handled by TwinDial. The device name, percentage and 16-segment bar appear near the bottom of the target display. The indicator lets clicks pass through and fades after 1.2 seconds by default. For system volume sliders, it appears on the screen with the pointer.

The status icon keeps its shape throughout adjustments and Keep Awake sessions.

## Profiles

1. Set brightness on each monitor, select your output and microphone, and choose a Keep Awake mode.
2. Open **Settings → Profiles → Save current setup**. Choose a name, color and icon and optionally assign a shortcut from **⌥⌘1** to **⌥⌘9**.
3. Uncheck any monitor you want to leave alone. For audio, choose **Unchanged** to keep the current device or mute state. Review the timer, then click **Save**.
4. Click the profile in the menu bar panel or choose **Apply** in Settings. The highlight marks the last profile applied. Manual changes do not overwrite it.

Profiles use device identifiers. If a display is missing or ambiguous, TwinDial skips it. A profile stores a timer preset. Saving an active one-off deadline or conditional session gives the profile an editable one-hour timer.

## Automation

Open **Settings → Automation → Add rule**, choose a saved profile, then choose when to apply it. The examples below use profiles you can create yourself.

| When | Example profile | Result |
| --- | --- | --- |
| **Output connected** → AirPods Pro 3 | Work | Use the headphones for both audio output and microphone input. |
| **Daily at** → 22:00 | Evening | Lower the main monitor to 15% and use Extra Dim at −30% on the second. |
| **App starts** → Steam | Gaming | Switch sound to the monitor and raise its brightness. |
| **Process starts** → `opencode` | Night | Keep the Mac running for eight hours while allowing displays to sleep. |

**Conditions.** Add conditions and choose **All (AND)** or **Any (OR)**. For example, combine Monday–Friday, 08:00–17:00 and a connected Dell display. Overnight ranges belong to the day they start. **Battery below** applies while unplugged. Use **Time range** for a persistent interval. **Daily at** matches a single minute.

**Priority and restore.** When several rules activate together, the highest number wins. Ties follow list order. Enable **Restore when conditions end** to capture the previous setup and return to it when the rule stops matching. A manual profile selection cancels pending automatic restores. Unavailable devices are skipped.

**Timing.** Rules are checked about every five seconds while unlocked, using local time. Short-lived processes can finish between checks. Enable **Recheck after wake** to evaluate active conditions after sleep. A missed one-minute event is not replayed. Pause automation for 15, 30, 60 or 120 minutes. The history shows up to 50 recent actions for the current launch.

<details>
<summary>Archived 0.5.1 interface examples</summary>

[Interactive mockup](https://github.com/MNeroba/TwinDial/raw/refs/heads/main/Assets/Readme/v0.5.1/TwinDial-0.5.1.html) · [General](Assets/Readme/v0.5.1/general.png) · [Profiles](Assets/Readme/v0.5.1/profiles.png) · [Automation](Assets/Readme/v0.5.1/automation.png)

These examples use sample data and show the earlier settings layout.

</details>

## Updates

The built-in updater checks the latest stable GitHub release once per day by default. Turn off **Settings → Updates → Check daily** for manual checks only. Automatic installation at normal app exit is off by default. Choose **Install and restart** to update immediately. Updates require a writable, user-owned copy at `/Applications/TwinDial.app`. A temporary copy on a disk image cannot update itself.

The app checks the repository URL, release version, archive size, SHA-256 supplied by GitHub, bundle ID and code signature before replacement. The checksum and ZIP share GitHub’s trust boundary. The ad hoc signature checks integrity and does not establish a Developer ID. The installer stores the previous copy in `~/Library/Application Support/TwinDial/Previous.zip`. For manual recovery, quit TwinDial and extract that archive into Applications.

## Tested hardware

TwinDial 0.4.0 was tested on an M1 Max Mac with both displays in extended mode. The values below come from device readbacks.

| Display | Brightness | Speaker volume | Connection notes |
| --- | --- | --- | --- |
| Acer X27U | Native macOS HDR | DDC/CI | DisplayPort, active audio output |
| Dell E2422HS | DDC/CI | DDC/CI | DisplayPort through a Thunderbolt dock |

With the pointer on the Dell and the Acer selected for sound, a fine volume step changed only the Acer from 20% to 18%. A brightness step changed only the Dell from 10% to 12%. Both returned to their previous levels.

Audio switching was also tested with MacBook Pro speakers, Elgato Wave:3 and a USB PnP Audio Device. A Sony TV connected through macOS Sound settings. TwinDial followed the AirPlay route, adjusted the reported volume from 1% to 2% and restored it before returning to the Acer.

<details>
<summary>Why the Dell E2422HS sometimes needs two requests</summary>

On the tested dock, a single Get VCP request repeatedly produced a DDC null reply. A single write could also succeed at the transport level while the monitor kept its old brightness.

For this model, TwinDial starts with a normal request. After a null reply, it sends the same request twice, 50 ms apart, before reading. Only a valid paired response enables paired absolute writes on that connection. A new binding starts with ordinary requests again.

</details>

## Architecture

[Controls](Sources/TwinDial.swift) routes input from [MediaKeyTap](Sources/MediaKeyTap.swift) and the [menu](Sources/Menu.swift). Brightness follows the pointer. Volume follows the current Core Audio output.

### Profiles, rules and settings

[Settings](Sources/Settings.swift) edits the [profile and rule models](Sources/Profiles.swift). [Workspace](Sources/Workspace.swift) stores them locally, registers shortcuts and compares successive device and process snapshots. [Updater](Sources/Updater.swift) checks GitHub Releases and hands verified packages to the [installation helper](Tools/Update.sh).

### Audio routing

[AudioOutputs](Sources/AudioOutputs.swift) listens for device and volume changes. Before switching, it checks both the Core Audio object ID and device UID. It waits for macOS to confirm the new output and rejects input from a stale slider.

- For HDMI and DisplayPort, [AudioOutputInfo](Sources/AudioOutputInfo.swift) and [Dial](Sources/Policy.swift) match the device to a single display. If the match is ambiguous, TwinDial leaves the keys to macOS.
- For other outputs, TwinDial checks whether macOS exposes writable volume and mute controls. It reads the level back after a change.

### Display controls

<img src="Assets/Readme/architecture.svg" width="100%" alt="Media keys and display events feed Controls. Each external display has a Panel using DisplayServices, DDC/CI or an overlay. Keep Awake manages a separate power assertion.">

1. Each [Panel](Sources/Panel.swift) tries [DisplayServices](Sources/BrightnessControl.swift) for adjustable, active HDR. Otherwise it reads DDC/CI brightness (`0x10`). If neither works, a click-through overlay dims the screen by up to 90%. Setting brightness to 100% or quitting removes it. Monitor speaker volume uses DDC/CI (`0x62`).
2. [DDCServiceMatcher](Sources/DDCServiceMatcher.swift) rejects conflicts and ambiguous display identities. [DDCControl](Sources/DDCControl.swift) serializes transactions per physical service across reconnects. A new key sequence starts with a live hardware reading. If it fails, TwinDial cancels the relative change.
3. [LevelHUD](Sources/LevelHUD.swift) displays the requested level and updates it with the hardware reading. A failed readback shows **Unconfirmed**. A delayed reply cannot replace a newer adjustment on another screen.
4. On wake or a display change, TwinDial probes the displays again. It retries missing DDC controls after 1, 3 and 9 seconds. If native HDR brightness fails three readback checks, the next adjustment uses DDC or software dimming. Failed writes are never replayed on another display.

### Keep Awake sessions

[KeepAwake](Sources/KeepAwake.swift) releases its macOS power assertion on system sleep or, by default, screen lock. Because a keyboard lock can leave the Mac awake, TwinDial listens for lock notifications from `loginwindow` even when the menu is closed. Unlocking retries the release if the lock notification was missed or the first attempt failed. If a replacement timer cannot start, the previous session remains active.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| A screen is missing | Use extended mode. TwinDial skips mirrored and built-in displays. |
| The brightness row says **Software** or volume is unavailable | Enable DDC/CI in the monitor menu, check the cable or dock and click **Refresh**. Try a direct connection to isolate the dock. Software dimming cannot control speakers. |
| Media keys stopped working after an update | Remove the old Accessibility entry, add `/Applications/TwinDial.app` again and enable it. TwinDial checks the listener every 30 seconds. |
| Volume keys affect a different device | Compare the default macOS output with the device shown in **Sound**. Identical names may prevent an unambiguous match. |
| A rule did not run | Check that automation and the rule are both enabled. Reproduce the event after unlocking. For a process rule, enter the exact executable name. |
| A profile skipped a device | Reconnect the device and check the selected input, output or display in the profile. |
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

This runs the tests, builds `.build/TwinDial.zip` and verifies the package without installing it. [GitHub Actions](.github/workflows/macos.yml) runs the same checks. Tests cover on-screen indicators, routing, DDC frames, simulated transport failures, power requests and installer rollback. [Audio tests](Tests/Audio.swift) simulate output changes, AirPlay, device removal, mute and volume readback without changing the Mac’s audio settings.

<details>
<summary>Install a local build and migrate a previous copy</summary>

After a successful build, run `/bin/bash ./Install.command` from the full project directory as your usual user. The installer uses the existing ZIP, so rebuild after source changes. Avoid `sudo`. Your account needs write access to `/Applications`.

The installer verifies the signature, backs up an existing installation, installs the app and launches it. It migrates an older copy from `~/Applications`. Backups live in `~/Library/Application Support/TwinDial/` as `Previous.zip` and `PreviousUser.zip`. After a move, check Accessibility and Open at login.

</details>

### Build the disk image

After the build, run `bash Tools/package.sh` on macOS with Python 3 installed. Packaging installs dmgbuild 1.6.7 in a local virtual environment, exercises the update helper on temporary copies, creates the disk image, mounts it read-only and verifies both the app signature and the Applications shortcut. Output files and SHA-256 checksums go into `.build/release/`.

### Verify the public update channel

Run `bash Tests/LiveUpdate.sh` on macOS to test the upgrade from the published 0.5.0 build. The test checks the pinned baseline ZIP, uses the scheduled updater to find the latest stable release, verifies its download and tests installation on quit with the original 0.5.0 helper. It checks both the installed version and the signed backup in a temporary directory. Pass a version such as `0.6.0` to require that exact release. The second argument selects the baseline, 0.5.0 or 0.5.1. Release CI tests both. The test never opens either app or replaces your installed copy.

## License

[GPL-3.0-or-later](LICENSE). TwinDial includes adapted code from [OpenDisplay](https://github.com/aquitaine/OpenDisplay). See [NOTICE](NOTICE) for attribution and the upstream revision.
