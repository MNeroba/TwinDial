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
  <strong><a href="https://github.com/MNeroba/TwinDial/releases/download/v0.5.0/TwinDial-0.5.0-macos-arm64.dmg">Download TwinDial 0.5.0 · DMG</a></strong> ·
  <a href="https://github.com/MNeroba/TwinDial/releases/tag/v0.5.0">Release notes &amp; checksum</a> ·
  <a href="#new-in-050">What’s new</a> ·
  <a href="#install">Install</a> ·
  <a href="#architecture">Architecture</a> ·
  <a href="#troubleshooting">Troubleshooting</a>
</p>

**TwinDial** puts one volume slider for your active audio output and a brightness slider for each external monitor in the macOS menu bar. Move the pointer to the screen you want to dim. The volume keys still follow the device playing your audio.

<p align="center">
  <a href="Assets/Readme/controls.png"><img src="Assets/Readme/controls.png" width="38%" alt="TwinDial showing X27U sound, separate Acer and Dell brightness sliders and Keep Awake"></a>
  &nbsp;
  <a href="Assets/Readme/outputs.png"><img src="Assets/Readme/outputs.png" width="57%" alt="Sound menu with X27U checked, Dell, USB devices, MacBook Pro speakers and the AirPlay settings shortcut"></a>
</p>

<p align="center"><sub>TwinDial 0.4.0 · Build 10 · Click the device name in Sound to switch outputs.</sub></p>

## New in 0.5.0

- **Extra Dim** extends the brightness slider to −90%. Zero is the monitor’s hardware minimum. Below zero TwinDial adds a click-through black shade. This does not turn off a display or reduce backlight power below its hardware minimum. A display with only software controls keeps the original 0–100% slider. Use the monitor’s **…** menu to disable Extra Dim or reset to 50%.
- The **link** icon couples brightness sliders. A drag sets a common level. Brightness keys move each display by a relative step. Applying a profile always uses individual saved values.
- Expand **Microphone** to select a system input. The mute button appears when Core Audio exposes a writable mute control. Calls using an explicitly selected input may ignore system settings. Bluetooth battery readings appear when the Mac reports them for the selected device by name. Some devices or versions of macOS omit individual readings.
- Open the gear to show or hide controls and select **English**, **Русский**, **Latviešu** or the system language. English is the fallback.

### Profiles and automation

1. Set the desired monitor levels, audio output, microphone and Keep Awake mode.
2. Open **Settings → Profiles → Save current setup**. Give the profile a name, edit levels and optionally assign ⌥⌘1–9. Uncheck a display or choose **Unchanged** to leave that control alone. Profiles store device identifiers locally. A missing or ambiguous display is skipped. The highlighted profile is the last one applied.
3. In **Automation**, choose **Add rule**, a saved profile and a trigger. Select an attached device, a running app, an exact executable name, a daily local time or an AC power event. To respond to a dock, choose a display on that dock. Create a separate disconnection or quit rule to switch back.
4. To schedule sleep prevention, save a profile with **Mac only** and a timer, then use a daily rule. To end at a specific time, schedule another profile with Keep Awake off.

Rules check transitions approximately every five seconds while unlocked. The first matching rule wins. Startup, editing rules and unlocking establish a baseline. Missed events are not replayed. Very short processes can fall between checks. A profile stores a timer preset, with an editable one-hour default for a captured one-off deadline or conditional session.

### Updates

The built-in updater checks the latest stable GitHub release once per day by default. Turn off **Settings → Updates → Check daily** for manual checks only. Automatic installation at normal app exit is off by default. Choose **Install and restart** to update immediately. Updates require a writable, user-owned copy at `/Applications/TwinDial.app`. A temporary copy on a disk image cannot update itself.

The app checks the repository URL, release version, archive size, SHA-256 supplied by GitHub, bundle ID and code signature before replacement. The checksum and ZIP share GitHub’s trust boundary. The ad hoc signature checks integrity and does not establish a Developer ID. The installer stores the previous copy in `~/Library/Application Support/TwinDial/Previous.zip`. For manual recovery, quit TwinDial and extract that archive into Applications.

### Sound

Choose a device in **Sound** to change the Mac’s default audio output. A checkmark follows the current device, including changes made in macOS. Connecting or disconnecting a device updates the list. TwinDial leaves the separate sound effects setting alone.

| Output | How volume works |
| --- | --- |
| HDMI or DisplayPort monitor | TwinDial uses DDC/CI when the output matches one monitor. Switching monitors moves the volume control to the new output. |
| Mac speakers, headphones, USB or Bluetooth | The slider adjusts system volume when the device supports it. macOS handles the volume keys. |
| AirPlay | Connected receivers appear when Core Audio exposes them as outputs. The slider appears if the receiver supports volume control. |

