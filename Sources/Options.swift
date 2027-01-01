import SwiftUI

extension DeskProfile {
    static let icons = ["briefcase.fill", "house.fill", "gamecontroller.fill", "moon.fill", "sun.max.fill",
                        "headphones", "video.fill", "display", "bolt.fill", "cup.and.saucer.fill"]
    static let colors: [(String, Color)] = [
        ("system", .accentColor), ("teal", .teal), ("blue", .blue), ("indigo", .indigo),
        ("purple", .purple), ("pink", .pink), ("orange", .orange), ("green", .green)
    ]
    var color: Color { Self.colors.first { $0.0 == tint }?.1 ?? .accentColor }
}

struct ProfileStyle: View {
    @Binding var profile: DeskProfile
    var body: some View {
        LabeledContent(L("Icon")) {
            Button { profile.symbol = nil } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain)
            ForEach(DeskProfile.icons, id: \.self) { icon in
                Button { profile.symbol = icon } label: {
                    Image(systemName: icon).frame(width: 24, height: 24)
                        .foregroundStyle(profile.symbol == icon ? profile.color : Color.secondary)
                        .background(profile.symbol == icon ? profile.color.opacity(0.15) : Color.clear, in: Circle())
                }.buttonStyle(.plain).accessibilityLabel(icon)
            }
        }
        LabeledContent(L("Color")) {
            ForEach(DeskProfile.colors, id: \.0) { item in
                Button { profile.tint = item.0 } label: {
                    Circle().fill(item.1).frame(width: 19, height: 19).overlay {
                        if (profile.tint ?? "system") == item.0 {
                            Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white)
                        }
                    }
                }.buttonStyle(.plain).accessibilityLabel(item.0)
            }
        }
    }
}

struct AudioSettings: View {
    @ObservedObject var desk: Workspace
    @ObservedObject var audio: AudioOutputs
    @Binding var options: DeskOptions

    var body: some View {
        Section(L("Sound")) {
            Toggle(L("Remember volume by device"), isOn: $options.remember)
            Toggle(L("Limit initial headphone and Bluetooth volume"), isOn: $options.safe)
            if options.safe { PercentOption(title: L("Volume"), value: $options.cap, range: 5...100) }
            Toggle(L("Low Bluetooth battery alert"), isOn: $options.lowAlert)
            if options.lowAlert { PercentOption(title: L("Threshold"), value: $options.lowCharge, range: 5...50) }
        }
        Section { SettingsLink(pane: .routing, desk: desk) }
    }
}

struct RoutingSettings: View {
    @ObservedObject var desk: Workspace
    @ObservedObject var audio: AudioOutputs
    @Binding var options: DeskOptions
    var body: some View {
        Section(L("Microphone")) {
            Picker(L("Preferred input for Bluetooth"), selection: $options.smartMic) {
                Text(L("Unchanged")).tag("")
                Text(L("Prefer built-in microphone")).tag(DeskOptions.builtInMic)
                if !options.smartMic.isEmpty && options.smartMic != DeskOptions.builtInMic && !desk.inputs.contains(where: { $0.id.uid == options.smartMic }) {
                    Text(L("Disconnected")).tag(options.smartMic)
                }
                ForEach(desk.inputs) { Text($0.menuName(in: desk.inputs)).tag($0.id.uid) }
            }
            Toggle(L("Mute microphone globally") + "   ⌃⌥M", isOn: $options.muteKey)
            if let mic = desk.input, desk.gain != nil {
                Slider(value: Binding(get: { desk.gain ?? 0 }, set: { desk.setGain($0, for: mic) }), in: 0...1) {
                    Text(L("Input gain"))
                }
            }
        }
        Section(L("Device preferences")) {
            ForEach(audio.devices) { out in
                OutputOptions(desk: desk, options: $options, out: out)
            }
        }
        Section(L("Output priority")) {
            Text(L("The first available output wins when a listed device connects or disconnects."))
                .font(.caption).foregroundStyle(.secondary)
            ForEach(options.priority, id: \.self) { uid in
                if let i = options.priority.firstIndex(of: uid) {
                    HStack {
                        Text("\(i + 1)").foregroundStyle(.secondary).monospacedDigit()
                        Text(options.labels[uid] ?? uid).lineLimit(1)
                        if !audio.devices.contains(where: { $0.id.uid == uid }) {
                            Text(L("Disconnected")).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { options.priority.swapAt(i, i-1) } label: { Image(systemName: "arrow.up") }.disabled(i == 0)
                        Button { options.priority.swapAt(i, i+1) } label: { Image(systemName: "arrow.down") }
                            .disabled(i+1 >= options.priority.count)
                        Button {
                            options.priority.removeAll { $0 == uid }
                            options.labels[uid] = nil
                        } label: { Image(systemName: "minus.circle") }
                    }
                }
            }
            Menu(L("Add output")) {
                ForEach(audio.devices) { out in
                    Button(audio.label(out)) {
                        options.labels[out.id.uid] = audio.label(out)
                        options.priority.append(out.id.uid)
                    }.disabled(options.priority.contains(out.id.uid))
                }
            }
        }
    }
}

private struct PercentOption: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var body: some View {
        Stepper(title + " · \(value)%", value: $value, in: range, step: 5)
    }
}

struct AwakeSettings: View {
    @ObservedObject var desk: Workspace
    @Binding var options: DeskOptions
    var body: some View {
        Section(L("Keep Awake")) {
            Toggle(L("Allow Mac-only sessions while locked"), isOn: $desk.data.allowLocked)
            Toggle(L("Show countdown in menu bar"), isOn: $options.countdown)
            Toggle(L("Notify when session ends"), isOn: $options.notify)
            Toggle(L("Stop on low battery"), isOn: $options.protect)
            if options.protect { PercentOption(title: L("Threshold"), value: $options.floor, range: 5...90) }
        }
        Section {
            SettingsLink(pane: .activity, desk: desk, detail: L(options.adaptiveActivity == true ? "Automatic" : "Manual"))
        }
    }
}

