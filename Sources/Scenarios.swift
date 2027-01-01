import SwiftUI

enum Scenario: String, CaseIterable {
    case evening, headphones, desk, video, custom

    var title: String {
        switch self {
        case .evening: L("Evening")
        case .headphones: L("Headphones")
        case .desk: L("Workstation")
        case .video: L("Video player")
        case .custom: L("Custom rule")
        }
    }

    var description: String {
        switch self {
        case .evening: L("Set display brightness on a schedule")
        case .headphones: L("Switch sound when headphones connect")
        case .desk: L("Apply a profile when a display connects")
        case .video: L("Keep displays awake while an app is open")
        case .custom: L("Combine conditions and choose a profile")
        }
    }

    var icon: String {
        switch self {
        case .evening: "moon.fill"
        case .headphones: "headphones"
        case .desk: "display"
        case .video: "play.rectangle.fill"
        case .custom: "slider.horizontal.3"
        }
    }
    var colorName: String {
        switch self {
        case .evening: "indigo"
        case .headphones: "blue"
        case .desk: "purple"
        case .video: "orange"
        case .custom: "system"
        }
    }
    var tint: Color { DeskProfile.colors.first { $0.0 == colorName }?.1 ?? .accentColor }

    var trigger: DeskRule.Trigger {
        switch self {
        case .evening: .window
        case .headphones: .connected
        case .desk: .attached
        case .video: .running
        default: .time
        }
    }

    func makeProfile(name: String, target: String, levels: [String: Float], volume: Float?) -> DeskProfile {
        var p = DeskProfile(name: name, symbol: icon, tint: colorName, leaveAwake: true)
        switch self {
        case .evening, .desk: p.lights = levels
        case .headphones: p.output = target; p.volume = volume
        case .video: p.leaveAwake = false; p.awake = .display
        default: break
        }
        return p
    }
}

struct ScenarioPicker: View {
    @ObservedObject var desk: Workspace
    @ObservedObject var controls: Controls
    @ObservedObject var audio: AudioOutputs
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Scenario?
    @State private var custom: DeskRule?
    @State private var proposed: DeskProfile?

    var body: some View {
        if let custom {
            RuleEditor(desk: desk, audio: audio, controls: controls, rule: custom, proposed: proposed)
        } else if let selected {
            QuickScenario(desk: desk, controls: controls, audio: audio, kind: selected, back: { self.selected = nil })
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Text(L("Add scenario")).font(.title2.bold())
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(Scenario.allCases.filter { $0 != .custom }, id: \.self) { kind in
                        Button { open(kind) } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                HStack(spacing: 9) {
                                    SettingsBadge(symbol: kind.icon, tint: kind.tint, side: 26)
                                    Text(kind.title).font(.headline).lineLimit(2)
                                }
                                Text(kind.description).foregroundStyle(.secondary).font(.callout)
                                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            }.padding(12).frame(maxWidth: .infinity, minHeight: 94, alignment: .topLeading)
                                .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                HStack {
                    Button { open(.custom) } label: {
                        Label(Scenario.custom.title, systemImage: Scenario.custom.icon)
                    }.help(Scenario.custom.description)
                    Spacer()
                    Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }.padding(22).frame(width: 520)
                .background(Color(nsColor: .windowBackgroundColor))
        }
    }

    private func open(_ item: Scenario) {
        if item == .custom {
            let profile = desk.data.profiles.first ?? desk.newProfile()
            if desk.data.profiles.isEmpty { proposed = profile }
            custom = DeskRule(profile: profile.id, automaticPriority: true)
        } else { selected = item }
    }
}

struct QuickScenario: View {
    @ObservedObject var desk: Workspace
    @ObservedObject var controls: Controls
    @ObservedObject var audio: AudioOutputs
    let kind: Scenario
    let back: () -> Void
    @State private var target = ""
    @State private var profileID: UUID?
    @State private var start = 20 * 60
    @State private var end = 7 * 60
    @State private var brightness = 25.0
    @State private var limitVolume = false
    @State private var volume = 30.0
    @State private var proposedName = ""
    @State private var restore = true
    @State private var apps: [String: String] = [:]
    @Environment(\.dismiss) private var dismiss

    private var panels: [Panel] { controls.panels.filter { $0.route != .probing } }
    private var choices: [(String, String)] {
        switch kind {
        case .headphones:
            return audio.devices.filter { [.bluetooth, .headphones, .usb].contains($0.transport) }
                .map { ($0.id.uid, audio.label($0)) }
        case .desk: return panels.map { ($0.deskKey, $0.name) }
        case .video: return apps.map { ($0.key, $0.value) }.sorted { $0.1 < $1.1 }
        default: return []
        }
    }

