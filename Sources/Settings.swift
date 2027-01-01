import SwiftUI

struct Preferences: View {
    @ObservedObject var desk: Workspace
    @ObservedObject var controls: Controls
    @ObservedObject var audio: AudioOutputs
    @State private var rule: DeskRule?
    @State private var deletingRule: UUID?

    private let tabs: [(Int, String, String)] = [
        (0,"General","gearshape"), (4,"Audio","headphones"), (5,"Keep Awake","cup.and.saucer"),
        (1,"Profiles","square.stack.3d.up"), (2,"Automation","bolt"), (6,"Appearance","slider.horizontal.3"),
        (3,"Updates","arrow.down.circle"), (7,"Diagnostics","stethoscope")
    ]

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 36, height: 36)
                    VStack(alignment: .leading) {
                        Text("TwinDial").font(.headline)
                        Text(desk.updates.version).font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.bottom, 14)
                ForEach(tabs, id: \.0) { tab in
                    Button { desk.section = tab.0 } label: {
                        HStack(spacing: 8) {
                            Image(systemName: tab.2).foregroundStyle(Color.accentColor).frame(width: 20)
                            Text(L(tab.1)).lineLimit(1).minimumScaleFactor(0.85)
                            Spacer(minLength: 0)
                        }
                        .padding(8).contentShape(Rectangle())
                        .background(desk.section == tab.0 ? Color.accentColor.opacity(0.15) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain)
                }
                Spacer()
            }.padding(12).frame(width: 186).background(.regularMaterial)
            Divider()
            VStack(spacing: 0) {
                Text(L(tabs.first { $0.0 == desk.section }?.1 ?? "General"))
                    .font(.title2.bold()).frame(maxWidth: .infinity, alignment: .leading).padding([.top,.horizontal], 20)
                Form {
                    switch desk.section {
                    case 1: profiles
                    case 2: automation
                    case 3: UpdateSettings(desk: desk, updates: desk.updates)
                    case 4: AudioSettings(desk: desk, audio: audio, options: $desk.data.preferences)
                    case 5: AwakeSettings(desk: desk, options: $desk.data.preferences)
                    case 7: Diagnostics(desk: desk, controls: controls, audio: audio, updates: desk.updates)
                    case 6: AppearanceSettings(desk: desk, options: $desk.data.preferences)
                    default: general
                    }
                }.formStyle(.grouped).id(desk.language + String(desk.section))
            }
        }
        .frame(width: 770, height: 550)
        .sheet(item: $desk.editRequest) { item in
            ProfileEditor(desk: desk, audio: audio, controls: controls, profile: item)
        }
        .sheet(item: $rule) { item in
            RuleEditor(desk: desk, audio: audio, controls: controls, rule: item)
        }
        .alert(L("Delete rule?"), isPresented: Binding(get: { deletingRule != nil }, set: {
            if !$0 { deletingRule = nil }
        }), presenting: deletingRule) { id in
            Button(L("Delete"), role: .destructive) { desk.data.rules.removeAll { $0.id == id } }
            Button(L("Cancel"), role: .cancel) {}
        }
        .alert(L("Delete profile and its rules?"), isPresented: Binding(get: { desk.deleteRequest != nil }, set: {
            if !$0 { desk.deleteRequest = nil }
        }), presenting: desk.deleteRequest) { p in
            Button(L("Delete"), role: .destructive) {
                desk.data.rules.removeAll { $0.profile == p.id }
                desk.data.profiles.removeAll { $0.id == p.id }
                if desk.last == p.id { desk.last = nil }
            }
            Button(L("Cancel"), role: .cancel) {}
        }
    }

    private var general: some View {
        Group {
            Section(L("Menu bar")) {
                Toggle(L("Open at login"), isOn: Binding(get: { controls.login }, set: { controls.setLogin($0) }))
                if !controls.loginError.isEmpty { Text(controls.loginError).foregroundStyle(.orange) }
                if !controls.listening {
                    Button(L("Allow Accessibility for media keys")) { controls.request() }
                    Text(L("Sliders work without Accessibility.")).font(.caption).foregroundStyle(.secondary)
                }
                Picker(L("Language"), selection: $desk.language) {
                    Text(L("System")).tag("auto")
                    Text("English").tag("en")
                    Text("Русский").tag("ru")
                    Text("Latviešu").tag("lv")
                }
                Toggle(L("Sound"), isOn: $desk.data.showSound)
                Toggle(L("Microphone"), isOn: $desk.data.showMic).disabled(!desk.data.showSound)
                Toggle(L("Bluetooth battery when available"), isOn: $desk.data.showBattery).disabled(!desk.data.showSound)
                Toggle(L("Brightness"), isOn: $desk.data.showDisplays)
                Toggle(L("Keep Awake"), isOn: $desk.data.showAwake)
            }
            Section(L("Displays")) {
                Toggle(L("Link brightness"), isOn: $desk.data.linked)
                if desk.data.linked {
                    Picker(L("Mode"), selection: Binding(get: { desk.data.preferences.absoluteLink == true },
                           set: { desk.data.preferences.absoluteLink = $0 })) {
                        Text(L("Preserve differences")).tag(false)
                        Text(L("Same brightness")).tag(true)
                    }
                }
                ForEach(controls.panels) { panel in
                    Toggle(L("Extra Dim") + " · " + panel.name, isOn: desk.extensionBinding(panel))
                }
            }
            Section(L("Settings")) {
                HStack {
                    Button(L("Export JSON")) { desk.exportSettings() }
                    Button(L("Import JSON")) { desk.importSettings() }
                }
                if !desk.message.isEmpty { Text(desk.message).font(.caption) }
            }
        }
    }

    private var profiles: some View {
        Section {
            ForEach(desk.data.profiles) { p in
                HStack {
                    Label(p.name, systemImage: p.id == desk.last ? desk.profileIcon : (p.symbol ?? "circle")).foregroundStyle(p.color)
                    Spacer()
                    if p.hotkey > 0 { Text("⌥⌘" + String(p.hotkey)).foregroundStyle(.secondary) }
                    Button(L("Apply")) { desk.apply(p) }
                    Button(L("Edit")) { desk.editRequest = p }
                    Menu { ProfileActions(desk: desk, profile: p) } label: {
                        Image(systemName: p.favorite == true ? "star.fill" : "ellipsis.circle")
                    }.fixedSize()
                }.help(desk.description(of: p)).contextMenu {
                    ProfileActions(desk: desk, profile: p)
                }
            }
            Button { desk.editRequest = desk.newProfile() } label: { Label(L("Save current setup"), systemImage: "plus.circle") }
            Text(L("Profiles use display and audio identifiers. Missing devices are skipped."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var automation: some View {
        Section {
            Toggle(L("Enable automation"), isOn: $desk.data.automation)
            Toggle(L("Recheck after wake"), isOn: $desk.data.preferences.wake)
            if let end = desk.pausedUntil {
                Button(L("Resume") + " · " + end.formatted(date: .omitted, time: .shortened)) { desk.pause(0) }
            } else {
                Menu(L("Pause")) {
                    ForEach([15, 30, 60, 120], id: \.self) { m in
                        Button("\(m) " + L("min")) { desk.pause(m) }
                    }
                }.disabled(!desk.data.automation)
            }
        }
        DistanceSettings(desk: desk, sensor: desk.proximity, config: $desk.data.preferences.dimming)
        Section(L("Conditions")) {
            ForEach($desk.data.rules) { $item in
                HStack {
                    Toggle("", isOn: $item.enabled).labelsHidden()
                    RuleSummary(desk: desk, rule: item)
                    Spacer()
                    Button(L("Edit")) { rule = item }
                    Button(role: .destructive) {
                        deletingRule = item.id
                    } label: { Image(systemName: "trash") }
                }
            }.onMove { desk.data.rules.move(fromOffsets: $0, toOffset: $1) }
            Button {
                if let p = desk.data.profiles.first { rule = DeskRule(profile: p.id) }
            } label: { Label(L("Add rule"), systemImage: "plus.circle") }
                .disabled(desk.data.profiles.isEmpty)
            Text(desk.data.profiles.isEmpty ? L("Save a profile first.") :
                 L("Higher priority wins. Ties follow list order."))
                .font(.caption).foregroundStyle(.secondary)
        }
        if !desk.history.isEmpty {
            Section(L("History")) {
                ForEach(Array(desk.history.enumerated()), id: \.offset) { entry in
                    Text(entry.element).font(.caption).monospacedDigit()
                }
                Button(L("Clear")) { desk.history.removeAll() }
            }
        }
    }
}

extension Workspace {
    func extensionBinding(_ panel: Panel) -> Binding<Bool> {
        Binding(get: { !self.data.standard.contains(panel.deskKey) }, set: {
            if $0 { self.data.standard.remove(panel.deskKey) }
            else { self.data.standard.insert(panel.deskKey) }
        })
    }
}

struct UpdateSettings: View {
    @ObservedObject var desk: Workspace
    @ObservedObject var updates: Updater
    var body: some View {
        Section("GitHub Releases") {
            Toggle(L("Check daily"), isOn: $desk.data.automaticChecks)
            Toggle(L("Install verified updates on quit"), isOn: $desk.data.automaticInstall)
                .disabled(!desk.data.automaticChecks)
            Text(L("Updates require a writable copy in Applications. GitHub provides the ZIP and SHA-256. Builds are ad hoc signed."))
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(L("Check now")) { updates.check(install: desk.data.automaticInstall && desk.data.automaticChecks) }
                    .disabled(updates.busy || updates.ready)
                if updates.busy { ProgressView().controlSize(.small) }
                if updates.available?.package != nil {
                    Button(L("Install and restart")) { updates.install() }.disabled(updates.busy)
                }
                Spacer()
                Link("GitHub Releases", destination: Updater.releases)
            }
            if updates.ready { Button(L("Cancel download")) { updates.discard() }.disabled(updates.busy) }
            if let date = updates.lastSuccess {
                Text(L("Last check") + " · " + date.formatted()).font(.caption).foregroundStyle(.secondary)
            }
            if !updates.status.isEmpty { Text(updates.status) }
        }
    }
}

struct ProfileEditor: View {
    @ObservedObject var desk: Workspace
    @ObservedObject var audio: AudioOutputs
    @ObservedObject var controls: Controls
    @State var profile: DeskProfile
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack {
            Form {
                Section(L("Profile")) {
                    TextField(L("Name"), text: $profile.name)
                    ProfileStyle(profile: $profile)
                    Picker(L("Shortcut"), selection: $profile.hotkey) {
                        Text(L("None")).tag(0)
                        ForEach(1...9, id: \.self) { key in
                            Text("⌥⌘" + String(key)).tag(key).disabled(desk.data.profiles.contains {
                                $0.id != profile.id && $0.hotkey == key
                            })
                        }
                    }
                }
                Section(L("Displays")) {
                    ForEach(controls.panels) { panel in
                        let key = panel.deskKey
                        let value = Binding<Float>(get: { profile.lights[key] ?? panel.brightness },
                                                   set: { profile.lights[key] = $0 })
                        HStack {
                            Toggle(panel.name, isOn: Binding(get: { profile.lights[key] != nil },
                                set: { profile.lights[key] = $0 ? panel.brightness : nil }))
                            Slider(value: value, in: panel.floor...1).disabled(profile.lights[key] == nil)
                            Text(value.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
                                .monospacedDigit().frame(width: 60)
                        }
                    }
                }
                sound
                Section(L("Keep Awake")) {
                    Picker(L("Mode"), selection: Binding(get: {
                        profile.changesAwake ? profile.awake?.rawValue ?? "Off" : "Unchanged"
                    }, set: { value in
                        profile.leaveAwake = value == "Unchanged"
                        profile.awake = AwakeMode(rawValue: value)
                    })) {
                        Text(L("Unchanged")).tag("Unchanged")
                        Text(L("Off")).tag("Off")
                        ForEach(AwakeMode.allCases, id: \.self) { Text(L($0.rawValue)).tag($0.rawValue) }
                    }
                    if profile.changesAwake && profile.awake != nil {
                        Picker(L("Timer"), selection: Binding(get: { profile.seconds == nil ? profile.duration.rawValue : -1 },
                            set: { if let value = AwakeInterval(rawValue: $0) { profile.duration = value; profile.seconds = nil } })) {
                            if let seconds = profile.seconds {
                                Text(String(format: "%d:%02d:%02d", seconds/3600, seconds/60%60, seconds%60)).tag(-1)
                            }
                            ForEach(AwakeInterval.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
                        }
                    }
                }
            }.formStyle(.grouped)
            HStack {
                Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(L("Save")) {
                    profile.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let i = desk.data.profiles.firstIndex(where: { $0.id == profile.id }) { desk.data.profiles[i] = profile }
                    else { desk.data.profiles.append(profile) }
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(profile.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.padding([.horizontal,.bottom])
        }.frame(width: 550, height: 470)
    }

    private var sound: some View {
        Section(L("Sound")) {
            Picker(L("Output"), selection: $profile.output) {
                Text(L("Unchanged")).tag("")
                if !profile.output.isEmpty && !audio.devices.contains(where: { $0.id.uid == profile.output }) {
                    Text(L("Disconnected")).tag(profile.output)
                }
                ForEach(audio.devices) { Text(audio.label($0)).tag($0.id.uid) }
            }.onChange(of: profile.output) { profile.volume = nil; profile.muted = nil }
            if !profile.output.isEmpty {
                HStack {
                    Toggle(L("Volume"), isOn: Binding(get: { profile.volume != nil },
                            set: { profile.volume = $0 ? 0.25 : nil }))
                    if let volume = Binding($profile.volume) {
                        Slider(value: volume, in: 0...1)
                        Text(volume.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
                    }
                }
                if audio.devices.first(where: { $0.id.uid == profile.output })?.transport.isDisplay == false {
                    mutePicker(L("Mute"), $profile.muted)
                }
            }
            Picker(L("Microphone"), selection: $profile.input) {
                Text(L("Unchanged")).tag("")
                if !profile.input.isEmpty && !desk.inputs.contains(where: { $0.id.uid == profile.input }) {
                    Text(L("Disconnected")).tag(profile.input)
                }
                ForEach(desk.inputs) { Text($0.menuName(in: desk.inputs)).tag($0.id.uid) }
            }.onChange(of: profile.input) { profile.micMuted = nil; profile.allowUnmute = false }
            if !profile.input.isEmpty {
                Toggle(L("Allow automation to activate microphone"), isOn: Binding(
                    get: { profile.allowUnmute == true }, set: { profile.allowUnmute = $0 }))
            }
            if let mic = desk.inputs.first(where: { $0.id.uid == profile.input }), AudioOutputInfo.inputMuted(mic) != nil {
                mutePicker(L("Mute microphone"), $profile.micMuted)
            }
        }
    }

    private func mutePicker(_ name: String, _ value: Binding<Bool?>) -> some View {
        Picker(name, selection: value) {
            Text(L("Unchanged")).tag(Bool?.none)
            Text(L("Mute")).tag(Optional(true))
            Text(L("Unmute")).tag(Optional(false))
        }
    }
}

extension RuleCondition {
    private func time(_ value: Int) -> String { String(format: "%02d:%02d", value / 60, value % 60) }
    var summary: String {
        switch trigger {
        case .time: return time(minute)
        case .window: return time(minute) + "–" + time(end)
        case .low: return value + "%"
        case .ac, .battery, .mains, .unplugged: return ""
        case .process, .exit, .alive, .stopped: return value
        default: return label
        }
    }
}

private struct ConditionEditor: View {
    @ObservedObject var desk: Workspace
    @ObservedObject var audio: AudioOutputs
    @ObservedObject var controls: Controls
    @Binding var condition: RuleCondition
    var remove: (() -> Void)?

    private var choices: [(String,String)] {
        switch condition.trigger {
        case .app, .quit, .running, .absent:
            var apps: [String:String] = [:]
            for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
                if let key = app.bundleIdentifier { apps[key] = app.localizedName ?? key }
            }
            return apps.map { ($0.key,$0.value) }.sorted { $0.1 < $1.1 }
        case .audio, .audioOff, .connected, .disconnected: return audio.devices.map { ($0.id.uid,audio.label($0)) }
        case .screen, .screenOff, .attached, .detached: return controls.panels.map { ($0.deskKey,$0.name) }
        default: return []
        }
    }

    private func clock(_ binding: Binding<Int>) -> Binding<Date> {
        Binding(get: {
            let time = binding.wrappedValue
            return Calendar.current.date(bySettingHour: time/60, minute: time%60, second: 0, of: Date()) ?? Date()
        }, set: {
            binding.wrappedValue = Calendar.current.component(.hour, from: $0)*60 + Calendar.current.component(.minute, from: $0)
        })
    }

    var body: some View {
        Section {
            HStack {
                Picker(L("When"), selection: $condition.trigger) {
                    ForEach([true,false], id: \.self) { event in
                        Section(L(event ? "Event" : "State")) {
                            ForEach(DeskRule.Trigger.allCases.filter { RuleCondition(trigger: $0).event == event }, id: \.self) { t in
                                Text(L(t.rawValue)).tag(t)
                            }
                        }
                    }
                }.onChange(of: condition.trigger) {
                    condition.value = condition.trigger == .low ? "20" : ""
                    condition.label = ""
                }
                if let remove { Button(action: remove) { Image(systemName: "minus.circle") } }
            }
            switch condition.trigger {
            case .time:
                DatePicker(L("Time"), selection: clock($condition.minute), displayedComponents: .hourAndMinute)
            case .window:
                DatePicker(L("From"), selection: clock($condition.minute), displayedComponents: .hourAndMinute)
                DatePicker(L("Until"), selection: clock($condition.end), displayedComponents: .hourAndMinute)
            case .low:
                Stepper(condition.value + "%", value: Binding(get: { Int(condition.value) ?? 20 },
                    set: { condition.value = String($0) }), in: 1...100)
            case .ac, .battery, .mains, .unplugged: EmptyView()
            case .process, .exit, .alive, .stopped: TextField(L("Executable name"), text: $condition.value)
            default:
                let options = choices
                Picker(L("Target"), selection: Binding(get: { condition.value }, set: { value in
                    condition.value = value
                    condition.label = options.first(where: { $0.0 == value })?.1 ?? ""
                })) {
                    Text(L("Select…")).tag("")
                    if !condition.value.isEmpty && !options.contains(where: { $0.0 == condition.value }) {
                        Text(condition.label).tag(condition.value)
                    }
                    ForEach(options, id: \.0) { option in Text(option.1).tag(option.0) }
                }
            }
        }
    }
}

struct RuleEditor: View {
    @ObservedObject var desk: Workspace
    @ObservedObject var audio: AudioOutputs
    @ObservedObject var controls: Controls
    @State var rule: DeskRule
    @Environment(\.dismiss) private var dismiss

    private var extras: Binding<[RuleCondition]> {
        Binding(get: { rule.extra ?? [] }, set: { rule.extra = $0 })
    }
    private var weekdays: some View {
        let locale = Locale(identifier: desk.language == "auto" ? Locale.current.identifier : desk.language)
        let formatter = DateFormatter()
        formatter.locale = locale
        let names = formatter.shortWeekdaySymbols ?? Calendar.current.shortWeekdaySymbols
        return LabeledContent(L("Weekdays")) {
            HStack(spacing: 4) {
                ForEach([2,3,4,5,6,7,1], id: \.self) { day in
                    let selected = rule.days?.contains(day) ?? true
                    Button {
                        var days = rule.days ?? Set(1...7)
                        if selected { days.remove(day) } else { days.insert(day) }
                        rule.days = days.count == 7 ? nil : days
                    } label: {
                        Text(names[day-1]).font(.callout).frame(width: 38, height: 24)
                            .background(selected ? Color.accentColor.opacity(0.22) : Color.secondary.opacity(0.08), in: Capsule())
                    }.buttonStyle(.plain)
                }
            }
        }
    }
    var body: some View {
        VStack {
            Form {
                Section {
                    Picker(L("Profile"), selection: $rule.profile) {
                        ForEach(desk.data.profiles) { Text($0.name).tag($0.id) }
                    }
                    Stepper(L("Priority") + " · \(rule.rank)", value: Binding(get: { rule.rank },
                        set: { rule.priority = $0 }), in: 0...99)
                    weekdays
                    if !extras.wrappedValue.isEmpty {
                        Picker(L("Conditions"), selection: Binding(get: { rule.any == true }, set: { rule.any = $0 })) {
                            Text(L("All (AND)")).tag(false)
                            Text(L("Any (OR)")).tag(true)
                        }
                    }
                    Toggle(L("Restore when conditions end"), isOn: Binding(get: { rule.reversible },
                           set: { rule.restore = $0 })).disabled(rule.momentary)
                    if rule.momentary { Text(L("Use a time range for automatic return.")).font(.caption) }
                }
                ConditionEditor(desk: desk, audio: audio, controls: controls, condition: $rule.first)
                ForEach(extras) { $item in
                    ConditionEditor(desk: desk, audio: audio, controls: controls, condition: $item) {
                        let id = item.id
                        rule.extra?.removeAll { $0.id == id }
                    }
                }
                Button { extras.wrappedValue.append(RuleCondition()) } label: {
                    Label(L("Add condition"), systemImage: "plus.circle")
                }
            }.formStyle(.grouped)
            HStack {
                Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(L("Save")) {
                    if rule.momentary { rule.restore = false }
                    rule.value = rule.value.trimmingCharacters(in: .whitespacesAndNewlines)
                    rule.extra = rule.extra?.map { condition in
                        var clean = condition
                        clean.value = condition.value.trimmingCharacters(in: .whitespacesAndNewlines)
                        return clean
                    }
                    if let i = desk.data.rules.firstIndex(where: { $0.id == rule.id }) { desk.data.rules[i] = rule }
                    else { desk.data.rules.append(rule) }
                    dismiss()
                }.keyboardShortcut(.defaultAction)
                .disabled(rule.days?.isEmpty == true || !rule.conditions.allSatisfy(\.valid))
            }.padding([.horizontal,.bottom])
        }.frame(width: 540, height: 450)
    }
}
