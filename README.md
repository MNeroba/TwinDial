<img src="Assets/TwinDial.png" width="104" alt="TwinDial">

# TwinDial

Brightness and speaker volume for external displays, from the macOS menu bar.
Designed for an Apple silicon Mac with an Acer X27U and a Dell E2422HS in extended mode.

[Download TwinDial 0.3.1 for Apple silicon](https://github.com/MNeroba/TwinDial/releases/download/v0.3.1/TwinDial-0.3.1-macos-arm64.zip) · [Release notes and checksum](https://github.com/MNeroba/TwinDial/releases/tag/v0.3.1)

## Changes in 0.3.1

- Build 7 adds a workaround for the Dell E2422HS over DisplayPort through a Thunderbolt dock. After a DDC null reply, TwinDial tries sending the same request twice, 50 ms apart, before reading. A validated paired response enables paired absolute brightness and volume writes for that connection. Refresh starts with ordinary requests again.
- Each new series of brightness or volume key presses starts with a live hardware reading when hardware control is active. The menu bar shows an ellipsis while waiting for confirmation. A failed read cancels the relative change. A fine step moves at least one hardware unit.
- DDC requires a unique match between the display and its service. Conflicting identifiers or indistinguishable monitors can leave only native HDR or software dimming available. Connections to the same service share a transaction queue across reconnects.
- If HDR brightness does not reach the requested level after three checks, TwinDial switches to DDC or software dimming. The next key press uses the new route.
- A failed timer replacement preserves the previous Keep Awake session. The installer cleans up failed checks and keeps recovery files if it cannot complete a rollback.

## Install

Requires macOS 14 or newer on Apple silicon.

### Prebuilt app

Download the ZIP above, quit any running copy of TwinDial, extract the archive and move `TwinDial.app` to `/Applications`. Launch it from there. The app is ad hoc signed and has not been notarized. macOS may block the downloaded build. You can also build from source.

### Build from source

Use Xcode 26 or newer with Swift 6. Xcode 16.4 can crash while compiling the optimized SwiftUI menu. The build downloads no additional packages.

Clone the repository or extract the full source archive. In Terminal, open the TwinDial directory containing `build.sh` and run the following commands as your usual macOS user.

```sh
bash test.sh && bash build.sh && /bin/bash ./Install.command
```

If you already built TwinDial, run `/bin/bash ./Install.command` from that directory. A temporary file preview can separate the installer from its build files. If you see `permission denied`, use the original script in the project folder. Avoid `sudo` because the installer uses your home directory for migration and backups.

The installer uses the existing `.build/TwinDial.zip` if present. Run the build again after changing the source. It installs to `/Applications/TwinDial.app`, checks the ad hoc signature and launches the app. Quit other display key handlers first. TwinDial leaves their settings alone. Your account needs write access to /Applications. The installer migrates an existing copy from `~/Applications` and backs it up in `~/Library/Application Support/TwinDial/PreviousUser.zip`. After moving, check Accessibility and Open at login.

## Use

Click the sliders icon in the menu bar. Each connected external display gets separate controls. Orange adjusts brightness and teal adjusts volume. The waveform marks the active display audio output.

- **Brightness** follows the pointer. The built-in screen stays under macOS control. Hold Shift and Option for smaller steps.
- **Volume and mute** follow the current HDMI or DisplayPort audio output when its name identifies one display with DDC volume. Headphones, built-in audio and ambiguous devices pass through to macOS. Click the speaker to toggle zero volume and restore the previous level.
- **Refresh** probes displays again after a cable change. The app also checks after wake and display changes.
- **Open at login** is optional. Disable it before uninstalling. Quit and remove the app to uninstall.

Allow Accessibility when prompted to use media keys. The sliders work without it. After replacing a locally signed build, remove and re-add TwinDial in Accessibility if necessary. TwinDial handles system media events only. It does not remap a keyboard, request raw keyboard access, collect typed text or use a network service.

## Keep Awake

Right-click the TwinDial menu bar icon to toggle Keep Awake without opening the panel. Left-click to open the controls. Click the cup or switch to keep the Mac and displays awake indefinitely. Click again to stop. **Timer** starts a session for 5, 10, 15 or 30 minutes or 1, 2 or 5 hours. Choosing a duration replaces the current session. The switch always defaults to indefinite.

A filled cup in the menu bar indicates an active session. Open the menu to see the time remaining. Quitting ends the session and TwinDial starts with Keep Awake off. Manual sleep and lid closure still work. Keeping displays on increases battery use.

## Brightness order

1. For active HDR only, try the macOS brightness slider via DisplayServices if it reports an adjustable, valid level.
2. Otherwise try monitor brightness via DDC/CI (VCP 0x10).
3. If both are unavailable, dim the display with a click-through overlay. Its maximum opacity is 90%. At 100% brightness the overlay is removed. Quitting clears it.

Speaker volume is probed separately (VCP 0x62). If unavailable, enable DDC/CI in the monitor menu, check the cable or dock and press Refresh. Software dimming does not provide speaker volume. Some monitors acknowledge writes without changing their output.

## Recovery and diagnostics

TwinDial checks the media key listener every 30 seconds. Audio output changes update the menu through CoreAudio. A wake or reconnect during a write triggers a fresh probe once the writes finish. A failed brightness write restores the last confirmed value. If native HDR control fails, TwinDial checks DDC and software dimming instead. Refresh retries the native route. Failed writes are never replayed on another display.

DDC recovery uses bounded delays of 1, 3 and 9 seconds, including when only the initial volume read failed. Refresh starts a new attempt. To inspect display recovery and media key status in Terminal, run the following command.

```sh
log show --last 15m --info --predicate 'subsystem == "lv.mneroba.TwinDial"'
```

Run `bash test.sh` for simulated monitor changes, transport failures, power requests and installer rollback tests in temporary directories. Run `bash build.sh && bash Install.command --check` to verify the signed archive without installing or launching the app. GitHub Actions runs tests, builds the app and checks the package on macOS without installing it.

## Limitations

This version uses undocumented CoreDisplay, DisplayServices and IOAVService APIs. Availability depends on macOS, the display and the connection. Not notarized. Mirrored displays are skipped. A valid readback is not a measurement of luminance or sound. Tests exercise routing, level validation, media keys, display matching and DDC frames. Hardware checks are separate.

## License

GPL-3.0-or-later. Includes adapted code from [OpenDisplay](https://github.com/aquitaine/OpenDisplay). See NOTICE and LICENSE.
