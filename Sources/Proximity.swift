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
            if now - lastSeen <= 6 { signal = selectedRSSI }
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
            measure(run, signal: fresh ? reading : nil, timestamp: selectedBLE ? lastSeen : now)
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
        progress = L(away ? "Walk away" : "Measuring at desk") + " · 10 s"
        collecting = !away
        measuring = true
        run = CalibrationRun(away: away, started: now)
    }

    private func measure(_ current: CalibrationRun, signal: Int?, timestamp: Double) {
        var next = current
        let time = now
        if time < next.begin {
            progress = L("Walk away") + " · \(Int(ceil(next.begin - time))) s"
            return
        }
        if !collecting && time < next.finish {
            collecting = true
            NSSound.beep()
        }
        next.observe(signal, at: timestamp)
        run = next
        if time < next.finish {
            progress = L(next.away ? "Measuring away" : "Measuring at desk") +
                " · \(Int(ceil(next.finish - time))) s · " + L("Samples") + " \(next.window.count)"
            return
        }
        cancelMeasurement()
        NSSound.beep()
        guard next.window.usable, time - next.finish < 3 else {
            result = L("Too few fresh readings. Retry with a connected device.")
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
    var body: some View {
        Section(L("Dim when away")) {
            Toggle(L("Dim when away"), isOn: $config.enabled)
                .disabled(sensor.measuring || !config.enabled && (config.address.isEmpty || (sensor.samples < 3 && !config.disconnect)))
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
            if !sensor.status.isEmpty {
                Label(sensor.status + (sensor.reading.map { " · \($0) dBm" } ?? ""), systemImage: "antenna.radiowaves.left.and.right")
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
            Text(L("Stay at your desk for 10 s. Then start step 2 here. Take the device with you within 10 s and stay there for 10 s between the two tones."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if sensor.measuring {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(sensor.progress).monospacedDigit()
                    Spacer()
                    Button(L("Cancel")) { sensor.cancelMeasurement() }
                }
            } else {
                HStack {
                    Button("1. " + L("At desk")) { sensor.calibrate(away: false) }
                        .disabled(sensor.reading == nil)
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
