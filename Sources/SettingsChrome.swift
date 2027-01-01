import SwiftUI

enum SettingsPane: Int, CaseIterable {
    // Preserve the existing menu and profile shortcuts.
    case general = 0, devices = 4, awake = 5, profiles = 1, automation = 2
    case appearance = 6, updates = 3, diagnostics = 7, routing = 8, activity = 9

    var parent: Self? {
        switch self {
        case .appearance, .updates, .diagnostics: .general
        case .routing: .devices
        case .activity: .awake
        default: nil
        }
    }
    var title: String {
        switch self {
        case .general: L("General")
        case .devices: L("Sound & Displays")
        case .awake: L("Keep Awake")
        case .profiles: L("Profiles")
        case .automation: L("Automation")
        case .appearance: L("Appearance")
        case .updates: L("Updates")
        case .diagnostics: L("Diagnostics")
        case .routing: L("Audio devices")
        case .activity: L("Activity detection")
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .devices: "speaker.wave.2.fill"
        case .awake: "cup.and.saucer.fill"
        case .profiles: "square.stack.3d.up.fill"
        case .automation: "bolt.fill"
        case .appearance: "paintpalette.fill"
        case .updates: "arrow.down.circle.fill"
        case .diagnostics: "stethoscope"
        case .routing: "headphones"
        case .activity: "waveform.path.ecg"
        }
    }
    var tint: Color {
        switch self {
        case .general, .diagnostics: .gray
        case .devices, .routing: .blue
        case .awake, .activity: .orange
        case .profiles, .appearance: .indigo
        case .automation: .purple
        case .updates: .teal
        }
    }
}

struct SettingsBadge: View {
    let symbol: String
    let tint: Color
    var side: CGFloat = 24
    var body: some View {
        Image(systemName: symbol).font(.system(size: side * 0.55, weight: .semibold))
            .symbolRenderingMode(.monochrome).foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(tint.gradient, in: RoundedRectangle(cornerRadius: side * 0.26))
            .overlay(RoundedRectangle(cornerRadius: side * 0.26).strokeBorder(.white.opacity(0.13)))
            .accessibilityHidden(true)
    }
}

struct SettingsLink: View {
    let pane: SettingsPane
    @ObservedObject var desk: Workspace
    var detail = ""
    var body: some View {
        Button { desk.section = pane.rawValue } label: {
            HStack(spacing: 10) {
                SettingsBadge(symbol: pane.symbol, tint: pane.tint, side: 21)
                Text(pane.title)
                Spacer()
                if !detail.isEmpty { Text(detail).foregroundStyle(.secondary).lineLimit(1) }
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
            }.contentShape(Rectangle()).padding(.vertical, 2)
        }.buttonStyle(.plain)
    }
}

struct SettingsSidebar: View {
    @ObservedObject var desk: Workspace
    var pane: SettingsPane
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text("TwinDial").font(.system(size: 16, weight: .semibold))
                    Text(desk.updates.version).font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.horizontal, 6).padding(.top, 6).padding(.bottom, 18)
            ForEach(SettingsPane.allCases.filter { $0.parent == nil }, id: \.rawValue) { item in
                let selected = item == (pane.parent ?? pane)
                Button { desk.section = item.rawValue } label: {
                    HStack(spacing: 9) {
                        SettingsBadge(symbol: item.symbol, tint: item.tint, side: 22)
                        Text(item.title).fontWeight(selected ? .semibold : .regular)
                            .lineLimit(1).minimumScaleFactor(0.88)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 9).frame(height: 37)
                    .background(Color.primary.opacity(selected ? 0.11 : 0), in: RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer()
            Divider().padding(.horizontal, 6)
            Menu {
                Button { desk.section = SettingsPane.diagnostics.rawValue } label: {
                    Label(L("Diagnostics"), systemImage: "stethoscope")
                }
                Divider()
                Button(L("Export JSON")) { desk.exportSettings() }
                Button(L("Import JSON")) { desk.importSettings() }
            } label: {
                Label(L("More"), systemImage: "ellipsis.circle")
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(10)
        }.padding(12).frame(width: 196).background(.regularMaterial)
    }
}
