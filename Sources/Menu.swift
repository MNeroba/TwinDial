import SwiftUI

private struct LevelRow: View {
    let title: String
    let icon: String
    let color: Color
    @Binding var level: Float
    var lower: Float = 0
    var mute: (() -> Void)? = nil
    var muted: Bool? = nil
    private var muteLabel: String {
        if let muted { return muted ? "Unmute" : "Mute" }
        return level == 0 ? "Restore volume" : "Mute"
    }

    var body: some View {
        HStack(spacing: 10) {
            let glyph = Image(systemName: icon).font(.system(size: 14, weight: .medium))
                .foregroundStyle(color).frame(width: 22, height: 24)
            if let mute {
                Button(action: mute) { glyph.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(muteLabel)
                    .help(muteLabel)
            } else { glyph.accessibilityHidden(true) }
            Slider(value: $level, in: lower...1)
                .tint(color).accessibilityLabel(title)
                .accessibilityValue(level.formatted(.percent.precision(.fractionLength(0))))
            Text(level.formatted(.percent.precision(.fractionLength(0))))
                .font(.system(.callout, design: .rounded, weight: .medium))
                .monospacedDigit().frame(width: 52, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }
}

private struct BrightnessRow: View {
    @EnvironmentObject private var hud: LevelHUD
    @ObservedObject var panel: Panel
    @Environment(\.colorScheme) private var scheme
    private var badge: Color {
        guard panel.hdr else { return .secondary }
        return scheme == .dark ? Color(red: 0.77, green: 0.76, blue: 1) : .indigo
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: "display").foregroundStyle(.secondary).frame(width: 22)
                Text(panel.name).font(.callout.weight(.medium)).lineLimit(1).help(panel.name)
                Spacer(minLength: 4)
                Text((panel.hdr && panel.route != .hdr ? "HDR · " : "") + panel.route.rawValue)
                    .font(.system(size: 10, weight: .semibold)).lineLimit(1).fixedSize()
                    .foregroundStyle(badge)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background((panel.hdr ? Color.indigo : Color.secondary).opacity(0.12), in: Capsule())
            }
            if panel.route == .probing {
                ProgressView().progressViewStyle(.linear).frame(height: 24)
                    .accessibilityLabel("Checking brightness")
            } else {
                LevelRow(title: "Brightness, " + panel.name, icon: panel.brightness < 0 ? "moon.fill" : "sun.max.fill", color: panel.brightness < 0 ? .indigo : .orange,
                         level: Binding(get: { panel.brightness }, set: {
                             panel.setLight($0, feedback: hud.begin(.brightness, name: panel.name, display: panel.id))
                         }), lower: panel.floor)
            }
            if !panel.brightnessError.isEmpty {
                Text(panel.brightnessError).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct MonitorVolume: View {
    @EnvironmentObject private var hud: LevelHUD
    @ObservedObject var panel: Panel
    let output: AudioOutput
    let audio: AudioOutputs

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let volume = panel.volume {
                LevelRow(title: "Volume, " + panel.name,
                         icon: volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                         color: .teal, level: Binding(get: { panel.volume ?? 0 }, set: {
                             guard audio.canControl(output) else { return }
                             panel.setSound($0, feedback: hud.begin(.volume, name: panel.name, display: panel.id))
                         }), mute: {
                             guard audio.canControl(output) else { return }
                             panel.mute(feedback: hud.begin(.volume, name: panel.name, display: panel.id))
                         })
            } else if panel.volumeError.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "speaker.slash").frame(width: 22)
                    Text(panel.checkingSound ? "Checking volume…" : "Volume unavailable over DDC/CI")
                        .font(.caption)
                }.foregroundStyle(.secondary).frame(height: 24)
            }
            if !panel.volumeError.isEmpty {
                Text(panel.volumeError).font(.caption).foregroundStyle(.orange)
            }
        }
    }
}

private struct OutputMenu: View {
    @ObservedObject var audio: AudioOutputs
    @State private var settingsUnavailable = false

    var body: some View {
        Menu {
            let devices = audio.devices
            if devices.isEmpty {
                Text("No connected outputs")
            } else {
                Picker("Output", selection: Binding(
                    get: { audio.current?.id },
                    set: { id in
                        if let selected = devices.first(where: { $0.id == id }) {
                            audio.select(selected)
                        }
                    }
                )) {
                    if !devices.contains(where: { $0.id == audio.current?.id }) {
                        Text(audio.current?.name ?? "No active output")
                            .tag(audio.current?.id).disabled(true)
                    }
                    ForEach(devices) { device in
                        Label(audio.label(device), systemImage: device.transport.icon)
                            .tag(Optional(device.id))
                    }
                }
                .pickerStyle(.inline)
                .disabled(audio.pending != nil)
            }
            Divider()
            Button {
                // A media-player route picker controls its player. Sound settings
                // also lists AirPlay receivers not yet connected as Mac outputs.
                let urls = ["x-apple.systempreferences:com.apple.Sound-Settings.extension?output",
                            "x-apple.systempreferences:com.apple.preference.sound?output"]
                settingsUnavailable = !urls.compactMap(URL.init(string:)).contains { NSWorkspace.shared.open($0) }
            } label: {
                Label("AirPlay & Sound Settings…", systemImage: "airplayaudio")
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: audio.current?.transport.icon ?? "speaker.wave.2")
                Text(audio.name).lineLimit(1).truncationMode(.middle)
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel("Audio output")
        .accessibilityValue(audio.name)
        .help("Choose audio output · " + audio.name)
        .alert("Open System Settings → Sound → Output to choose an AirPlay device.",
               isPresented: $settingsUnavailable) { Button("OK") {} }
    }
}

private struct SystemVolume: View {
    @EnvironmentObject private var hud: LevelHUD
    @ObservedObject var audio: AudioOutputs
    let output: AudioOutput
    let level: OutputLevel