    private var valid: Bool {
        if let profileID {
            guard desk.data.profiles.contains(where: { $0.id == profileID }) else { return false }
        } else if proposedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        if kind == .evening { return start != end && (profileID != nil || !panels.isEmpty) }
        return choices.contains(where: { $0.0 == target })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button(action: back) { Image(systemName: "chevron.left") }
                    .buttonStyle(.borderless).accessibilityLabel(L("Back"))
                SettingsBadge(symbol: kind.icon, tint: kind.tint)
                Text(kind.title).font(.title2.bold())
                Spacer()
            }.padding([.top, .horizontal], 20)
            Form {
                Section {
                    if kind == .evening {
                        DatePicker(L("From"), selection: ConditionEditor.clock($start), displayedComponents: .hourAndMinute)
                        DatePicker(L("Until"), selection: ConditionEditor.clock($end), displayedComponents: .hourAndMinute)
                        if start == end { Text(L("Choose different times")).foregroundStyle(.orange) }
                    } else {
                        Picker(L(kind.trigger.rawValue), selection: $target) {
                            Text(L("Select…")).tag("")
                            ForEach(choices, id: \.0) { item in Text(item.1).tag(item.0) }
                        }
                        if choices.isEmpty || kind == .video {
                            HStack {
                                Text(L(kind == .video ? "Open the player, then refresh the list." : "Connect the device to this Mac."))
                                    .font(.callout).foregroundStyle(.secondary)
                                Spacer()
                                Button(L("Refresh")) { refresh() }
                            }
                        }
                    }
                }
                Section {
                    Picker(L("Profile"), selection: $profileID) {
                        Text(L("New profile")).tag(UUID?.none)
                        ForEach(desk.data.profiles) { p in Text(p.name).tag(Optional(p.id)) }
                    }
                    if profileID == nil {
                        TextField(L("Name"), text: $proposedName)
                        action
                    }
                    Toggle(L("Restore when conditions end"), isOn: $restore)
                }
            }.formStyle(.grouped)
            HStack {
                Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(L("Save"), action: save).keyboardShortcut(.defaultAction).disabled(!valid)
            }.padding([.horizontal, .bottom], 18)
        }.frame(width: 510, height: 445)
        .onAppear {
            var name = kind.title
            var number = 1
            while desk.data.profiles.contains(where: { $0.name == name }) {
                number += 1
                name = kind.title + " \(number)"
            }
            proposedName = name
            if kind == .desk { profileID = desk.data.profiles.first?.id }
            if kind == .video { refresh() }
            if choices.count == 1 { target = choices[0].0 }
        }
        .onChange(of: choices.map { $0.0 }) {
            if !choices.contains(where: { $0.0 == target }) { target = "" }
        }
    }

    @ViewBuilder private var action: some View {
        switch kind {
        case .evening:
            if panels.isEmpty { Text(L("Connect the device to this Mac.")).foregroundStyle(.orange) }
            else {
                Slider(value: $brightness, in: 0...100, step: 5) { Text(L("Brightness") + " · \(Int(brightness))%") }
                Text(panels.map(\.name).joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
            }
        case .headphones:
            Toggle(L("Set volume"), isOn: $limitVolume)
            if limitVolume {
                Slider(value: $volume, in: 0...100, step: 5) { Text(L("Volume") + " · \(Int(volume))%") }
            }
        case .desk: Text(L("Save the current brightness of connected displays.")).foregroundStyle(.secondary)
        case .video: Label(L("Keep displays awake while an app is open"), systemImage: "cup.and.saucer").foregroundStyle(.secondary)
        default: EmptyView()
        }
    }

    private func refresh() {
        if kind == .video {
            var next: [String: String] = [:]
            for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
                if let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier {
                    next[id] = app.localizedName ?? id
                }
            }
            apps = next
        } else if kind == .headphones { audio.refresh() }
        else { controls.detect() }
    }

    private func save() {
        guard valid else { return }
        var data = desk.data
        var levels: [String: Float] = [:]
        for panel in panels { levels[panel.deskKey] = kind == .evening ? Float(brightness / 100) : panel.brightness }
        let profile = kind.makeProfile(name: proposedName.trimmingCharacters(in: .whitespacesAndNewlines),
                                       target: target, levels: levels, volume: limitVolume ? Float(volume / 100) : nil)
        if profileID == nil { data.profiles.append(profile) }
        let label = choices.first(where: { $0.0 == target })?.1 ?? ""
        let item = DeskRule(profile: profileID ?? profile.id, trigger: kind.trigger, minute: start, value: target,
                            label: label, restore: restore, endMinute: end, automaticPriority: true)
        data.rules.append(item)
        desk.data = data
        desk.flush()
        dismiss()
    }
}
