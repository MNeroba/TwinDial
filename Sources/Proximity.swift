import SwiftUI
import IOBluetooth
import CoreBluetooth

// No pairing, connection attempts, account lookup or manufacturer-data matching.
@MainActor
final class Proximity: NSObject, ObservableObject, @preconcurrency CBCentralManagerDelegate {
    struct Device: Identifiable {
        let id: String
        let name: String
        let signal: Int?
        let seen: TimeInterval
        var title: String { name + " · " + String(id.suffix(5)) }
    }
    @Published var choices: [Device] = []
    @Published var status = ""
    @Published var searching = false
    @Published var reading: Int?
    @Published var samples = 0
    @Published var dark = false
    private var central: CBCentralManager?
    private var gate = DistanceGate()
    private var config = ProximityOptions()
    private var loop: Task<Void, Never>?
    private var search: Task<Void, Never>?
    let displays = AwayDisplays()
    @Published private(set) var progress = ""
    @Published private(set) var result = ""
    @Published private(set) var deskSample: SignalCalibration.Window?
    @Published private(set) var measuring = false
    private var run: CalibrationRun?
    private var collecting = false
    private var lastScanRefresh = -Double.infinity
    private var activity: NSObjectProtocol?
    @Published private(set) var signalAge: Int?
    var saveCalibration: (String, SignalCalibration) -> Void = { _,_ in }
    private var shuttingDown = false
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private var selectedBLE: Bool { config.address.hasPrefix("ble:") }
    private var lastSeen = -Double.infinity
    private var selectedRSSI: Int?
    private var lastCounted = -Double.infinity
    private(set) var preview = false

    func discover() {
        choices = []
        searching = true
        status = L("Scanning…")
        search?.cancel()
        scan()
        if let central, central.state == .poweredOn { centralManagerDidUpdateState(central) }
        search = Task { [weak self] in
            try? await Task.sleep(for: .seconds(18))
            guard !Task.isCancelled, let self else { return }
            self.searching = false
            self.scan()
            if self.config.address.isEmpty && self.central?.state == .poweredOn {
                self.status = self.choices.isEmpty ? L("No named devices found") : L("Select…")
            }
        }
    }

    private func scan() {
        let wanted = searching || (selectedBLE && (config.enabled || preview))
        guard wanted else { if central?.isScanning == true { central?.stopScan() }; return }
        if central == nil { central = CBCentralManager(delegate: self, queue: .main); return }
        guard let central, central.state == .poweredOn, !central.isScanning else { return }
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central.state == .poweredOn else {
            status = L("Bluetooth unavailable or permission denied")
            lastSeen = -.infinity
            reset()
            return
        }
        if searching {
            for item in IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? [] {
                guard let address = item.addressString, let name = item.name else { continue }
                let raw = item.isConnected() ? Int(item.rawRSSI()) : 127
                record(Device(id: address, name: name, signal: raw < 0 ? raw : nil, seen: now))
            }
        }
        scan()
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let key = "ble:" + peripheral.identifier.uuidString
        guard searching || key == config.address, (-126 ... -1).contains(RSSI.intValue) else { return }
        if key == config.address {
            selectedRSSI = RSSI.intValue
            lastSeen = now
            // The one-second UI poll can skip advertisements. Feed the original
            // observation to the run once, even when its dBm value is unchanged.
            run?.observe(RSSI.intValue, at: lastSeen)
        }
        guard searching, let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name,
              !name.isEmpty else { return }
        record(Device(id: key, name: name + " · LE", signal: RSSI.intValue, seen: now))
    }

    private func record(_ device: Device) {
        if let i = choices.firstIndex(where: { $0.id == device.id }) {
            if device.seen - choices[i].seen >= 1 { choices[i] = device }
        } else if choices.count < 100 { choices.append(device) }
    }

