import SwiftUI

private struct ScrollControl: NSViewRepresentable {
    let move: (Float) -> Void

    final class Wheel: NSView {
        var move: ((Float) -> Void)?
        private var remainder: CGFloat = 0
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard NSApp.currentEvent?.type == .scrollWheel else { return nil }
            return super.hitTest(point)
        }
        override func scrollWheel(with event: NSEvent) {
            guard event.momentumPhase.isEmpty else { return }
            if event.phase == .began { remainder = 0 }
            let delta = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
                ? event.scrollingDeltaY : event.scrollingDeltaX
            remainder += event.hasPreciseScrollingDeltas ? delta / 8 : delta
            let steps = remainder.rounded(.towardZero)
            remainder -= steps
            if steps != 0 { move?(Float(max(-5, min(5, steps))) * (event.modifierFlags.contains(.option) ? 0.01 : 0.02)) }
        }
    }

    func makeNSView(context: Context) -> Wheel { Wheel() }
    func updateNSView(_ view: Wheel, context: Context) { view.move = move }
}

private struct EditablePercent: View {
    @Binding var level: Float
    let lower: Float
    @State private var editing = false
    @State private var invalid = false
    @State private var text = ""
    @FocusState private var focus: Bool

    var body: some View {
        Group {
            if editing {
                TextField("%", text: $text)
                    .focused($focus).multilineTextAlignment(.trailing)
                    .onAppear { focus = true }
                    .onSubmit {
                        if let value = Int(text.trimmingCharacters(in: .whitespaces)),
                           Int((lower * 100).rounded())...100 ~= value {
                            level = Float(value) / 100
                            editing = false
                        } else { invalid = true; NSSound.beep() }
                    }
                    .onChange(of: text) { invalid = false }
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(invalid ? Color.orange : Color.clear))
                    .help("\(Int((lower * 100).rounded()))…100%")
                    .onExitCommand { editing = false }
                    .onChange(of: focus) { if !focus { editing = false } }
            } else {
                Text(level.formatted(.percent.precision(.fractionLength(0))))
                    .contentShape(Rectangle()).help(L("Double-click to edit"))
                    .onTapGesture(count: 2) {
                        text = String(Int((level * 100).rounded()))
                        editing = true
                    }
            }
        }
        .font(.system(.callout, design: .rounded, weight: .medium))
        .monospacedDigit().frame(width: 52, alignment: .trailing)
    }
}

private struct FoldingButton: View {
    @ObservedObject var desk: Workspace
    let name: String
    var body: some View {
        let closed = desk.data.preferences.collapsed.contains(name)
        Button {
            if closed { desk.data.preferences.collapsed.remove(name) }
            else { desk.data.preferences.collapsed.insert(name) }
        } label: {
            Image(systemName: closed ? "chevron.right" : "chevron.down")
                .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: 15, height: 20).contentShape(Rectangle())
        }.buttonStyle(.plain).help(closed ? L("Expand") : L("Collapse"))
    }
}

private struct MeterRow: View {
    @ObservedObject var meter: MicMeter
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button(action: meter.toggle) {
                    Image(systemName: meter.listening ? "stop.circle.fill" : "waveform.circle")
                        .foregroundStyle(meter.listening ? Color.orange : Color.secondary)
                    Text(meter.listening ? L("Stop meter") : L("Input meter")).font(.caption)
                }.buttonStyle(.plain)
                if meter.listening {
                    ProgressView(value: meter.level).tint(meter.level > 0.92 ? .orange : .teal)
                        .accessibilityLabel(L("Input meter"))
                }
            }
            if !meter.error.isEmpty { Text(meter.error).font(.caption).foregroundStyle(.orange) }
        }.onDisappear { meter.stop() }
    }
}


