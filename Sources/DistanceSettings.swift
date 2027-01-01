import SwiftUI

struct DistanceSettings: View {
    @ObservedObject var desk: Workspace
    @ObservedObject var sensor: Proximity
    @Binding var config: ProximityOptions
    @Binding var showDevice: Bool
    @State private var forget = false

    private var subtitle: String {
        if config.address.isEmpty { return L("Use Apple Watch or AirPods") }
        let name = config.name.components(separatedBy: " · ").first ?? config.name
        if !config.enabled { return name + " · " + L("Off") }
        if !desk.distanceConfig.enabled { return name + " · " + L("Paused") }
        let state = sensor.testing ? L("Preview") : sensor.status
        return name + (state.isEmpty ? "" : " · " + state)
    }
    private var icon: String {
        if config.name.localizedCaseInsensitiveContains("watch") { return "applewatch" }
        if config.name.localizedCaseInsensitiveContains("airpods") { return "airpodspro" }
        return "person.crop.circle.badge.clock"
    }
    var body: some View {
        Section {
            HStack(spacing: 11) {
                SettingsBadge(symbol: icon, tint: .teal, side: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Dim when away")).font(.headline)
                    HStack(spacing: 5) {
                        if desk.distanceConfig.enabled {
                            Circle().fill(sensor.status == L("Nearby") ? Color.green : Color.orange)
                                .frame(width: 6, height: 6)
                        }
                        Text(subtitle).lineLimit(2).font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if config.address.isEmpty {
                    Button(L("Set up")) { showDevice = true }.buttonStyle(.borderedProminent)
                } else {
                    Toggle(L("Dim when away"), isOn: $config.enabled).labelsHidden().toggleStyle(.switch).disabled(sensor.testing)
                }
            }.padding(.vertical, 3)
            if !config.address.isEmpty {
                if config.enabled {
                    Picker(L("Delay"), selection: $config.delay) {
                        ForEach(Array(Set(stride(from: 10, through: 120, by: 5)).union([config.delay])).sorted(), id: \.self) { value in
                            Text("\(value) " + L("sec")).tag(value)
                        }
                    }.disabled(sensor.testing)
                    LabeledContent(L("Dim by")) {
                        Slider(value: Binding(get: { Double(config.opacity) }, set: { config.opacity = Int($0) }),
                               in: 10...90, step: 5).frame(maxWidth: 175).tint(.orange)
                            .accessibilityLabel(L("Dim by"))
                        Text("\(config.opacity)%").monospacedDigit().frame(width: 40, alignment: .trailing)
                    }.disabled(sensor.testing)
                }
                HStack {
                    Button(config.calibration == nil ? L("Set up") : L("Recalibrate")) { showDevice = true }
                        .disabled(sensor.testing)
                    Spacer()
                    Button {
                        if sensor.testing { sensor.stopTest() } else { sensor.testDimming(config.opacity) }
                    } label: {
                        Label(sensor.testing ? L("Stop") : L("Test for 4 s"),
                              systemImage: sensor.testing ? "stop.fill" : "play.fill")
                    }.disabled(sensor.dark || desk.awake.locked)
                }
                DisclosureGroup(L("Signal and history")) { advanced }.disabled(sensor.testing)
            }
        }
        .sheet(isPresented: $showDevice) {
            DeviceSetup(desk: desk, draft: config)
        }
        .alert(L("Forget device") + "?", isPresented: $forget) {
            Button(L("Forget device"), role: .destructive) { config.forget() }
            Button(L("Cancel"), role: .cancel) {}
        }
        .onAppear { syncPreview() }
        .onChange(of: desk.distanceConfig.enabled) { syncPreview() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { event in
            if (event.object as? NSWindow)?.title == "TwinDial" { close() }
        }
        .onDisappear { close() }
    }

    private func syncPreview() {
        let next = desk.distanceConfig
        sensor.configure(next, preview: next.enabled)
    }
    private func close() {
        sensor.stopTest()
        sensor.endPreview(desk.distanceConfig)
    }

    @ViewBuilder private var advanced: some View {
        Text(config.name).foregroundStyle(.secondary).textSelection(.enabled)
        if let signal = sensor.reading {
            LabeledContent(L("Signal"), value: "\(signal) dBm").monospacedDigit()
        }
        if let age = sensor.signalAge {
            LabeledContent(L("Last LE signal"), value: "\(age) " + L("sec"))
        }
        if !sensor.details.isEmpty { Text(sensor.details).font(.caption).monospacedDigit() }
        if let saved = config.calibration {
            Text(L("At desk") + " \(saved.desk) dBm · " + L("Away") + " \(saved.away) dBm")
                .font(.caption).foregroundStyle(.secondary)
            if config.threshold == saved.threshold {
                Toggle(L("Adapt to the signal at my desk"), isOn: Binding(
                    get: { config.adaptiveSignal != false }, set: { config.adaptiveSignal = $0 }))
            } else {
                Button(L("Use calibrated threshold")) { config.threshold = saved.threshold }
            }
        }
        Stepper(L("Weak signal") + " · \(config.threshold) dBm", value: $config.threshold, in: -95 ... -45)
        Text(L("Dim") + " ≤ \(config.threshold + sensor.adjustment) dBm · " +
             L("Restore") + " ≥ \(config.returnThreshold + sensor.adjustment) dBm")
            .font(.caption).monospacedDigit()
        if !config.address.hasPrefix("ble:") {
            Toggle(L("Also dim on disconnection"), isOn: $config.disconnect)
        }
        if !sensor.history.isEmpty {
            DisclosureGroup(L("Dimming history")) {
                Text(sensor.history.joined(separator: "\n")).font(.caption).monospacedDigit()
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
        Button(L("Forget device"), role: .destructive) { forget = true }
    }
}

// Use a separate preview sensor. Only the final confirmation replaces a working setup.
struct DeviceSetup: View {
    @ObservedObject var desk: Workspace
    @State var draft: ProximityOptions
    @StateObject private var probe = Proximity()
    @State private var choose = false
    @State private var fitted: SignalCalibration?
    @State private var manual = false
    @Environment(\.dismiss) private var dismiss

    private var picking: Bool { draft.address.isEmpty || choose }
    private var second: Bool { probe.deskSample != nil }
    private var canSave: Bool {
        guard !picking, !probe.measuring else { return false }
        if fitted != nil { return true }
        if manual { return probe.samples >= 3 || draft.disconnect }
        let current = desk.data.preferences.dimming
        return draft.calibration != nil && (!current.enabled || draft.address != current.address)
            && !second && probe.result.isEmpty
    }
    private var action: String {
        if fitted == nil && !manual { return L("Use saved calibration") }
        return desk.data.preferences.dimming.enabled || !desk.data.automation || desk.pausedUntil != nil
            ? L("Save") : L("Enable dimming")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("Dim when away")).font(.title2.bold())
                Spacer()
                if !picking && !probe.measuring {
                    Button(L("Change device")) { choose = true; fitted = nil; probe.discover() }
                }
            }.padding(20)
            Divider()
            if picking { devices } else { measurement }
            Divider()
            HStack {
                Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if !picking && !probe.measuring {
                    if fitted == nil && !manual && draft.calibration == nil {
                        Button(L("Manual setup")) { manual = true }.buttonStyle(.borderless)
                    }
                    if canSave {
                        Button(action) {
                            if let fitted { draft.apply(fitted) }
                            draft.enabled = true
                            desk.data.preferences.dimming = draft
                            desk.flush()
                            dismiss()
                        }.keyboardShortcut(.defaultAction)
                    }
                }
            }.padding(18)
        }.frame(width: 490, height: 428)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            desk.proximity.stopTest()
            desk.settingUpDistance = true
            probe.saveCalibration = { id, value in
                if draft.address == id { fitted = value }
            }
            if draft.address.isEmpty { probe.discover() } else { startPreview() }
        }
        .onDisappear {
            probe.saveCalibration = { _, _ in }
            probe.endPreview(ProximityOptions())
            desk.settingUpDistance = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { event in
            if (event.object as? NSWindow)?.title == "TwinDial" { dismiss() }
        }
        .onReceive(desk.awake.$locked) { if $0 { dismiss() } }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in dismiss() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification)) { _ in dismiss() }
    }

