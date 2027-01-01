import SwiftUI

struct Preferences: View {
    @ObservedObject var desk: Workspace
    @ObservedObject var controls: Controls
    @ObservedObject var audio: AudioOutputs
    @State private var editing: DeskProfile?
    @State private var rule: DeskRule?
    @State private var deleting: DeskProfile?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 38, height: 38)
                VStack(alignment: .leading) {
                    Text("TwinDial").font(.title2.bold())
                    Text(desk.updates.version).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Picker("", selection: $desk.section) {
                    Text(L("General")).tag(0)
                    Text(L("Profiles")).tag(1)
                    Text(L("Automation")).tag(2)
                    Text(L("Updates")).tag(3)
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 450)
            }.padding()
            Divider()
            Form {
                switch desk.section {
                case 1: profiles
                case 2: automation
                case 3: UpdateSettings(desk: desk, updates: desk.updates)
                default: general
                }
            }.formStyle(.grouped).id(desk.language)
        }
        .frame(width: 660, height: 540)
        .sheet(item: $editing) { item in
            ProfileEditor(desk: desk, audio: audio, controls: controls, profile: item)
        }
        .sheet(item: $rule) { item in
            RuleEditor(desk: desk, audio: audio, controls: controls, rule: item)
        }
        .alert(L("Delete profile and its rules?"), isPresented: Binding(get: { deleting != nil }, set: {
            if !$0 { deleting = nil }
        }), presenting: deleting) { p in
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
                Picker(L("Language"), selection: $desk.language) {
                    Text(L("System")).tag("auto")
                    Text("English").tag("en")
                    Text("Русский").tag("ru")
                    Text("Latviešu").tag("lv")
                }
                Toggle(L("Sound"), isOn: $desk.data.showSound)
                Toggle(L("Microphone"), isOn: $desk.data.showMic)
                Toggle(L("Bluetooth battery when available"), isOn: $desk.data.showBattery)
                Toggle(L("Brightness"), isOn: $desk.data.showDisplays)
                Toggle(L("Keep Awake"), isOn: $desk.data.showAwake)
            }
            Section(L("Keep Awake")) {
                Toggle(L("Allow Mac-only sessions while locked"), isOn: $desk.data.allowLocked)
                Text(L("Downloads checks .download, .part and .crdownload items in Downloads. Sleep always ends a session."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(L("Displays")) {
                Toggle(L("Link brightness"), isOn: $desk.data.linked)
                ForEach(controls.panels) { panel in
                    Toggle(L("Extra Dim") + " · " + panel.name, isOn: desk.extensionBinding(panel))
                }
            }
        }
    }

    private var profiles: some View {
        Section {
            ForEach(desk.data.profiles) { p in
                HStack {
                    Label(p.name, systemImage: p.id == desk.last ? "checkmark.circle.fill" : "circle")
                    Spacer()
                    if p.hotkey > 0 { Text("⌥⌘" + String(p.hotkey)).foregroundStyle(.secondary) }
                    Button(L("Apply")) { desk.apply(p) }
                    Button(L("Edit")) { editing = p }
                    Button(role: .destructive) { deleting = p } label: { Image(systemName: "trash") }
                }
            }
            Button { editing = desk.capture() } label: { Label(L("Save current setup"), systemImage: "plus.circle") }
            Text(L("Profiles use display and audio identifiers. Missing devices are skipped."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var automation: some View {
        Section {
            Toggle(L("Enable automation"), isOn: $desk.data.automation)
            ForEach($desk.data.rules) { $item in
                HStack {
                    Toggle("", isOn: $item.enabled).labelsHidden()
                    VStack(alignment: .leading) {
                        Text(L(item.trigger.rawValue) + " " + item.summary).lineLimit(1)
                        Text(desk.data.profiles.first(where: { $0.id == item.profile })?.name ?? "–")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(L("Edit")) { rule = item }
                    Button(role: .destructive) {
                        let id = item.id
                        desk.data.rules.removeAll { $0.id == id }
                    } label: { Image(systemName: "trash") }
                }
            }.onMove { desk.data.rules.move(fromOffsets: $0, toOffset: $1) }
            Button {
                if let p = desk.data.profiles.first { rule = DeskRule(profile: p.id) }
            } label: { Label(L("Add rule"), systemImage: "plus.circle") }
                .disabled(desk.data.profiles.isEmpty)
            Text(desk.data.profiles.isEmpty ? L("Save a profile first.") :
                 L("The first matching rule runs once, while unlocked. Times use the Mac’s local clock."))
                .font(.caption).foregroundStyle(.secondary)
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
                    Picker(L("Mode"), selection: $profile.awake) {
                        Text(L("Off")).tag(AwakeMode?.none)
                        ForEach(AwakeMode.allCases, id: \.self) { Text(L($0.rawValue)).tag(Optional($0)) }
                    }
                    if profile.awake != nil {
                        Picker(L("Timer"), selection: $profile.duration) {
                            ForEach(AwakeInterval.allCases, id: \.self) { Text($0.title).tag($0) }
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
            }.onChange(of: profile.input) { profile.micMuted = nil }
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

extension DeskRule {
    var summary: String {
        switch trigger {
        case .window, .low: return value
        case .time: return String(format: "%02d:%02d", minute/60, minute%60)
        case .ac, .battery: return ""
        case .process, .exit: return value
        default: return label
        }
    }
}

struct RuleEditor: View {
    @ObservedObject var desk: Workspace
    @ObservedObject var audio: AudioOutputs
    @ObservedObject var controls: Controls
    @State var rule: DeskRule
    @Environment(\.dismiss) private var dismiss

    private var choices: [(String,String)] {
        switch rule.trigger {
        case .app, .quit:
            var apps: [String:String] = [:]
            for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
                if let key = app.bundleIdentifier { apps[key] = app.localizedName ?? key }
            }
            return apps.map { ($0.key,$0.value) }.sorted { $0.1 < $1.1 }
        case .audio, .audioOff: return audio.devices.map { ($0.id.uid,audio.label($0)) }
        case .screen, .screenOff: return controls.panels.map { ($0.deskKey,$0.name) }
        default: return []
        }
    }

    var body: some View {
        VStack {
            Form {
                Picker(L("Profile"), selection: $rule.profile) {
                    ForEach(desk.data.profiles) { Text($0.name).tag($0.id) }
                }
                Picker(L("When"), selection: $rule.trigger) {
                    ForEach(DeskRule.Trigger.allCases.filter { $0 != .window && $0 != .low }, id: \.self) { Text(L($0.rawValue)).tag($0) }
                }.onChange(of: rule.trigger) { rule.value = ""; rule.label = "" }
                switch rule.trigger {
                case .time:
                    DatePicker(L("Time"), selection: Binding(get: {
                        Calendar.current.date(bySettingHour: rule.minute / 60, minute: rule.minute % 60, second: 0, of: Date()) ?? Date()
                    }, set: {
                        rule.minute = Calendar.current.component(.hour, from: $0) * 60 + Calendar.current.component(.minute, from: $0)
                    }), displayedComponents: .hourAndMinute)
                case .ac,.battery: EmptyView()
                case .process,.exit:
                    TextField(L("Executable name"), text: $rule.value)
                default:
                    let options = choices
                    Picker(L("Target"), selection: Binding(get: { rule.value }, set: { value in
                        rule.value = value
                        rule.label = options.first(where: { $0.0 == value })?.1 ?? ""
                    })) {
                        Text(L("Select…")).tag("")
                        if !rule.value.isEmpty && !options.contains(where: { $0.0 == rule.value }) { Text(rule.label).tag(rule.value) }
                        ForEach(options, id: \.0) { option in Text(option.1).tag(option.0) }
                    }
                }
            }.formStyle(.grouped)
            HStack {
                Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(L("Save")) {
                    rule.value = rule.value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let i = desk.data.rules.firstIndex(where: { $0.id == rule.id }) { desk.data.rules[i] = rule }
                    else { desk.data.rules.append(rule) }
                    dismiss()
                }.keyboardShortcut(.defaultAction)
                .disabled(![.time,.ac,.battery].contains(rule.trigger) && rule.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.padding([.horizontal,.bottom])
        }.frame(width: 470, height: 260)
    }
}