    func configure(_ next: ProximityOptions, preview: Bool = false) {
        guard !shuttingDown, next != config || self.preview != preview else { return }
        if config.address != next.address || !preview {
            deskSample = nil
            result = ""
            cancelMeasurement()
        }
        loop?.cancel()
        if config.address != next.address || (!next.enabled && !preview) {
            samples = 0
            lastSeen = -.infinity
            selectedRSSI = nil
            signalAge = nil
            lastCounted = -.infinity
        }
        config = next
        self.preview = preview
        reset()
        reading = nil
        status = ""
        scan()
        guard (next.enabled || preview), !next.address.isEmpty else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                self?.poll()
                do { try await Task.sleep(for: .seconds(1), tolerance: .milliseconds(150)) } catch { return }
            }
        }
    }

    func endPreview(_ next: ProximityOptions) {
        search?.cancel()
        searching = false
        configure(next)
        scan()
        choices.removeAll()
    }

    private func poll() {
        var signal: Int?
        var disconnected = false
        if selectedBLE {
            let age = now - lastSeen
            if age <= config.signalLifetime { signal = selectedRSSI }
            if preview { signalAge = age.isFinite ? Int(age) : nil }
        } else if let device = IOBluetoothDevice(addressString: config.address),
                  IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON {
            disconnected = !device.isConnected()
            if !disconnected { signal = Int(device.rawRSSI()) }
        }
        reading = signal.flatMap { (-126 ... -1).contains($0) ? $0 : nil }
        let fresh = !selectedBLE || lastSeen > lastCounted
        if reading == nil { samples = 0 }
        else if fresh {
            samples = min(3, samples + 1)
            lastCounted = lastSeen
        }
        if let run {
            measure(run, signal: selectedBLE ? nil : reading)
            return
        }
        let events: [CGEventType] = [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown, .flagsChanged,
                                    .scrollWheel, .leftMouseDragged, .rightMouseDragged, .otherMouseDown]
        let idle = events.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
        if config.enabled {
            var effective = config
            if selectedBLE { effective.disconnect = false }
            // An unavailable controller is never a disconnection of the chosen device.
            if reading == nil && !disconnected {
                if selectedBLE || IOBluetoothHostController.default()?.powerState != kBluetoothHCIPowerStateON ||
                    IOBluetoothDevice(addressString: config.address)?.isConnected() != true {
                    effective.disconnect = false
                }
            }
            gate.sample(reading, disconnected: disconnected, idle: idle, now: now, config: effective, fresh: fresh)
            display(gate.dimmed)
        }
        if dark { status = L("Dimmed") }
        else if let central, central.state != .poweredOn { status = L("Bluetooth unavailable or permission denied") }
        else if disconnected { status = L("Disconnected") }
        else if reading == nil { status = L("No reliable signal") }
        else if !config.enabled { status = L("Preview") }
        else { status = gate.armed ? (gate.since == nil ? L("Nearby") : L("Weak signal")) : L("Move closer to arm") }
    }

    func calibrate(away: Bool) {
        guard preview, !measuring, !config.address.isEmpty, !away || deskSample != nil else { return }
        reset()
        if !away { deskSample = nil }
        result = ""
        let start = now
        progress = away ? L("Walk away") + " · 10 s" : L("Measuring at desk") + " · 0 s"
        collecting = !away
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Bluetooth calibration")
        measuring = true
        run = CalibrationRun(away: away, started: start)
        lastScanRefresh = start
        status = ""
    }

    private func measure(_ current: CalibrationRun, signal: Int?) {
        var next = current
        let time = now
        if time < next.begin {
            progress = L("Walk away") + " · \(Int(ceil(next.begin - time))) s"
            return
        }
        if !collecting && time < next.deadline {
            collecting = true
            NSSound.beep()
        }
        next.observe(signal, at: time)
        run = next
        let count = next.window.count
        let elapsed = min(60, Int(time - next.begin))
        let summary = L("Samples") + " \(count) · \(elapsed) s"
        if !next.finished(at: time) {
            // Recover from a scan that has stopped delivering duplicates.
            // Never count a previously cached advertisement on restart.
            if selectedBLE && time - max(lastSeen, lastScanRefresh) >= 8 {
                lastScanRefresh = time
                if central?.isScanning == true { central?.stopScan() }
                scan()
            }
            let title = L(next.away ? "Measuring away" : "Measuring at desk")
            progress = title + " · \(elapsed) s\n" + L("Samples") + " \(count)"
            if elapsed >= 10 { progress += " · " + L("Waiting for signal") }
            return
        }
        cancelMeasurement()
        NSSound.beep()
        guard next.window.usable else {
            let hint = selectedBLE
                ? L("Too few LE readings. Scan again and check the device ID. For AirPods, choose the entry without LE.")
                : L("Too few readings. Check that the device is connected to this Mac and try playing audio.")
            result = summary + "\n" + hint
            return
        }
        if !next.away {
            deskSample = next.window
            result = L("At desk") + " · \(next.window.percentile(0.5)) dBm"
            return
        }
        guard let deskSample, let value = SignalCalibration.fit(desk: deskSample, away: next.window) else {
            result = L("Signals overlap. Move farther away and repeat the second step.")
            return
        }
        result = L("Calibration saved")
        saveCalibration(config.address, value)
    }

    func cancelMeasurement() {
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
        run = nil
        measuring = false
        progress = ""
    }

    func reset() {
        gate = DistanceGate()
        display(false)
    }

    func shutdown() async {
        shuttingDown = true
        loop?.cancel()
        search?.cancel()
        if central?.isScanning == true { central?.stopScan() }
        cancelMeasurement()
        reset()
        await displays.finish()
    }

    private func display(_ value: Bool) {
        if dark != value { dark = value }
        if value { displays.show(config.opacity) } else { displays.hide() }
    }

}

