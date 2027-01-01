import SwiftUI
import UniformTypeIdentifiers

extension Workspace {
    var profileIcon: String {
        if switchingProfile { return "hourglass" }
        if partial { return "exclamationmark.triangle.fill" }
        if modified { return "circle.fill" }
        if activeRule != nil && data.rules.first(where: { $0.id == activeRule })?.profile == last { return "bolt.fill" }
        return "checkmark"
    }
    func description(of p: DeskProfile) -> String {
        var lines = [p.name]
        for panel in controls.panels {
            if let value = p.lights[panel.deskKey] { lines.append(panel.name + " · \(Int((100 * value).rounded()))%") }
        }
        if !p.output.isEmpty {
            lines.append(audio.devices.first { $0.id.uid == p.output }?.name ?? L("Disconnected"))
        }
        if let v = p.volume { lines.append(L("Volume") + " · \(Int((100 * v).rounded()))%") }
        if !p.input.isEmpty {
            lines.append(inputs.first { $0.id.uid == p.input }?.name ?? L("Disconnected"))
        }
        if let muted = p.micMuted { lines.append(muted ? L("Mute microphone") : L("Unmute microphone")) }
        if p.changesAwake { lines.append(L("Keep Awake") + " · " + L(p.awake?.rawValue ?? "Off")) }
        return lines.joined(separator: "\n")
    }

    func newProfile() -> DeskProfile {
        var profile = capture()
        profile.leaveAwake = true
        return profile
    }

    func exportSettings() {
        let picker = NSSavePanel()
        picker.allowedContentTypes = [.json]
        picker.nameFieldStringValue = "TwinDial.json"
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(data).write(to: url, options: .atomic)
        } catch { message = error.localizedDescription }
    }

    func importSettings() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.json]
        picker.allowsMultipleSelection = false
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
            guard size <= 4_194_304 else { throw CocoaError(.fileReadTooLarge) }
            var new = try DeskStore.decode(Data(contentsOf: url))
            let alert = NSAlert()
            alert.messageText = L("Replace settings and pause automation?")
            alert.informativeText = "\(L("Profiles")) · \(new.profiles.count)\n\(L("Rules")) · \(new.rules.count)"
            alert.addButton(withTitle: L("Import"))
            alert.addButton(withTitle: L("Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            new.automation = false
            new.preferences.dimming.enabled = false
            new.automaticInstall = data.automaticInstall
            new.automaticChecks = data.automaticChecks
            for i in new.profiles.indices { new.profiles[i].allowUnmute = false }
            flush()
            data = new
            flush()
            last = nil
            message = L("Imported. Review rules before enabling automation.")
        } catch { message = L("Invalid settings file") }
    }
}

struct ProfileActions: View {
    @ObservedObject var desk: Workspace
    let profile: DeskProfile
    var body: some View {
        Button(L("Apply")) { desk.apply(profile) }
        Button(L("Edit")) { desk.editRequest = profile; desk.section = 1; desk.settings() }
        Button(L("Update from current setup")) {
            var next = desk.capture()
            next.id = profile.id
            next.name = profile.name
            next.favorite = profile.favorite
            next.symbol = profile.symbol
            next.tint = profile.tint
            next.hotkey = profile.hotkey
            next.leaveAwake = profile.leaveAwake
            desk.editRequest = next
            desk.section = 1
            desk.settings()
        }
        Button(L("Duplicate")) {
            var clone = profile
            clone.id = UUID()
            clone.hotkey = 0
            clone.name += " · " + L("Copy")
            clone.favorite = false
            desk.data.profiles.append(clone)
        }
        Button(L(profile.favorite == true ? "Remove favorite" : "Favorite")) {
            if let index = desk.data.profiles.firstIndex(where: { $0.id == profile.id }) {
                desk.data.profiles[index].favorite = profile.favorite != true
            }
        }
        Button(L("Delete"), role: .destructive) { desk.deleteRequest = profile; desk.section = 1; desk.settings() }
    }
}

