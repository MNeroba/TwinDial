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
  <strong><a href="https://github.com/MNeroba/TwinDial/releases/download/v0.7.0/TwinDial-0.7.0-macos-arm64.dmg">Download TwinDial 0.7.0 · DMG</a></strong> ·
  <a href="https://github.com/MNeroba/TwinDial/releases/tag/v0.7.0">Release notes &amp; checksum</a> ·
  <a href="#profiles">Profiles</a> ·
  <a href="#automation">Automation</a> ·
  <a href="#dim-when-away">Calibration</a> ·
  <a href="#install">Install</a> ·
  <a href="#architecture">Architecture</a> ·
  <a href="#troubleshooting">Troubleshooting</a>
</p>

**TwinDial** controls external monitor brightness, sound, microphone input and sleep from the macOS menu bar. Save your setup as a profile, then switch with a click, a keyboard shortcut or an automation rule.

### New in 0.7.0

The settings window now has five sections. The menu bar controls and keyboard shortcuts stay in place.

| Section | Frequent actions | More options |
| --- | --- | --- |
| General | Login, language, compact mode, scrolling | Visible controls, Appearance, Updates |
| Sound & Displays | Link brightness, Extra Dim, remember volume, headphone limits | Audio devices, microphone, output priority |
| Keep Awake | Countdown, notifications, low battery protection | Activity detection, network interface, download folders |
| Profiles | Save, apply and edit a setup | Shortcuts, favorites, per-device changes |
| Automation | [Dim when away](#dim-when-away), [scenarios](#automation), pause | Signal and history, rule tests and priority |

Use **More** at the bottom of the sidebar for Diagnostics and settings import/export. Existing profiles, rules, volume limits, Bluetooth calibrations and update choices carry over from 0.6.4.

![Automation with Apple Watch and an evening schedule](Assets/Readme/v0.7.0/automation.png)

<details>
<summary>Explore all five sections, scenarios and calibration</summary>

[General](Assets/Readme/v0.7.0/general.png) · [Sound & Displays](Assets/Readme/v0.7.0/devices.png) · [Keep Awake](Assets/Readme/v0.7.0/awake.png) · [Profiles](Assets/Readme/v0.7.0/profiles.png) · [Automation](Assets/Readme/v0.7.0/automation.png)

![Scenario picker](Assets/Readme/v0.7.0/scenarios.png)
![Calibration assistant](Assets/Readme/v0.7.0/calibration.png)

</details>

*SwiftUI views captured on macOS in Russian with sample devices and profiles.*

## Install

Requires **macOS 14 or later** on **Apple silicon**. Quit other apps that intercept display keys before launching TwinDial.

1. [Download the Apple silicon DMG](https://github.com/MNeroba/TwinDial/releases/download/v0.7.0/TwinDial-0.7.0-macos-arm64.dmg) and quit any running copy of TwinDial.
2. Open the disk image and drag **TwinDial** onto **Applications**. Replace any previous copy, eject the disk image and launch TwinDial from Applications.
3. For media keys, allow TwinDial in **System Settings → Privacy & Security → Accessibility**. After an update, you may need to remove the old entry and add the app again. Sliders work without this permission.

> [!NOTE]
> The release is ad hoc signed and has not been notarized. macOS may block the download from launching. You can [build from source](#build-from-source) instead.

<details>
<summary>Verify the downloaded DMG</summary>

Download the [SHA-256 file](https://github.com/MNeroba/TwinDial/releases/download/v0.7.0/TwinDial-0.7.0-macos-arm64.dmg.sha256) into the same folder as the disk image. In that folder, run

```sh
shasum -a 256 -c TwinDial-0.7.0-macos-arm64.dmg.sha256
```

The result should end in `OK`.

</details>

**Privacy.** Settings and automation data stay on the Mac. TwinDial listens to media events and registers chosen shortcuts without collecting typed text. Input selection and mute use Core Audio properties. The opt-in microphone meter computes signal levels locally while visible and discards audio buffers. CPU and network sessions use aggregate system counters. Download sessions inspect file names, sizes and modification times in the selected folders. Bluetooth charge detection uses the local system report. Process rules inspect executable names while active or during a rule preview. Proximity discovery uses local Bluetooth APIs. Calibration stores per-device identifiers, median readings, thresholds and an optional signal lifetime locally. Individual signal samples stay in memory. **Forget device** removes the selected calibration. Exported settings include saved calibration data. Update checks and downloads connect to GitHub. No profiles, device lists or process names are included in these requests.

**Uninstall.** Disable **Open at login** if enabled, quit TwinDial and remove the app.

## Everyday controls

| Action | What happens |
| --- | --- |
| Click the menu bar icon | Open the panel with your saved profiles and visible controls. |
| Press a brightness key | Adjust the external display under the pointer, or all external displays when linked. macOS handles the built-in display. |
| Press volume up, volume down or mute | Control the current HDMI or DisplayPort output if it matches one DDC-capable display. Headphones, built-in audio and ambiguous matches pass through to macOS. |
| Hold <kbd>Shift</kbd> + <kbd>Option</kbd> with a media key | Use a smaller step, with a minimum of one hardware unit. |
| Click a speaker icon | Mute or restore the active output when supported. |
| Right-click the menu bar icon | Open quick actions for Keep Awake, microphone mute, profiles, automation, compact mode, settings and Quit. |
| Option-click the menu bar icon | Toggle Keep Awake in the selected mode. |
| Click the pin | Keep the panel above other windows until you close it. |
| Click a section chevron | Collapse or expand a section. Folded rows show the available levels and session status. |
| Scroll over a slider | Adjust the level in 2-point steps. Hold Option for 1-point steps. |
| Double-click a percentage | Enter a whole number and press Return. Escape cancels. Extra Dim accepts negative levels on supported displays. |
| Click the gear | Open settings, including Updates and Diagnostics. Open at login is under General. |
| Press <kbd>⌥</kbd> + <kbd>⌘</kbd> + <kbd>1</kbd>–<kbd>9</kbd> | Apply the profile assigned to that number. |
| Click Refresh | Detect displays again after reconnecting a cable, changing HDR or enabling DDC/CI. |

Open **Settings → General** to choose which controls appear and set the language to English, Русский, Latviešu or the system default. TwinDial falls back to English.

**Settings → General → Appearance** lets you drag sections into order or use the arrow buttons. Adjust panel opacity and preview the HUD size, position and duration. Compact mode hides monitor badges and normal battery details. Low charge remains visible. Disable **Scroll to adjust** to avoid accidental changes on a trackpad. Brightness scrolling is reserved for navigation with three or more displays.

### Brightness and Extra Dim

Use the **link** icon to control multiple displays together. Sliders and brightness keys preserve the difference by default until one display hits a limit. For example, adding five points to 32% and 0% yields 37% and 5%. Select **Sound & Displays → Mode → Same brightness** for a shared target. Profiles always apply the individual levels you saved.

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
| **While downloading** | Partial files (.download, .crdownload, .part) disappear or stop changing for the idle period. Only the top level is checked. A stalled transfer may look finished. An unreadable folder shows a warning. Check permissions or stop the session manually. |
| **Network** | Upload and download stay below the threshold for the idle period. Select one interface to avoid counting both VPN and physical traffic. Missing measurements suspend the idle countdown. |
| **CPU** | System-wide CPU usage stays below the selected percentage for the idle period. Background work can keep the session active. **CPU by app** monitors the selected PID until idle or exit. One busy core is 100%. Separate helper processes are excluded. |

**Keep Awake → Activity detection** lets you set the idle period, download folders and thresholds. Automatic mode follows recent load. After four readings it uses 40% of the upper quartile of the last 12 measurements, bounded to 10–40% CPU or 50–512 KiB/s. The automatic network option uses the busiest active interface in each interval to avoid adding overlapping counters. New installations start with both options enabled. Upgrades keep previous settings.

**Settings → Keep Awake** controls session behavior. Enable low-battery protection to end or block sessions at your chosen charge level when unplugged. You can also show the countdown in the menu bar and request a notification on completion. The speaker-and-sun icon turns orange throughout a session and returns to the system tint when it ends.

System sleep and quitting always end a session. Locking ends sessions unless you specifically allow **Mac only** to continue in Settings. Closing a laptop lid, low battery and explicit sleep can still put the Mac to sleep.

### Sound and microphone

Choose a device in **Sound** to change the Mac’s default audio output. A checkmark follows the current device, including changes made in macOS. Connecting or disconnecting a device updates the list. TwinDial leaves the separate sound effects setting alone.

| Output | How volume works |
| --- | --- |
| HDMI or DisplayPort monitor | TwinDial uses DDC/CI when the output matches one monitor. Switching monitors moves the volume control to the new output. |
| Mac speakers, headphones, USB or Bluetooth | The slider adjusts system volume when the device supports it. macOS handles the volume keys. |
| AirPlay | Connected receivers appear when Core Audio exposes them as outputs. The slider appears if the receiver supports volume control. |

Click the device name beside **Sound** or **Microphone** to choose an output or input. Both menus mark the current device. The button next to **Microphone** toggles mute when Core Audio supports it. An app with its own input selection may ignore the system default. When macOS reports battery levels for the selected Bluetooth device, TwinDial shows them below the volume slider.

**Settings → Sound & Displays → Audio devices** adds optional device policies. Choose **Prefer built-in microphone** to use an available built-in input when switching to Bluetooth. Per-device choices override this preference, and a muted input will not be switched to an unmuted one. The first available priority device wins when a listed output connects or disconnects. A manual selection in TwinDial gives you a 30-second override. Expand **Device preferences** to set an individual initial cap or microphone. Bluetooth speakers can opt out of the headphone policy. Explicit profile inputs take precedence. Review mute in the calling app if it uses an independent input.

- Remember volume by device UID on supported outputs. With the initial limit enabled, TwinDial caps restored and automated levels for Bluetooth and recognized headphones. This applies when macOS reports the active route. It cannot guarantee the level of the first sound or limit later manual adjustments.
- Enable the global **Control–Option–M** shortcut for the default input. Gain and hardware mute are available only when the device exposes writable controls.
- Expand **Microphone** and click **Input meter** to request microphone permission and view the live signal. Stop it by clicking again or closing the panel. Switching microphones also stops the meter.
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
3. Uncheck any monitor you want to leave alone. For audio, choose **Unchanged** to keep the current device or mute state. New profiles leave Keep Awake unchanged. Choose **Off** to stop a session or select a mode and duration. Timed sessions offer their remaining duration. A live PID or download is never copied into a profile.
4. Automation cannot issue an unmute command without **Allow automation to activate microphone** in that profile. A return operation never issues an unmute command. The mute button and shortcut control only the default input supported by macOS.
5. Click the profile or choose **Apply** in Settings. The latest profile shows an hourglass during application, a checkmark or lightning bolt on success, a dot after a manual change and a warning after a partial application.

Right-click a profile to edit, update from the current setup, duplicate, favorite or delete it. Up to three favorites appear in the panel. The overflow menu lists all profiles. Hover to preview changes. TwinDial waits up to about 15 seconds for missing devices, checks brightness and sound independently and skips ambiguous displays.

**Settings → More → Export JSON** includes profiles, rules, device identifiers, folder paths and preferences. Keep the file private. Import replaces workspace settings after confirmation, preserves local update choices and disables automation, Bluetooth dimming and automatic unmute until reviewed. The login item, app language and volume history remain local. **Diagnostics** copies a separate report without device names, paths, Bluetooth identifiers or profile contents.

## Automation

Open **Settings → Automation → Add scenario**. Choose **Evening** for scheduled brightness, **Headphones** for audio routing, **Workstation** for a connected display, or **Video player** for Keep Awake while a chosen application is open. The player scenario follows the lifetime of the app, including while playback is paused. These four templates can use a saved profile or create one when you click Save. A matching state can take effect immediately.

**Dim when away** opens the same Bluetooth setup as the main automation card. **Custom rule** opens the full editor. If there are no profiles yet, saving a custom rule also saves the current setup. For example, try these rules with your own profiles.

| When | Example profile | Result |
| --- | --- | --- |
| **Output connected** → AirPods Pro 3 | Work | Use the headphones for both audio output and microphone input. |
| **Daily at** → 22:00 | Evening | Lower the main monitor to 15% and use Extra Dim at −30% on the second. |
| **App starts** → Steam | Gaming | Switch sound to the monitor and raise its brightness. |
| **Process starts** → `opencode` | Night | Keep the Mac running for eight hours while allowing displays to sleep. |

**Events and states.** An event requires a new transition. Use **App quits** for an actual exit, or **App is closed** if the app simply needs to be absent. Combine one event with states for conditional actions. Multiple events under AND must occur in the same sampling interval. For ongoing schedules choose state conditions, for example **Time range** and **Display is connected**. Click the rule summary to open **Test rule**, a read-only view of current conditions, overlaps and the next scheduled start. A matching state alone cannot recreate a missed event.

**Conditions.** Add conditions and choose **All (AND)** or **Any (OR)**. For example, combine Monday–Friday, 08:00–17:00 and a connected Dell display. Overnight ranges belong to the day they start. **Battery below** applies while unplugged. Use **Time range** for a persistent interval. **Daily at** is a one-shot event. Automatic return is unavailable on rules containing this event.

**Priority and restore.** The highest priority wins, with ties resolved in list order. New rules assign automatic priority to apps and processes (40), devices (30), battery and power transitions (20), then schedules and power states (10). Each extra required condition adds one point up to nine. An OR rule uses the lowest matching category weight across its conditions. Existing numeric priorities are preserved. Expand **Priority** in the editor to override it. A work schedule that starts during a higher-priority gaming session can take over when the game closes. **Restore when conditions end** tracks the fields controlled by the profile. Manual changes in TwinDial take precedence. Selecting a profile manually clears pending returns. Activity history reports unavailable devices and priority conflicts.

**Timing.** Rules are checked about every five seconds while unlocked, using local time. Short-lived processes can finish between checks. Enable **Advanced → Recheck after wake** to evaluate active conditions after sleep. A missed one-minute event is not replayed. Pause automation for 15, 30, 60 or 120 minutes. The history shows up to 50 recent actions for the current launch.

### Dim when away

Use **Settings → Automation → Dim when away** to dim your displays when you leave with a Bluetooth device. The Mac must also be idle. This feature estimates proximity from signal strength (RSSI) and does not lock your Mac.

1. Choose **Set up** or **Recalibrate → Change device**. Allow Bluetooth access. Select connected AirPods or a named Apple Watch **LE** entry. If names repeat, check the identifier suffix and live signal.
2. Click **Measure at desk**. Wear the device normally and stay at the Mac until the measurement finishes (10–60 seconds).
3. Click **Start and walk away** while still at the Mac. Take the device with you and stay at the target location between the two system sounds. The first 10 seconds are for walking.
4. Return to the Mac. Choose **Enable dimming** or **Save** to accept the result. Cancel keeps the previous device and calibration. Ensure Automation is on and not paused.

**Test for 4 s** temporarily reduces the brightness of all displays using the same hardware-first path as a real departure. Stop early or wait for automatic restoration. The test bypasses Bluetooth and the idle timer.

| Phase after clicking Start and walk away | Action |
|---|---|
| 0–10 s | Walk to the target location. |
| First tone at 10 s | Stay there while TwinDial measures the signal. |
| Second tone at 20–70 s | Return to your desk and review the result. |

**Signal quality.** Each measurement needs at least four fresh readings spanning five seconds. Readings less than 0.7 seconds apart are filtered out. A displayed LE signal can be several seconds old. Reading it from the cache never advances the counter. The gap between the weaker quartile at the desk and the stronger quartile away must be at least 8 dB. If the readings overlap, move farther away and repeat step 2. A failed or cancelled calibration leaves the previous thresholds intact.

**If the count stalls**, let the step finish. TwinDial automatically extends the measurement and refreshes the LE scan after eight seconds of silence. For AirPods, connect them to this Mac, choose the entry without **LE** and play audio. For Apple Watch, scan again and check the identifier suffix. If fewer than four readings arrive in a minute, try a different device. Changing the dim threshold does not increase the sample count.

**Signal and history** contains the live readings, thresholds, last 16 transitions and per-display methods. With a calibrated threshold, TwinDial can adjust both thresholds together by up to 3 dB using fresh nearby readings during keyboard or mouse activity. This adjustment stays in memory. Turn off **Adapt to the signal at my desk** for fixed thresholds. A manual threshold override disables the adjustment.

For example, steady readings of −52 dBm at the desk and −76 dBm at the door give a dim threshold of −68 dBm and a return threshold of −60 dBm. **Use calibrated threshold** restores the saved value after a manual adjustment. Without calibration the defaults are −75 dBm to dim and −67 dBm to return. The default delay is 20 seconds and the reduction is 75%.

#### How dimming works

TwinDial first needs a nearby reading. Once the signal reaches the dim threshold, the configured delay and Mac inactivity must both be satisfied. The detector requires a second weak reading for signal-based dimming. An excursion above the dim threshold for less than six seconds can keep the timer running, but dimming waits for another weak reading. Two fresh readings at or above the return threshold cancel the countdown or restore the display. Mouse or keyboard activity, pausing automation or quitting normally also restores brightness.

LE readings expire after 6–22 seconds depending on calibration. Before dimming, the detector remembers an armed device across gaps of up to 30 seconds. An expired signal cannot start or confirm dimming. Longer gaps require a new nearby reading. If a signal expires while dimmed, the displays return to normal. The scan automatically retries when a monitored LE device goes quiet.

**To troubleshoot**, leave with the selected device and stay away beyond the delay. Return and expand **Signal and history → Dimming history**. Check the lowest signal, whether the countdown started, and whether a hardware change or software shade followed. The delay begins at the first qualifying weak reading. For example, with a threshold of −74 dBm and a 10-second delay, a brief bounce to −73 dBm no longer resets the entire wait.

| Display | First choice | Fallback |
|---|---|---|
| Built-in or supported Apple display | Native brightness, where available | Full-screen shade |
| External HDR display | Native HDR control when available, otherwise the detected DDC/CI route | Full-screen shade |
| External SDR display | DDC/CI or supported native control | Full-screen shade |

A 75% reduction takes a hardware setting of 32% to about 8%. A screen already at 0% uses a software shade. The shade covers the full screen and lets clicks pass through. The setting controls the brightness value, so the perceived change varies by display. Normal profile values stay separate from the temporary adjustment. TwinDial checks the live hardware level before restoring and leaves a newer manual change alone. If a monitor loses power or disconnects during restoration, check its brightness after reconnecting.

**Compatibility.** This Mac-only feature uses [IOBluetooth raw RSSI](https://developer.apple.com/documentation/iobluetooth/iobluetoothdevice/rawrssi%28%29) and [Core Bluetooth advertisements](https://developer.apple.com/documentation/corebluetooth/cbcentralmanagerdelegate/centralmanager%28_%3Adiddiscover%3Aadvertisementdata%3Arssi%3A%29). Apple Watch can be invisible, unnamed or change identifiers. TwinDial cannot infer wrist detection or reliably identify an anonymous watch. If the device is absent or the signal is unavailable, choose another device. A missing or invalid sample cannot trigger dimming. **Also dim on disconnection** is an explicit fallback for paired devices only. Switching AirPods to a phone or closing their case may also trigger that fallback. Only one device is monitored at a time.

<details>
<summary>Archived 0.5.1 interface examples</summary>

[Interactive mockup](https://github.com/MNeroba/TwinDial/raw/refs/heads/main/Assets/Readme/v0.5.1/TwinDial-0.5.1.html) · [General](Assets/Readme/v0.5.1/general.png) · [Profiles](Assets/Readme/v0.5.1/profiles.png) · [Automation](Assets/Readme/v0.5.1/automation.png)

These examples use sample data and show the earlier settings layout.

</details>

## Updates

The built-in updater checks the latest stable GitHub release once per day by default. Turn off **Settings → General → Updates → Check daily** for manual checks only. Automatic installation at normal app exit is off by default. Choose **Install and restart** to update immediately. Updates require a writable, user-owned copy at `/Applications/TwinDial.app`. A temporary copy on a disk image cannot update itself.

Failed scheduled downloads retry after 15 minutes while daily checks are enabled. Settings shows the last successful check. You can cancel a staged installation before quitting.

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

[Settings](Sources/Settings.swift) includes the [sidebar](Sources/SettingsChrome.swift), [scenario templates](Sources/Scenarios.swift) and [Bluetooth setup](Sources/DistanceSettings.swift). It edits the [profile and rule models](Sources/Profiles.swift). [Workspace](Sources/Workspace.swift) stores them locally, registers shortcuts and compares successive device and process snapshots. [Updater](Sources/Updater.swift) checks GitHub Releases and hands verified packages to the [installation helper](Tools/Update.sh).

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

Run `bash Tests/LiveUpdate.sh` on macOS to test the upgrade from the published 0.5.0 build. The test checks the pinned baseline ZIP, uses the scheduled updater to find the latest stable release, verifies its download and tests installation on quit with the original 0.5.0 helper. It checks both the installed version and the signed backup in a temporary directory. Pass a version such as `0.7.0` to require that exact release. The second argument selects 0.5.0, 0.5.1, 0.6.0, 0.6.1, 0.6.2, 0.6.3 or 0.6.4. Release CI checks all seven. For 0.6.0 through 0.6.4 the test verifies the updater source against the pinned baseline before compiling it. Earlier baselines exercise the current lookup with their original bundle version and installer. The test never opens either app or replaces your installed copy.

## License

[GPL-3.0-or-later](LICENSE). TwinDial includes adapted code from [OpenDisplay](https://github.com/aquitaine/OpenDisplay). See [NOTICE](NOTICE) for attribution and the upstream revision.