struct DistanceSettings: View {
    @ObservedObject var desk: Workspace
    @ObservedObject var sensor: Proximity
    @Binding var config: ProximityOptions

    private var signalText: String {
        var parts = [String]()
        if !sensor.measuring && !sensor.status.isEmpty { parts.append(sensor.status) }
        if let reading = sensor.reading { parts.append("\(reading) dBm") }
        if config.address.hasPrefix("ble:"), let age = sensor.signalAge {
            parts.append(L("Last LE signal") + " \(age) s")
        }
        return parts.isEmpty ? L("Waiting for signal") : parts.joined(separator: " · ")
    }

    var body: some View {
        Section(L("Dim when away")) {
            Toggle(L("Dim when away"), isOn: $config.enabled)
                .disabled(sensor.measuring || !config.enabled && (config.address.isEmpty || (sensor.samples < 3 && config.calibration == nil && !config.disconnect)))
            Menu {
                ForEach(sensor.choices) { device in
                    Button(device.title + (device.signal.map { " · \($0) dBm" } ?? "")) {
                        config.select(device.id, name: device.title)
                    }
                }
            } label: { Text(config.name.isEmpty ? L("Select…") : config.name) }.disabled(sensor.choices.isEmpty || sensor.measuring)
            Button(sensor.searching ? L("Scanning…") : L("Find AirPods, Apple Watch or other devices")) {
                sensor.discover()
            }.disabled(sensor.searching || sensor.measuring)
            Text(L("Choose a named device. Apple Watch requires a visible, stable Bluetooth signal. No signal never means away."))
                .font(.caption).foregroundStyle(.secondary)
            if !sensor.status.isEmpty || sensor.measuring {
                Label(signalText, systemImage: "antenna.radiowaves.left.and.right")
                    .monospacedDigit()
            }
            if !config.address.isEmpty {
                CalibrationControls(sensor: sensor, config: $config)
                Group {
                    Stepper(L("Weak signal") + " · \(config.threshold) dBm", value: $config.threshold, in: -95 ... -45)
                    Stepper(L("Delay") + " · \(config.delay) s", value: $config.delay, in: 10...120, step: 5)
                    Stepper(L("Dimming") + " · \(config.opacity)%", value: $config.opacity, in: 10...90, step: 5)
                    if !config.address.hasPrefix("ble:") {
                        Toggle(L("Also dim on disconnection"), isOn: $config.disconnect)
                    }
                    Text(L("Requires inactivity. Move the mouse or press a key to restore all displays."))
                        .font(.caption).foregroundStyle(.secondary)
                    Button(L("Forget device")) { config.forget() }
                }.disabled(sensor.measuring)
            }
        }
        .onAppear { sensor.configure(desk.distanceConfig, preview: true) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { event in
            if (event.object as? NSWindow)?.title == "TwinDial" { sensor.endPreview(desk.distanceConfig) }
        }
        .onDisappear { sensor.endPreview(desk.distanceConfig) }
    }
}

private struct CalibrationControls: View {
    @ObservedObject var sensor: Proximity
    @Binding var config: ProximityOptions
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(L("Automatic calibration"), systemImage: "sensor.tag.radiowaves.forward").font(.headline)
            Text(L("Each step takes 10–60 s and needs 4 readings over at least 5 s. Start step 2 at your desk. Walk for up to 10 s and stay there between the two tones."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if sensor.measuring {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(sensor.progress).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(L("Cancel")) { sensor.cancelMeasurement() }
                }
            } else {
                HStack {
                    Button("1. " + L("At desk")) { sensor.calibrate(away: false) }
                    Button("2. " + L("Away")) { sensor.calibrate(away: true) }
                        .disabled(sensor.deskSample == nil)
                }
                if !sensor.result.isEmpty {
                    Text(sensor.result).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let c = config.calibration {
                Text(L("At desk") + " \(c.desk) dBm · " + L("Away") + " \(c.away) dBm")
                    .font(.caption).foregroundStyle(.secondary)
                if c.threshold != config.threshold {
                    Button(L("Use calibrated threshold")) { config.threshold = c.threshold }.disabled(sensor.measuring)
                }
            }
            Text(L("Dim") + " ≤ \(config.threshold) dBm · " + L("Restore") + " ≥ \(config.returnThreshold) dBm")
                .font(.caption).monospacedDigit()
            Text(L("Hardware first. Software covers the entire screen if needed."))
                .font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical, 4)
    }
}