    var body: some View {
        let muted = level.muted == true
        LevelRow(title: "System volume, " + output.name,
                 icon: muted || level.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                 color: .teal,
                 level: Binding(get: { level.volume }, set: {
                     audio.setVolume($0, for: output, feedback: hud.systemVolume(output.name, muted: muted))
                 }),
                 mute: level.muted == nil ? nil : {
                     audio.toggleMute(for: output, feedback: hud.systemVolume(output.name, muted: !muted))
                 },
                 muted: level.muted)
    }
}

private struct SoundCard: View {
    @ObservedObject var audio: AudioOutputs
    let panels: [Panel]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("Sound").font(.headline).fixedSize()
                Spacer(minLength: 0)
                OutputMenu(audio: audio)
            }
            Group {
                if let pending = audio.pending {
                    Label("Switching to " + pending.name + "…", systemImage: "clock")
                } else if let output = audio.current {
                    if let index = output.displayIndex(in: panels.map(\.name)) {
                        MonitorVolume(panel: panels[index], output: output, audio: audio)
                            .id(output.id)
                    } else if let level = audio.level {
                        SystemVolume(audio: audio, output: output, level: level).id(output.id)
                    } else {
                        Label("Volume unavailable for this output", systemImage: "speaker.slash")
                    }
                } else {
                    Text("No active audio output")
                }
            }
            .frame(minHeight: 24)
            if let error = audio.error {
                Text(error).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
        .controlCard()
    }
}

private extension View {
    func controlCard() -> some View {
        padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.primary.opacity(0.08)))
    }
}

struct Popover: View {
    @ObservedObject var awake: KeepAwake
    @ObservedObject var controls: Controls
    @ObservedObject var audio: AudioOutputs

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 9) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable().frame(width: 27, height: 27).accessibilityHidden(true)
                Text("TwinDial").font(.system(size: 16, weight: .bold, design: .rounded))
                Spacer()
                Button(action: controls.detect) { Image(systemName: "arrow.clockwise").frame(width: 22, height: 22) }
                    .buttonStyle(.borderless).accessibilityLabel("Refresh displays")
                    .help("Refresh displays and retry DDC/CI")
            }
            SoundCard(audio: audio, panels: controls.panels)
            VStack(alignment: .leading, spacing: 10) {
                Text("Brightness").font(.headline)
                if controls.panels.isEmpty {
                    Label("Connect an external display in extended mode.", systemImage: "display")
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    let rows = VStack(spacing: 9) {
                        ForEach(controls.panels) { panel in
                            if panel.id != controls.panels.first?.id { Divider() }
                            BrightnessRow(panel: panel)
                        }
                    }
                    if controls.panels.count > 2 {
                        ScrollView { rows }.frame(height: 202)
                    } else { rows }
                }
            }
            .controlCard()
            AwakeRow(awake: awake)
                .padding(11)
                .background((awake.active ? Color.orange : Color.secondary).opacity(awake.active ? 0.13 : 0.07),
                            in: RoundedRectangle(cornerRadius: 12))
            if !controls.listening {
                HStack {
                    Text(controls.trusted ? "Media keys disconnected" : "Allow Accessibility for media keys")
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(controls.trusted ? "Retry" : "Enable…", action: controls.request).controlSize(.small)
                }
            }
            Divider()
            HStack(spacing: 9) {
                Toggle("Open at login", isOn: Binding(get: { controls.login }, set: { controls.setLogin($0) }))
                    .toggleStyle(.checkbox).controlSize(.small)
                Spacer()
                if controls.listening {
                    Image(systemName: "keyboard").help("Media keys active · Brightness follows the pointer")
                        .accessibilityLabel("Media keys active")
                }
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.borderless).keyboardShortcut("q")
            }.font(.callout).foregroundStyle(.secondary)
            if !controls.loginError.isEmpty { Text(controls.loginError).font(.caption) }
        }
        .environmentObject(controls.hud)
        .padding(15).frame(width: 364)
        .onChange(of: audio.current?.id) { controls.hud.dismiss() }
        .background(LinearGradient(colors: [.indigo.opacity(0.10), .clear, .teal.opacity(0.045)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}
