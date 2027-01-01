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
    private var shades: [NSWindow] = []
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
        guard next != config || self.preview != preview else { return }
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
        if reading == nil { samples = 0 }
        else if !selectedBLE || lastSeen > lastCounted {
            samples = min(3, samples + 1)
            lastCounted = lastSeen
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
            gate.sample(reading, disconnected: disconnected, idle: idle, now: now, config: effective)
            display(gate.dimmed)
        }
        if dark { status = L("Dimmed") }
        else if let central, central.state != .poweredOn { status = L("Bluetooth unavailable or permission denied") }
        else if disconnected { status = L("Disconnected") }
        else if reading == nil { status = L("No reliable signal") }
        else if !config.enabled { status = L("Preview") }
        else { status = gate.armed ? (gate.since == nil ? L("Nearby") : L("Weak signal")) : L("Move closer to arm") }
    }

    func reset() {
        gate = DistanceGate()
        display(false)
    }

    private func display(_ value: Bool) {
        let screens = NSScreen.screens
        guard dark != value || (value && shades.map(\.frame) != screens.map(\.frame)) else { return }
        for shade in shades { shade.orderOut(nil) }
        shades = []
        dark = value
        guard value else { return }
        for screen in screens {
            let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isOpaque = false
            w.hasShadow = false
            w.ignoresMouseEvents = true
            w.backgroundColor = .black
            w.alphaValue = CGFloat(min(90, max(10, config.opacity))) / 100
            w.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            w.setAccessibilityElement(false)
            w.orderFrontRegardless()
            shades.append(w)
        }
    }
}

struct DistanceSettings: View {
    @ObservedObject var desk: Workspace
    @ObservedObject var sensor: Proximity
    @Binding var config: ProximityOptions
    var body: some View {
        Section(L("Dim when away")) {
            Toggle(L("Dim when away"), isOn: $config.enabled)
                .disabled(!config.enabled && (config.address.isEmpty || (sensor.samples < 3 && !config.disconnect)))
            Menu {
                ForEach(sensor.choices) { device in
                    Button(device.title + (device.signal.map { " · \($0) dBm" } ?? "")) {
                        var next = ProximityOptions()
                        next.address = device.id
                        next.name = device.title
                        config = next
                    }
                }
            } label: { Text(config.name.isEmpty ? L("Select…") : config.name) }.disabled(sensor.choices.isEmpty)
            Button(sensor.searching ? L("Scanning…") : L("Find AirPods, Apple Watch or other devices")) {
                sensor.discover()
            }.disabled(sensor.searching)
            Text(L("Choose a named device. Apple Watch requires a visible, stable Bluetooth signal. No signal never means away."))
                .font(.caption).foregroundStyle(.secondary)
            if !sensor.status.isEmpty {
                Label(sensor.status + (sensor.reading.map { " · \($0) dBm" } ?? ""), systemImage: "antenna.radiowaves.left.and.right")
            }
            if !config.address.isEmpty {
                Stepper(L("Weak signal") + " · \(config.threshold) dBm", value: $config.threshold, in: -95 ... -45)
                Stepper(L("Delay") + " · \(config.delay) s", value: $config.delay, in: 10...120, step: 5)
                Stepper(L("Dimming") + " · \(config.opacity)%", value: $config.opacity, in: 10...90, step: 5)
                if !config.address.hasPrefix("ble:") {
                    Toggle(L("Also dim on disconnection"), isOn: $config.disconnect)
                }
                Text(L("Requires inactivity. Move the mouse or press a key to restore all displays."))
                    .font(.caption).foregroundStyle(.secondary)
                Button(L("Forget device")) { config = ProximityOptions() }
            }
        }
        .onAppear { sensor.configure(desk.distanceConfig, preview: true) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { event in
            if (event.object as? NSWindow)?.title == "TwinDial" { sensor.endPreview(desk.distanceConfig) }
        }
        .onDisappear { sensor.endPreview(desk.distanceConfig) }
    }
}
