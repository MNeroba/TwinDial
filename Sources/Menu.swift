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
        if let muted { return muted ? L("Unmute") : L("Mute") }
        return level == 0 ? L("Restore volume") : L("Mute")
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
    @EnvironmentObject private var desk: Workspace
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
                Text((panel.hdr && panel.route != .hdr ? "HDR · " : "") + L(panel.route.rawValue))
                    .font(.system(size: 10, weight: .semibold)).lineLimit(1).fixedSize()
                    .foregroundStyle(badge)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background((panel.hdr ? Color.indigo : Color.secondary).opacity(0.12), in: Capsule())
                Menu {
                    Toggle(L("Extra Dim"), isOn: desk.extensionBinding(panel)).disabled(panel.route == .dim)
                    Button(L("Reset to 50%")) { panel.setLight(0.5) }
                    Button(L("Refresh displays")) { panel.refresh(rebind: true) }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            if panel.route == .probing {
                ProgressView().progressViewStyle(.linear).frame(height: 24)
                    .accessibilityLabel(L("Checking brightness"))
            } else {
                LevelRow(title: L("Brightness, ") + panel.name, icon: panel.brightness < 0 ? "moon.fill" : "sun.max.fill", color: panel.brightness < 0 ? .indigo : .orange,
                         level: Binding(get: { panel.brightness }, set: {
                             if desk.data.linked {
                                 for other in desk.controls.panels where other !== panel { other.setLight($0) }
                             }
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
                LevelRow(title: L("Volume, ") + panel.name,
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
                    Text(panel.checkingSound ? L("Checking volume…") : L("Volume unavailable over DDC/CI"))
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
                Text(L("No connected outputs"))
            } else {
                Picker(L("Output"), selection: Binding(
                    get: { audio.current?.id },
                    set: { id in
                        if let selected = devices.first(where: { $0.id == id }) {
                            audio.select(selected)
                        }
                    }
                )) {
                    if !devices.contains(where: { $0.id == audio.current?.id }) {
                        Text(audio.current?.name ?? L("No active output"))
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
                Label(L("AirPlay & Sound Settings…"), systemImage: "airplayaudio")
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
        .accessibilityLabel(L("Audio output"))
        .accessibilityValue(audio.name)
        .help(L("Choose audio output · ") + audio.name)
        .alert(L("Open System Settings → Sound → Output to choose an AirPlay device."),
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
        LevelRow(title: L("System volume, ") + output.name,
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
    @ObservedObject var desk: Workspace

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(L("Sound")).font(.headline).fixedSize()
                Spacer(minLength: 0)
                OutputMenu(audio: audio)
            }
            Group {
                if let pending = audio.pending {
                    Label(L("Switching to ") + pending.name + "…", systemImage: "clock")
                } else if let output = audio.current {
                    if let index = output.displayIndex(in: panels.map(\.name)) {
                        MonitorVolume(panel: panels[index], output: output, audio: audio)
                            .id(output.id)
                    } else if let level = audio.level {
                        SystemVolume(audio: audio, output: output, level: level).id(output.id)
                    } else {
                        Label(L("Volume unavailable for this output"), systemImage: "speaker.slash")
                    }
                } else {
                    Text(L("No active audio output"))
                }
            }
            .frame(minHeight: 24)
            if desk.data.showBattery && !desk.battery.isEmpty {
                Label(desk.battery, systemImage: "battery.75percent").font(.caption).foregroundStyle(.secondary)
            }
            if desk.data.showMic {
                MicrophoneRow(desk: desk)
            }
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

private struct MicrophoneRow: View {
    @ObservedObject var desk: Workspace
    var body: some View {
        VStack(spacing: 6) {
            Divider()
            HStack {
                Button { desk.expanded.toggle(); desk.refreshInputs() } label: {
                    Label(L("Microphone"), systemImage: desk.expanded ? "chevron.down" : "chevron.right")
                }.buttonStyle(.plain)
                Spacer()
                if let mic = desk.input {
                    Text(mic.name).lineLimit(1).truncationMode(.middle)
                    if let muted = desk.micMuted {
                        Button { desk.setMic(mic, !muted) } label: {
                            Image(systemName: muted ? "mic.slash.fill" : "mic.fill")
                                .foregroundStyle(muted ? Color.orange : Color.teal)
                        }.buttonStyle(.plain).help(muted ? L("Unmute") : L("Mute"))
                    }
                }
            }.font(.callout).foregroundStyle(.secondary)
            if desk.expanded {
                Picker(L("Microphone"), selection: Binding(get: { desk.input?.id }, set: { id in
                    if let mic = desk.inputs.first(where: { $0.id == id }) { desk.selectMic(mic) }
                })) {
                    if desk.input == nil { Text(L("None")).tag(AudioOutput.ID?.none) }
                    ForEach(desk.inputs) { Text($0.name).tag(Optional($0.id)) }
                }.labelsHidden()
            }
        }
    }
}

private struct WorkspaceBar: View {
    @ObservedObject var desk: Workspace
    @ObservedObject var updates: Updater
    var body: some View {
        HStack(spacing: 6) {
            if desk.data.profiles.isEmpty {
                Button { desk.section = 1; desk.settings() } label: { Label(L("Set up profiles"), systemImage: "square.stack.3d.up") }
                    .buttonStyle(.borderless)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(desk.data.profiles) { p in
                            Button { desk.apply(p) } label: {
                                Text(p.name).lineLimit(1).padding(.horizontal, 10).padding(.vertical, 5)
                                    .background((desk.last == p.id ? Color.accentColor : Color.secondary)
                                        .opacity(desk.last == p.id ? 0.26 : 0.11), in: Capsule())
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(height: 28)
            }
            Spacer(minLength: 0)
            if updates.available != nil {
                Button { desk.section = 3; desk.settings() } label: { Image(systemName: "arrow.down.circle.fill") }
                    .help(updates.status).buttonStyle(.borderless)
            }
        }.font(.callout)
        if !desk.message.isEmpty {
            HStack {
                Text(desk.message).font(.caption).foregroundStyle(.orange)
                Spacer()
                Button { desk.message = "" } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
            }
        }
    }
}

struct Popover: View {
    @ObservedObject var awake: KeepAwake
    @ObservedObject var controls: Controls
    @ObservedObject var desk: Workspace
    @ObservedObject var audio: AudioOutputs

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 9) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable().frame(width: 27, height: 27).accessibilityHidden(true)
                Text("TwinDial").font(.system(size: 16, weight: .bold, design: .rounded))
                Spacer()
                Button(action: controls.detect) { Image(systemName: "arrow.clockwise").frame(width: 22, height: 22) }
                    .buttonStyle(.borderless).accessibilityLabel(L("Refresh displays"))
                    .help(L("Refresh displays and retry DDC/CI"))
            }
            WorkspaceBar(desk: desk, updates: desk.updates)
            if desk.data.showSound { SoundCard(audio: audio, panels: controls.panels, desk: desk) }
            if desk.data.showDisplays {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(L("Brightness")).font(.headline)
                        Spacer()
                        if controls.panels.count > 1 {
                            Button { desk.data.linked.toggle() } label: {
                                Image(systemName: desk.data.linked ? "link.circle.fill" : "link")
                                    .foregroundStyle(desk.data.linked ? Color.accentColor : Color.secondary)
                            }.buttonStyle(.plain).help(L("Link brightness"))
                        }
                    }
                    if controls.panels.isEmpty {
                        Label(L("Connect an external display in extended mode."), systemImage: "display")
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
            }
            if desk.data.showAwake {
                AwakeRow(awake: awake)
                    .padding(11)
                    .background((awake.active ? Color.orange : Color.secondary).opacity(awake.active ? 0.13 : 0.07),
                                in: RoundedRectangle(cornerRadius: 12))
            }
            if !controls.listening {
                HStack {
                    Text(controls.trusted ? L("Media keys disconnected") : L("Allow Accessibility for media keys"))
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(controls.trusted ? L("Retry") : L("Enable…"), action: controls.request).controlSize(.small)
                }
            }
            Divider()
            HStack(spacing: 9) {
                Toggle(L("Open at login"), isOn: Binding(get: { controls.login }, set: { controls.setLogin($0) }))
                    .toggleStyle(.checkbox).controlSize(.small)
                Spacer()
                if controls.listening {
                    Image(systemName: "keyboard").help(L("Media keys active · Brightness follows the pointer"))
                        .accessibilityLabel(L("Media keys active"))
                }
                Button(action: desk.settings) { Image(systemName: "gearshape") }
                    .buttonStyle(.plain).help(L("Settings"))
                Button(L("Quit")) { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.borderless).keyboardShortcut("q")
            }.font(.callout).foregroundStyle(.secondary)
            if !controls.loginError.isEmpty { Text(controls.loginError).font(.caption) }
        }
        .id(desk.language)
        .environmentObject(controls.hud)
        .environmentObject(desk)
        .padding(15).frame(width: 390)
        .onChange(of: audio.current?.id) { controls.hud.dismiss() }
        .background(LinearGradient(colors: [.indigo.opacity(0.10), .clear, .teal.opacity(0.045)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}