private struct LevelRow: View {
    @EnvironmentObject private var desk: Workspace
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
                .overlay {
                    if desk.data.preferences.wheel != false && !(desk.controls.panels.count > 2 && color != .teal) {
                        ScrollControl { level = min(1, max(lower, level + $0)) }
                    }
                }
            EditablePercent(level: $level, lower: lower)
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
                if !desk.data.preferences.compact {
                    Text((panel.hdr && panel.route != .hdr ? "HDR · " : "") + L(panel.route.rawValue))
                        .font(.system(size: 10, weight: .semibold)).lineLimit(1).fixedSize()
                        .foregroundStyle(badge)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background((panel.hdr ? Color.indigo : Color.secondary).opacity(0.12), in: Capsule())
                }
                Menu {
                    Toggle(L("Extra Dim"), isOn: desk.extensionBinding(panel)).disabled(panel.route == .dim)
                    Button(L("Reset to 50%")) { desk.touchLight(panel); panel.setLight(0.5) }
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
                             desk.touchLight(panel)
                             if desk.data.linked {
                                 let delta = $0 - panel.brightness
                                 for other in desk.controls.panels where other !== panel && other.route != .probing {
                                     desk.touchLight(other)
                                     other.setLight(desk.data.preferences.absoluteLink == true ? $0 : other.brightness + delta)
                                 }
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
    @EnvironmentObject private var desk: Workspace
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
                             desk.touchSound()
                             panel.setSound($0, feedback: hud.begin(.volume, name: panel.name, display: panel.id))
                         }), mute: {
                             guard audio.canControl(output) else { return }
                             desk.touchSound()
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

private struct AudioDeviceMenu: View {
    enum Direction { case input, output }
    let direction: Direction
    let devices: [AudioOutput]
    let current: AudioOutput?
    var switching = false
    let select: (AudioOutput) -> Void
    @State private var settingsUnavailable = false

    private var title: String {
        direction == .input ? L("Microphone") : L("Audio output")
    }

    private var name: String {
        current?.menuName(in: devices) ?? (direction == .input ? L("None") : L("Choose audio output"))
    }

    var body: some View {
        Menu {
            if devices.isEmpty {
                Text(direction == .input ? L("Microphone unavailable") : L("No connected outputs"))
            } else {
                Picker(title, selection: Binding(
                    get: { current?.id },
                    set: { id in
                        guard id != current?.id, let device = devices.first(where: { $0.id == id }) else { return }
                        select(device)
                    }
                )) {
                    if !devices.contains(where: { $0.id == current?.id }) {
                        Text(current?.name ?? (direction == .input ? L("None") : L("No active output")))
                            .tag(current?.id).disabled(true)
                    }
                    ForEach(devices) { device in
                        Label(device.menuName(in: devices), systemImage: device.transport.icon)
                            .tag(Optional(device.id))
                    }
                }
                .pickerStyle(.inline)
                .disabled(switching)
            }
            if direction == .output {
                Divider()
                Button {
                    let urls = ["x-apple.systempreferences:com.apple.Sound-Settings.extension?output",
                                "x-apple.systempreferences:com.apple.preference.sound?output"]
                    settingsUnavailable = !urls.compactMap(URL.init(string:)).contains { NSWorkspace.shared.open($0) }
                } label: {
                    Label(L("AirPlay & Sound Settings…"), systemImage: "airplayaudio")
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: current?.transport.icon ?? (direction == .input ? "mic" : "speaker.wave.2"))
                Text(name).lineLimit(1).truncationMode(.middle)
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel(title)
        .accessibilityValue(name)
        .help(title + " · " + name)
        .alert(L("Open System Settings → Sound → Output to choose an AirPlay device."),
               isPresented: $settingsUnavailable) { Button("OK") {} }
    }
}

private struct SystemVolume: View {
    @EnvironmentObject private var desk: Workspace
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
                     desk.touchSound()
                     audio.setVolume($0, for: output, feedback: hud.systemVolume(output.name, muted: muted))
                 }),
                 mute: level.muted == nil ? nil : {
                     desk.touchSound()
                     audio.toggleMute(for: output, feedback: hud.systemVolume(output.name, muted: !muted))
                 },
                 muted: level.muted)
    }
}

private struct SoundCard: View {
    @State private var details = false
    private var charge: Int { desk.battery.split(separator: "%").compactMap { Int($0.filter(\.isNumber)) }.min() ?? 100 }
    private var powerIcon: String {
        if charge <= 10 { return "battery.0percent" }
        if charge <= 25 { return "battery.25percent" }
        if charge <= 50 { return "battery.50percent" }
        return charge <= 75 ? "battery.75percent" : "battery.100percent"
    }
    @ObservedObject var audio: AudioOutputs
    let panels: [Panel]
    @ObservedObject var desk: Workspace

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                FoldingButton(desk: desk, name: "Sound")
                Text(L("Sound")).font(.headline).fixedSize()
                Spacer(minLength: 0)
                AudioDeviceMenu(direction: .output, devices: audio.devices, current: audio.current,
                                switching: false, select: { desk.chooseOutput($0) })
                if desk.data.preferences.collapsed.contains("Sound") {
                    if let level = audio.level {
                        Text(level.muted == true ? L("Muted") : level.volume.formatted(.percent.precision(.fractionLength(0))))
                            .font(.caption).monospacedDigit()
                    }
                    if desk.micMuted == true { Image(systemName: "mic.slash.fill").foregroundStyle(.orange) }
                }
            }
            if !desk.data.preferences.collapsed.contains("Sound") {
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
                if desk.data.showBattery && !desk.battery.isEmpty && (!desk.data.preferences.compact || charge <= desk.data.preferences.lowCharge) {
                    Label(desk.battery, systemImage: powerIcon).font(.caption)
                        .foregroundStyle(charge <= 10 ? Color.red : (charge <= 20 ? Color.orange : Color.secondary))
                }
                if desk.data.showMic {
                    MicrophoneRow(details: $details, desk: desk)
                    if details && desk.input != nil {
                        if let mic = desk.input, desk.gain != nil {
                            LevelRow(title: L("Input gain"), icon: "mic", color: .teal,
                                     level: Binding(get: { desk.gain ?? 0 }, set: { desk.setGain($0, for: mic) }))
                        }
                        MeterRow(meter: desk.meter)
                    }
                }
            }
            if let error = audio.error {
                Text(error).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
        .controlCard(compact: desk.data.preferences.compact)
    }
}