    private func startPreview() {
        var next = draft
        next.enabled = false
        probe.endPreview(ProximityOptions())
        probe.configure(next, preview: true)
    }

    private var devices: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("Choose a device you take with you")).font(.headline)
                Spacer()
                if probe.searching { ProgressView().controlSize(.small) }
                else { Button(L("Scan again")) { probe.discover() } }
            }
            if probe.choices.isEmpty {
                Text(probe.status).foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 5) {
                        ForEach(probe.choices) { device in
                            Button {
                                draft.select(device.id, name: device.title)
                                choose = false
                                manual = false
                                startPreview()
                            } label: {
                                HStack {
                                    Image(systemName: device.id.hasPrefix("ble:") ? "antenna.radiowaves.left.and.right" : "headphones")
                                        .foregroundStyle(Color.accentColor).frame(width: 24)
                                    Text(device.title).lineLimit(1)
                                    Spacer()
                                    if let signal = device.signal { Text("\(signal) dBm").foregroundStyle(.secondary) }
                                    Image(systemName: "chevron.right").font(.caption)
                                }.padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            Text(L("Choose a named device. Apple Watch requires a visible, stable Bluetooth signal. No signal never means away."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var measurement: some View {
        VStack(spacing: 12) {
            Text(draft.name).foregroundStyle(.secondary).lineLimit(1)
            if manual {
                Text(L("Manual setup")).font(.title3.bold())
                Text(probe.reading.map { "\($0) dBm" } ?? probe.status)
                Stepper(L("Weak signal") + " · \(draft.threshold) dBm", value: $draft.threshold, in: -95 ... -45)
                if !draft.address.hasPrefix("ble:") {
                    Toggle(L("Also dim on disconnection"), isOn: $draft.disconnect)
                }
                if !canSave { Text(L("Waiting for three readings")).foregroundStyle(.secondary) }
                Button(L("Automatic calibration")) { manual = false }
            } else if let fitted {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 42)).foregroundStyle(.green)
                Text(L("Calibration complete")).font(.title2.bold())
                Text(L("At desk") + " \(fitted.desk) dBm · " + L("Away") + " \(fitted.away) dBm")
                Text(L("Requires inactivity. Move the mouse or press a key to restore all displays."))
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Image(systemName: second ? "figure.walk" : "desktopcomputer")
                    .font(.system(size: 34)).foregroundStyle(Color.accentColor)
                Text((second ? "2 / 2   " : "1 / 2   ") + L(second ? "Away" : "At desk")).font(.title3.bold())
                Text(L(second ? "Start here. Walk away within 10 seconds. Stay there between the two tones."
                             : "Stay at your desk with the device for 10–60 seconds."))
                    .fixedSize(horizontal: false, vertical: true)
                if probe.measuring {
                    ProgressView().controlSize(.small)
                    Text(probe.progress).monospacedDigit()
                    Button(L("Stop")) { probe.cancelMeasurement() }
                } else {
                    if !probe.result.isEmpty {
                        Text(probe.result).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        if second { Button(L("Start over")) { startPreview() } }
                        Button(L(second ? "Start and walk away" : "Measure at desk")) {
                            probe.calibrate(away: second)
                        }.buttonStyle(.borderedProminent)
                    }
                }
            }
        }.multilineTextAlignment(.center).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