**Connecting an AirPlay receiver.** If the receiver is missing from the list, choose **AirPlay & Sound Settings…** and select it in [Sound → Output](https://support.apple.com/en-gb/guide/mac-help/mchlp2256/mac). macOS handles discovery and pairing. A TV may wake when selected. The connected receiver may appear as **AirPlay** in TwinDial.

You can hide the macOS Sound icon in menu bar settings if you prefer to use TwinDial alone. TwinDial leaves that preference unchanged.

### On-screen feedback

<p align="center">
  <a href="Assets/Readme/brightness.png"><img src="Assets/Readme/brightness.png" width="180" alt="Dell E2422HS brightness at 10 percent"></a>
  &nbsp;&nbsp;&nbsp;
  <a href="Assets/Readme/volume.png"><img src="Assets/Readme/volume.png" width="180" alt="Acer X27U volume at 20 percent"></a>
</p>

Adjust a slider or press a media key handled by TwinDial. The device name, percentage and 16-segment bar appear near the bottom of the target display. The indicator lets clicks pass through and fades after 1.2 seconds. For system volume sliders, it appears on the screen with the pointer.

The new speaker-and-sun icon stays in place during adjustments. A cup replaces it while **Keep Awake** is active.

## Everyday controls

| Action | What happens |
| --- | --- |
| Click the menu bar icon | Open Sound, Brightness and Keep Awake. |
| Press a brightness key | Adjust the screen under the pointer. macOS handles the built-in display. |
| Press volume up, volume down or mute | Control the current HDMI or DisplayPort output if it matches one DDC-capable display. Headphones, built-in audio and ambiguous matches pass through to macOS. |
| Hold <kbd>Shift</kbd> + <kbd>Option</kbd> with a media key | Use a smaller step, with a minimum of one hardware unit. |
| Click a speaker icon | Mute or restore the active output when supported. |
| Right-click the menu bar icon | Toggle Keep Awake in the preferred mode without opening the panel. |
| Click Refresh | Detect displays again after reconnecting a cable, changing HDR or enabling DDC/CI. |

### Keep Awake

Choose **Mac + displays** or **Mac only**. The second keeps the computer working while its displays may sleep. The switch starts an indefinite session. Use **Timer** for 5–30 minutes, 1, 2, 5 or 8 hours, a future date and time, a running app, a PID or AC power. **While downloading** watches for existing Safari, Chrome and Firefox temporary items ending in `.download`, `.crdownload` or `.part` in Downloads. The Mac may request folder access. Other download locations, network transfers and stalled files cannot reliably be detected by filename.

The cup shows that a session is active. Right-click it to stop. System sleep and quitting always end a session. Locking ends sessions unless you specifically allow **Mac only** to continue in Settings. Closing a laptop lid, low battery and explicit sleep can still put the Mac to sleep.

## Install

Requires **macOS 14 or later** on **Apple silicon**. Quit other apps that intercept display keys before launching TwinDial.

### Prebuilt app

1. [Download the Apple silicon DMG](https://github.com/MNeroba/TwinDial/releases/download/v0.5.0/TwinDial-0.5.0-macos-arm64.dmg) and quit any running copy of TwinDial.
2. Open the disk image and drag **TwinDial** onto **Applications**. Replace any previous copy, eject the disk image and launch TwinDial from Applications.
3. For media keys, allow TwinDial in **System Settings → Privacy & Security → Accessibility**. After an update, you may need to remove the old entry and add the app again. Sliders work without this permission.

> [!NOTE]
> The release is ad hoc signed and has not been notarized. macOS may block the download from launching. You can [build from source](#build-from-source) instead.

<details>
<summary>Verify the downloaded DMG</summary>

Download the [SHA-256 file](https://github.com/MNeroba/TwinDial/releases/download/v0.5.0/TwinDial-0.5.0-macos-arm64.dmg.sha256) into the same folder as the disk image. In that folder, run

```sh
shasum -a 256 -c TwinDial-0.5.0-macos-arm64.dmg.sha256
```

The result should end in `OK`.

</details>

**Privacy.** Settings and automation data stay on the Mac. TwinDial listens to media events and registers chosen shortcuts without collecting typed text. Input selection uses Core Audio properties without recording sound. Bluetooth charge detection uses the local system report. Only enabled process rules inspect executable names. Update checks and downloads connect to GitHub. No profiles, device lists or process names are included in these requests.

**Uninstall.** Disable **Open at login** if enabled, quit TwinDial and remove the app.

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

## License

[GPL-3.0-or-later](LICENSE). TwinDial includes adapted code from [OpenDisplay](https://github.com/aquitaine/OpenDisplay). See [NOTICE](NOTICE) for attribution and the upstream revision.