struct RuleSummary: View {
    @ObservedObject var desk: Workspace
    let rule: DeskRule
    @State private var test = false
    private var days: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: desk.language == "auto" ? Locale.current.identifier : desk.language)
        let names = formatter.shortWeekdaySymbols ?? Calendar.current.shortWeekdaySymbols
        return [2,3,4,5,6,7,1].filter { rule.days?.contains($0) ?? true }.map { names[$0 - 1] }.joined(separator: " ")
    }
    private var next: Date? {
        guard let item = rule.conditions.first(where: { $0.trigger == .window || $0.trigger == .time }) else { return nil }
        let cal = Calendar.current, now = Date()
        for d in 0...7 {
            guard let day = cal.date(byAdding: .day, value: d, to: now),
                  rule.days?.contains(cal.component(.weekday, from: day)) ?? true,
                  let start = cal.date(bySettingHour: item.minute / 60, minute: item.minute % 60, second: 0, of: day),
                  start > now else { continue }
            return start
        }
        return nil
    }
    private var status: String {
        if !rule.enabled || !desk.data.automation { return L("Off") }
        if desk.pausedUntil != nil { return L("Paused") }
        if desk.activeRule == rule.id { return L("Active") }
        if desk.held.contains(rule.id) { return L("Lower priority") }
        return L("Waiting")
    }
    private var summary: String {
        rule.conditions.map { condition in
            if condition.trigger == .window { return condition.summary }
            return [L(condition.trigger.rawValue), condition.summary].filter { !$0.isEmpty }.joined(separator: " ")
        }.joined(separator: " " + L(rule.any == true ? "OR" : "AND") + " ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { test.toggle() } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(desk.data.profiles.first(where: { $0.id == rule.profile })?.name ?? "–")
                            .font(.headline).lineLimit(1)
                        Text(status).font(.caption).foregroundStyle(.secondary)
                        Image(systemName: test ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    Text(summary).font(.callout).foregroundStyle(.secondary).lineLimit(test ? nil : 1)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(L("Test rule")).accessibilityHint(L("Test rule"))
            if test { check }
        }
    }

    private var check: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L("Test rule")).fontWeight(.semibold)
            Text(days + " · " + L("Priority") + " \(rule.rank)" + (rule.reversible ? " ↩" : ""))
                .foregroundStyle(.secondary)
            if let next { Text(L("Next scheduled start") + " · " + next.formatted(date: .abbreviated, time: .shortened)) }
            if let state = desk.snapshot {
                ForEach(rule.conditions) { condition in
                    let ok = condition.matches(state, days: rule.any == true ? rule.days : nil)
                    Label(L(condition.trigger.rawValue) + " " + condition.summary,
                          systemImage: ok ? "checkmark.circle.fill" : "minus.circle")
                        .foregroundStyle(ok ? Color.green : Color.secondary)
                }
                Text(L(rule.matches(state) ? "Conditions match" : "Conditions not met"))
                if !rule.persistent { Text(L("Events require a new transition.")) }
                if desk.data.rules.contains(where: { $0.id != rule.id && $0.matches(state) && rule.matches(state) }) {
                    Text(L("Overlapping conditions. Check priority.")).foregroundStyle(.orange)
                }
            } else { Text(L("Checking…")) }
        }.font(.caption)
    }
}

struct Diagnostics: View {
    @ObservedObject var desk: Workspace
    @ObservedObject var controls: Controls
    @ObservedObject var audio: AudioOutputs
    @ObservedObject var updates: Updater
    @State private var copied = false

    private var report: [String] {
        var lines = ["TwinDial " + updates.version, "macOS " + ProcessInfo.processInfo.operatingSystemVersionString,
                     "Accessibility · \(controls.trusted)", L("Media keys") + " · \(controls.listening)"]
        for (i,p) in controls.panels.enumerated() {
            lines.append("\(L("Displays")) \(i + 1) · \(p.route.rawValue) · HDR \(p.hdr) · DDC audio \(p.volume != nil)")
        }
        lines.append(L("Audio output") + " · " + (audio.current.map { String(describing: $0.transport) } ?? "–"))
        lines.append(L("Microphone") + " · \(desk.input != nil) · mute \(desk.micMuted != nil)")
        lines.append(L("Updates") + " · " + (updates.lastSuccess?.formatted() ?? "–"))
        return lines
    }
    var body: some View {
        Section(L("Diagnostics")) {
            TimelineView(.periodic(from: .now, by: 2)) { _ in
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(report, id: \.self) { Text($0).textSelection(.enabled) }
                }
            }
            Button(L("Refresh displays")) { controls.detect(); desk.refreshInputs(); controls.checkAccess() }
            Button(L(copied ? "Copied" : "Copy anonymous report")) {
                NSPasteboard.general.clearContents()
                copied = NSPasteboard.general.setString(report.joined(separator: "\n"), forType: .string)
            }
        }
    }
}


struct WelcomeCard: View {
    @ObservedObject var desk: Workspace
    @ObservedObject var controls: Controls
    private func done() {
        UserDefaults.standard.set(true, forKey: "intro.v1")
        desk.welcome = false
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(L("Welcome to TwinDial")).font(.headline)
            Text(L("Control brightness, audio and sleep from the menu bar.")).font(.callout)
            if !controls.listening {
                Button(L("Allow Accessibility for media keys")) { controls.request() }
                    .help(L("Sliders work without Accessibility."))
            }
            Toggle(L("Open at login"), isOn: Binding(get: { controls.login }, set: { controls.setLogin($0) }))
            Toggle(L("Automatically update on quit"), isOn: Binding(
                get: { desk.data.automaticChecks && desk.data.automaticInstall },
                set: { enabled in
                    if enabled { desk.data.automaticChecks = true }
                    desk.data.automaticInstall = enabled
                }))
            HStack {
                Button(L("Skip"), action: done).buttonStyle(.plain)
                Spacer()
                Button(L("Get started"), action: done).buttonStyle(.borderedProminent)
            }
        }.padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}