struct ActivitySettings: View {
    @Binding var options: DeskOptions
    var body: some View {
        Section {
            Toggle(L("Adapt CPU and network thresholds"), isOn: Binding(
                get: { options.adaptiveActivity == true }, set: { options.adaptiveActivity = $0 }))
            if options.adaptiveActivity != true {
                PercentOption(title: "CPU", value: $options.cpu, range: 5...95)
                Stepper(L("Network") + " · \(options.network) KiB/s", value: $options.network, in: 25...5000, step: 25)
            }
            Stepper(L("Idle time") + " · \(options.grace) s", value: $options.grace, in: 15...600, step: 15)
            Picker(L("Network interface"), selection: Binding(get: { options.interface ?? "" }, set: { options.interface = $0 })) {
                Text(L("Automatic")).tag(DeskOptions.autoInterface)
                Text(L("All interfaces")).tag("")
                let names = Set(ActivitySample.read(network: true)?.traffic.keys.map { $0 } ?? []).union([options.interface ?? ""])
                ForEach(names.filter { !$0.isEmpty && $0 != DeskOptions.autoInterface }.sorted(), id: \.self) {
                    Text($0).tag($0)
                }
            }
        }
        Section(L("Download folders")) {
            Label(URL.downloadsDirectory.path, systemImage: "arrow.down.circle")
            ForEach(options.folders, id: \.self) { path in
                HStack {
                    Text(path).lineLimit(1).truncationMode(.middle).help(path)
                    Spacer()
                    Button { options.folders.removeAll { $0 == path } } label: { Image(systemName: "minus.circle") }
                }
            }
            Button(L("Add folder")) {
                let chooser = NSOpenPanel()
                chooser.canChooseFiles = false
                chooser.canChooseDirectories = true
                chooser.allowsMultipleSelection = true
                guard chooser.runModal() == .OK else { return }
                for url in chooser.urls where !options.folders.contains(url.path) && url.path != URL.downloadsDirectory.path {
                    options.folders.append(url.path)
                }
            }
            Text(L("Additional folders are checked only during a download session.")).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct AppearanceSettings: View {
    @ObservedObject var desk: Workspace
    @Binding var options: DeskOptions

    var body: some View {
        Section(L("Appearance")) {
            Toggle(L("Set up profiles"), isOn: Binding(get: { options.hideSetup != true }, set: { options.hideSetup = !$0 }))
            PercentOption(title: L("Panel opacity"), value: $options.opacity, range: 60...100)
        }
        Section(L("Section order")) {
            ForEach(options.order, id: \.self) { name in
                if let i = options.order.firstIndex(of: name) {
                    HStack {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                        Text(L(name))
                        Spacer()
                        Button { options.order.swapAt(i, i-1) } label: { Image(systemName: "arrow.up") }.disabled(i == 0)
                        Button { options.order.swapAt(i, i+1) } label: { Image(systemName: "arrow.down") }
                            .disabled(i+1 >= options.order.count)
                    }
                    .contentShape(Rectangle())
                    .draggable(name)
                    .dropDestination(for: String.self) { items, _ in
                        guard let item = items.first, let from = options.order.firstIndex(of: item), from != i else { return false }
                        var order = options.order
                        order.remove(at: from)
                        order.insert(item, at: i)
                        options.order = order
                        return true
                    }
                }
            }
        }
        Section("HUD") {
            PercentOption(title: L("Size"), value: $options.hudScale, range: 65...140)
            Picker(L("Position"), selection: $options.hudPosition) {
                ForEach(["Top", "Center", "Bottom"], id: \.self) { Text(L($0)).tag($0) }
            }
            Stepper(L("Duration") + " · " + String(format: "%.1f s", Double(options.hudDelay)/10),
                    value: $options.hudDelay, in: 5...50)
            Button(L("Preview")) { desk.controls.hud.systemVolume("TwinDial", muted: false)(0.65) }
        }
    }
}

private struct OutputOptions: View {
    @ObservedObject var desk: Workspace
    @Binding var options: DeskOptions
    let out: AudioOutput
    private var policy: DevicePolicy { options.perDevice?[out.id.uid] ?? DevicePolicy() }
    private func change(_ update: (inout DevicePolicy) -> Void) {
        var all = options.perDevice ?? [:], next = policy
        update(&next)
        all[out.id.uid] = next
        options.perDevice = all
    }
    var body: some View {
        DisclosureGroup(out.name) {
            Toggle(L("Custom initial cap"), isOn: Binding(get: { policy.cap != nil }, set: { on in
                change { $0.cap = on ? options.cap : nil }
            }))
            if let cap = policy.cap {
                Stepper(L("Volume") + " · \(cap)%", value: Binding(get: { cap }, set: { v in change { $0.cap = v } }),
                        in: 5...100, step: 5)
            }
            if out.transport == .bluetooth {
                Toggle(L("Treat as headphones"), isOn: Binding(get: { policy.headphones != false },
                    set: { v in change { $0.headphones = v } }))
            }
            Picker(L("Microphone"), selection: Binding(get: { policy.input ?? "*" },
                set: { v in change { $0.input = v == "*" ? nil : v } })) {
                Text(L("Default")).tag("*")
                Text(L("Unchanged")).tag("")
                ForEach(desk.inputs) { Text($0.menuName(in: desk.inputs)).tag($0.id.uid) }
            }
        }
    }
}