private extension View {
    func controlCard(compact: Bool) -> some View {
        padding(compact ? 7 : 12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.primary.opacity(0.08)))
    }
}

private struct MicrophoneRow: View {
    @Binding var details: Bool
    @ObservedObject var desk: Workspace

    var body: some View {
        Divider()
        HStack(spacing: 10) {
            Button { details.toggle() } label: {
                Image(systemName: details ? "chevron.down" : "chevron.right").font(.caption).frame(width: 15, height: 20)
            }.buttonStyle(.plain).help(L("Input gain") + " · " + L("Input meter"))
            Text(L("Microphone")).font(.headline).fixedSize()
            if let mic = desk.input, let muted = desk.micMuted {
                let action = muted ? L("Unmute microphone") : L("Mute microphone")
                Button { desk.setMic(mic, !muted) } label: {
                    Image(systemName: muted ? "mic.slash.fill" : "mic.fill")
                        .foregroundStyle(muted ? Color.orange : Color.teal)
                        .frame(width: 20, height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(action)
                .help(action)
            }
            Spacer(minLength: 0)
            AudioDeviceMenu(direction: .input, devices: desk.inputs, current: desk.input) { mic in
                desk.selectMic(mic)
            }
        }
    }
}

private struct WorkspaceBar: View {
    @ObservedObject var desk: Workspace
    @ObservedObject var updates: Updater
    private var visible: [DeskProfile] {
        let all = desk.data.profiles, favorites = all.filter { $0.favorite == true }
        return Array((favorites.isEmpty ? all : favorites).prefix(3))
    }
    var body: some View {
        if !desk.data.profiles.isEmpty || desk.data.preferences.hideSetup != true || updates.available != nil {
        HStack(spacing: 6) {
            if desk.data.profiles.isEmpty && desk.data.preferences.hideSetup != true {
                Button { desk.section = 1; desk.settings() } label: { Label(L("Set up profiles"), systemImage: "square.stack.3d.up") }
                    .buttonStyle(.borderless)
                Button { desk.data.preferences.hideSetup = true } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).help(L("Hide"))
            } else if !desk.data.profiles.isEmpty {
                ForEach(visible) { p in
                    Button { desk.apply(p) } label: {
                        HStack(spacing: 4) {
                            if desk.last == p.id {
                                Image(systemName: desk.profileIcon)
                            } else if let icon = p.symbol { Image(systemName: icon).foregroundStyle(p.color) }
                            Text(p.name).lineLimit(1).truncationMode(.tail)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(p.color.opacity(desk.last == p.id ? 0.26 : 0.10), in: Capsule())
                    }.buttonStyle(.plain).help(desk.description(of: p))
                    .contextMenu { ProfileActions(desk: desk, profile: p) }
                }
                Menu {
                    ForEach(desk.data.profiles) { p in Button(p.name) { desk.apply(p) } }
                    Divider()
                    Button(L("Profiles")) { desk.section = 1; desk.settings() }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            Spacer(minLength: 0)
            if updates.available != nil {
                Button { desk.section = 3; desk.settings() } label: { Image(systemName: "arrow.down.circle.fill") }
                    .help(updates.status).buttonStyle(.borderless)
            }
        }.font(.callout)
        }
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
        let options = desk.data.preferences
        VStack(alignment: .leading, spacing: options.compact ? 6 : 11) {
            HStack(spacing: 9) {
                if !options.compact {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable().frame(width: 27, height: 27).accessibilityHidden(true)
                }
                Text("TwinDial").font(.system(size: 16, weight: .bold, design: .rounded))
                Spacer()
                Button { desk.data.preferences.compact.toggle() } label: {
                    Image(systemName: options.compact ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                }.buttonStyle(.borderless).help(L("Compact mode"))
                Button { desk.pinned.toggle() } label: {
                    Image(systemName: desk.pinned ? "pin.fill" : "pin")
                }.buttonStyle(.borderless).help(desk.pinned ? L("Unpin panel") : L("Pin panel"))
                Button(action: desk.settings) { Image(systemName: "gearshape") }
                    .buttonStyle(.borderless).help(L("Settings"))
                Button(action: controls.detect) { RefreshGlyph(controls: controls) }
                    .buttonStyle(.borderless).accessibilityLabel(L("Refresh displays"))
                    .help(L("Refresh displays and retry DDC/CI"))
            }
            if desk.welcome {
                WelcomeCard(desk: desk, controls: controls)
            }
            WorkspaceBar(desk: desk, updates: desk.updates)
            ForEach(options.order, id: \.self) { name in
                switch name {
                case "Sound":
                    if desk.data.showSound { SoundCard(audio: audio, panels: controls.panels, desk: desk) }
                case "Brightness": displays
                default: session
                }
            }
            if !controls.listening && !desk.welcome {
                HStack {
                    Text(controls.trusted ? L("Media keys disconnected") : L("Allow Accessibility for media keys"))
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(controls.trusted ? L("Retry") : L("Enable…"), action: controls.request).controlSize(.small)
                }
            }
            if !controls.loginError.isEmpty { Text(controls.loginError).font(.caption) }
        }
        .id(desk.language)
        .environmentObject(controls.hud)
        .environmentObject(desk)
        .padding(options.compact ? 9 : 15).frame(width: 390)
        .onChange(of: audio.current?.id) { controls.hud.dismiss() }
        .background(LinearGradient(colors: [.indigo.opacity(0.10), .clear, .teal.opacity(0.045)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    @ViewBuilder private var displays: some View {
        if desk.data.showDisplays {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    FoldingButton(desk: desk, name: "Brightness")
                    Text(L("Brightness")).font(.headline)
                    Spacer()
                    if controls.panels.count > 1 {
                        Button { desk.data.linked.toggle() } label: {
                            Image(systemName: desk.data.linked ? "link.circle.fill" : "link")
                                .foregroundStyle(desk.data.linked ? Color.accentColor : Color.secondary)
                        }.buttonStyle(.plain).help(L("Link brightness"))
                    }
                }
                if desk.data.preferences.collapsed.contains("Brightness") {
                    HStack {
                        ForEach(controls.panels.prefix(3)) { panel in MiniBrightness(panel: panel) }
                    }.frame(maxWidth: .infinity, alignment: .trailing)
                } else {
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
            }
            .controlCard(compact: desk.data.preferences.compact)
        }
    }

    @ViewBuilder private var session: some View {
        if desk.data.showAwake {
            HStack(spacing: 6) {
                FoldingButton(desk: desk, name: "Keep Awake")
                if desk.data.preferences.collapsed.contains("Keep Awake") {
                    Label(L("Keep Awake"), systemImage: "cup.and.saucer").font(.headline)
                    Spacer()
                    if awake.active {
                        Image(systemName: awake.mode.icon).help(L(awake.mode.rawValue))
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            Text(awake.limit == .none ? awake.remaining : awake.limit.title)
                                .lineLimit(1).font(.caption).monospacedDigit()
                        }
                    }
                    Toggle(L("Keep Awake"), isOn: Binding(get: { awake.active }, set: {
                        if $0 != awake.active { awake.toggle() }
                    })).labelsHidden().toggleStyle(.switch).controlSize(.small)
                } else {
                    AwakeRow(awake: awake)
                }
            }
            .padding(desk.data.preferences.compact ? 7 : 11)
            .background((awake.active ? Color.orange : Color.secondary).opacity(awake.active ? 0.13 : 0.07),
                        in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

private struct MiniBrightness: View {
    @ObservedObject var panel: Panel
    var body: some View {
        Text(panel.route == .probing ? "…" : panel.brightness.formatted(.percent.precision(.fractionLength(0))))
            .font(.caption).monospacedDigit().help(panel.name)
    }
}

private struct RefreshGlyph: View {
    @ObservedObject var controls: Controls
    var body: some View {
        Group {
            if controls.refreshing { ProgressView().controlSize(.small) }
            else { Image(systemName: "arrow.clockwise") }
        }.frame(width: 22, height: 22)
    }
}
