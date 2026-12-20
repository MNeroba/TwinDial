import SwiftUI

private struct LevelRow: View {
    let title: String
    let icon: String
    let color: Color
    @Binding var level: Float
    var mute: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            let glyph = Image(systemName: icon).font(.system(size: 14, weight: .medium))
                .foregroundStyle(color).frame(width: 22, height: 24)
            if let mute {
                Button(action: mute) { glyph.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(level == 0 ? "Restore volume" : "Mute")
                    .help(level == 0 ? "Restore volume" : "Mute")
            } else { glyph.accessibilityHidden(true) }
            Slider(value: $level, in: 0...1)
                .tint(color).accessibilityLabel(title)
                .accessibilityValue(level.formatted(.percent.precision(.fractionLength(0))))
            Text(level.formatted(.percent.precision(.fractionLength(0))))
                .font(.system(.callout, design: .rounded, weight: .medium))
                .monospacedDigit().frame(width: 43, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }
}

struct PanelView: View {
    @ObservedObject var panel: Panel
    let selected: Bool
    @Environment(\.colorScheme) private var scheme
    private var badge: Color {
        guard panel.hdr else { return .secondary }
        return scheme == .dark ? Color(red: 0.77, green: 0.76, blue: 1) : .indigo
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: "display").foregroundStyle(.secondary).frame(width: 22)
                Text(panel.name).font(.headline).lineLimit(1).help(panel.name)
                Spacer(minLength: 4)
                if selected {
                    Image(systemName: "waveform").foregroundStyle(.teal)
                        .accessibilityLabel("Audio output").help("Current audio output")
                }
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
                LevelRow(title: "Brightness, " + panel.name, icon: "sun.max.fill", color: .orange,
                         level: Binding(get: { panel.brightness }, set: { panel.setLight($0) }))
            }
            if let volume = panel.volume {
                LevelRow(title: "Volume, " + panel.name,
                         icon: volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                         color: .teal, level: Binding(get: { panel.volume ?? 0 }, set: { panel.setSound($0) }),
                         mute: panel.toggleMute)
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "speaker.slash").frame(width: 22)
                    Text(panel.checkingSound ? "Checking volume…" : "Volume unavailable over DDC/CI")
                        .font(.caption)
                }.foregroundStyle(.secondary).frame(height: 24)
            }
            if !panel.error.isEmpty {
                Text(panel.error).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.primary.opacity(0.08)))
    }
}

struct Popover: View {
    @ObservedObject var awake: KeepAwake
    @ObservedObject var controls: Controls

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 9) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable().frame(width: 34, height: 34).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("TwinDial").font(.system(size: 16, weight: .bold, design: .rounded))
                    Label(controls.output, systemImage: "speaker.wave.2")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        .help("Audio output · " + controls.output)
                }
                Spacer()
                Button(action: controls.detect) { Image(systemName: "arrow.clockwise").frame(width: 22, height: 22) }
                    .buttonStyle(.borderless).accessibilityLabel("Refresh displays")
                    .help("Refresh displays and retry DDC/CI")
            }
            if controls.panels.isEmpty {
                Label("Connect an external display in extended mode.", systemImage: "display")
                    .foregroundStyle(.secondary).padding(.vertical, 12)
            }
            let cards = VStack(spacing: 9) {
                ForEach(controls.panels) { panel in
                    PanelView(panel: panel, selected: controls.audioTarget == panel.id)
                }
            }
            if controls.panels.count > 2 {
                ScrollView { cards }.frame(height: 280)
            } else { cards }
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
        .padding(15).frame(width: 364)
        .background(LinearGradient(colors: [.indigo.opacity(0.10), .clear, .teal.opacity(0.045)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}
