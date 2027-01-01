import AppKit
import Combine
import Carbon.HIToolbox

extension Panel {
    var deskKey: String {
        if let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() {
            return CFUUIDCreateString(nil, uuid) as String
        }
        return "\(CGDisplayVendorNumber(id)):\(CGDisplayModelNumber(id)):\(CGDisplaySerialNumber(id))"
    }
}

private enum DeviceProbe {
    // Only list executable names. Never inspect command arguments.
    static func read(_ executable: String, _ arguments: [String]) -> Data? {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? bytes : nil
    }

    static func processes() -> Set<String>? {
        guard let data = read("/bin/ps", ["-x", "-o", "comm="]) else { return nil }
        return Set(String(decoding: data, as: UTF8.self).split(separator: "\n").map {
            URL(fileURLWithPath: $0.trimmingCharacters(in: .whitespaces)).lastPathComponent
        })
    }

    static func battery(_ name: String) -> String? {
        guard let data = read("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json", "-timeout", "6"]),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["SPBluetoothDataType"] as? [[String: Any]],
              let connected = list.first?["device_connected"] as? [[String: Any]] else { return nil }
        let records = connected.compactMap { $0[name] as? [String: Any] }
        guard records.count == 1, let info = records.first else { return nil }
        let labels = [("left", "L"), ("right", "R"), ("case", "▣"), ("main", "")]
        let parts = labels.compactMap { key, label -> String? in
            guard let raw = info["device_batteryLevel" + key.capitalized] as? String,
                  let value = Int(raw.filter(\.isNumber)), (0...100).contains(value) else { return nil }
            return label + " " + String(value) + "%"
        }
        return parts.isEmpty ? nil : parts.joined(separator: "  ")
    }
}

@MainActor
final class Workspace: ObservableObject {
    private static let key = "workspace.v1"
    let controls: Controls
    let awake: KeepAwake
    let updates = Updater()
    var audio: AudioOutputs { controls.audio }
    @Published var data: DeskData {
        didSet {
            if let bytes = try? JSONEncoder().encode(data) { UserDefaults.standard.set(bytes, forKey: Self.key) }
            awake.allowLocked = data.allowLocked
            if !data.allowLocked && awake.locked { awake.stop() }
            if oldValue.standard != data.standard { syncPanels() }
            if oldValue.profiles.map(\.hotkey) != data.profiles.map(\.hotkey) { bindKeys() }
            if oldValue.rules != data.rules || oldValue.automation != data.automation { previous = nil }
        }
    }
    @Published var section = 0
    @Published var last: UUID?
    @Published var message = ""
    @Published var inputs: [AudioOutput] = []
    @Published var input: AudioOutput?
    @Published var micMuted: Bool?
    @Published var battery = ""
    @Published var expanded = false
    @Published var language = UserDefaults.standard.string(forKey: "language") ?? "auto" {
        didSet { UserDefaults.standard.set(language, forKey: "language") }
    }
    var settings: () -> Void = {}
    private var previous: DeskSnapshot?
    private var applying: Task<Void, Never>?
    private var switchingInput: Task<Void, Never>?
    private var nextBattery = Date.distantPast
    private var lastDevice = ""
    private var bindings = Set<AnyCancellable>()
    private var hotkeys: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private static let signature: OSType = 0x5477446C

    init(_ controls: Controls, _ awake: KeepAwake) {
        self.controls = controls
        self.awake = awake
        let stored = UserDefaults.standard.data(forKey: Self.key)
        data = stored.flatMap { try? JSONDecoder().decode(DeskData.self, from: $0) } ?? DeskData()
        awake.allowLocked = data.allowLocked
        awake.preference = data.preferred
        awake.$preference.dropFirst().sink { [weak self] value in
            self?.data.preferred = value
        }.store(in: &bindings)
        controls.$panels.sink { [weak self] panels in
            guard let self else { return }
            for panel in panels { panel.extended = !self.data.standard.contains(panel.deskKey) }
        }.store(in: &bindings)
        controls.linked = { [weak self] in self?.data.linked == true }
        audio.$current.dropFirst().sink { [weak self] _ in
            self?.battery = ""
            self?.nextBattery = .distantPast
        }.store(in: &bindings)
        installKeys()
        refreshInputs()
        Task { [weak self] in
            while !Task.isCancelled {
                guard self != nil else { return }
                await self?.tick()
                try? await Task.sleep(for: .seconds(5), tolerance: .seconds(1))
            }
        }
    }

    private func installKeys() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard status == noErr, key.signature == 0x5477446C else { return OSStatus(eventNotHandledErr) }
            let desk = Unmanaged<Workspace>.fromOpaque(context).takeUnretainedValue()
            let number = Int(key.id)
            Task { @MainActor in
                if let p = desk.data.profiles.first(where: { $0.hotkey == number }) { desk.apply(p) }
            }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        bindKeys()
    }

    private func bindKeys() {
        for ref in hotkeys { UnregisterEventHotKey(ref) }
        hotkeys.removeAll()
        let codes = [kVK_ANSI_1,kVK_ANSI_2,kVK_ANSI_3,kVK_ANSI_4,kVK_ANSI_5,kVK_ANSI_6,kVK_ANSI_7,kVK_ANSI_8,kVK_ANSI_9]
        for p in data.profiles where (1...9).contains(p.hotkey) {
            var ref: EventHotKeyRef?
            let key = EventHotKeyID(signature: Self.signature, id: UInt32(p.hotkey))
            let status = RegisterEventHotKey(UInt32(codes[p.hotkey-1]), UInt32(cmdKey | optionKey), key,
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { hotkeys.append(ref) }
            else { message = L("Shortcut unavailable") }
        }
    }

    func syncPanels() {
        for panel in controls.panels {
            panel.extended = !data.standard.contains(panel.deskKey)
            if !panel.extended && panel.brightness < 0 { panel.setLight(0) }
        }
    }

    func refreshInputs() {
        let devices = AudioOutputInfo.inputs()
        let mic = AudioOutputInfo.input()
        let muted = mic.flatMap(AudioOutputInfo.inputMuted)
        if devices != inputs { inputs = devices }
        if mic != input { input = mic }
        if muted != micMuted { micMuted = muted }
    }

    func selectMic(_ mic: AudioOutput, mute: Bool? = nil) {
        guard AudioOutputInfo.selectInput(mic) else { message = L("Microphone unavailable"); return }
        switchingInput?.cancel()
        switchingInput = Task {
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            guard !awake.locked else { return }
            refreshInputs()
            guard input?.id == mic.id else { message = L("Microphone unavailable"); return }
            if let mute { setMic(mic, mute) }
        }
    }

    func setMic(_ mic: AudioOutput, _ mute: Bool) {
        if !AudioOutputInfo.muteInput(mic, mute) { message = L("Microphone unavailable") }
        refreshInputs()
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            refreshInputs()
            if input?.id == mic.id && micMuted != mute { message = L("Microphone unavailable") }
        }
    }

    func opened() {
        refreshInputs()
        guard data.showBattery, let current = audio.current, current.transport == .bluetooth else { battery = ""; return }
        guard current.id.uid != lastDevice || nextBattery < Date() else { return }
        nextBattery = Date().addingTimeInterval(60)
        lastDevice = current.id.uid
        Task {
            let result = await Task.detached(priority: .utility) { DeviceProbe.battery(current.name) }.value
            if audio.current?.id == current.id { battery = result ?? "" }
        }
    }

    private func tick() async {
        if data.automaticChecks { updates.scheduled(install: data.automaticInstall) }
        if expanded && data.showSound && data.showMic { refreshInputs() }
        guard data.automation, data.rules.contains(where: \.enabled), !awake.locked else {
            previous = nil
            return
        }
        let events = Set(data.rules.filter(\.enabled).map(\.trigger))
        var state = DeskSnapshot()
        if events.contains(.process) || events.contains(.exit) {
            guard let names = await Task.detached(priority: .utility, operation: { DeviceProbe.processes() }).value else { return }
            state.processes = names
        }
        let parts = Calendar.current.dateComponents([.hour,.minute], from: Date())
        state.minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        if events.contains(.app) || events.contains(.quit) {
            state.apps = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        }
        if events.contains(.ac) || events.contains(.battery) { state.ac = SessionLimit.pluggedIn }
        state.displays = Set(controls.panels.map(\.deskKey))
        state.audio = Set(audio.devices.map { $0.id.uid })
        defer { previous = state }
        guard let old = previous, !awake.locked, data.automation,
              let rule = data.rules.first(where: { $0.fires(previous: old, current: state) }),
              let profile = data.profiles.first(where: { $0.id == rule.profile }) else { return }
        apply(profile)
    }

    func capture() -> DeskProfile {
        refreshInputs()
        var p = DeskProfile(name: L("Profile") + " \(data.profiles.count + 1)")
        for panel in controls.panels where panel.route != .probing { p.lights[panel.deskKey] = panel.brightness }
        if let o = audio.current {
            p.output = o.id.uid
            if let index = o.displayIndex(in: controls.panels.map(\.name)) {
                p.volume = controls.panels[index].volume
            } else {
                p.volume = audio.level?.volume
                p.muted = audio.level?.muted
            }
        }
        p.input = input?.id.uid ?? ""
        p.micMuted = micMuted
        if awake.active {
            p.awake = awake.mode
            // A PID or a download is session-specific. Never turn it into an unlimited profile.
            p.duration = awake.limit == .none && !(awake.timed && awake.interval == .indefinitely)
                ? (awake.interval ?? .indefinitely) : .hour
        }
        return p
    }

    func apply(_ p: DeskProfile) {
        guard !awake.locked else { return }
        switchingInput?.cancel()
        applying?.cancel()
        last = p.id
        message = ""
        if let mode = p.awake { awake.start(p.duration, mode: mode) } else { awake.stop() }
        applying = Task {
            var pending = p.lights.filter { entry in controls.panels.contains { $0.deskKey == entry.key } }
            if pending.count != p.lights.count { message = L("Some devices are unavailable") }
            for _ in 0..<30 {
                guard !Task.isCancelled, !awake.locked else { return }
                let panels = controls.panels
                for item in panels where item.route != .probing {
                    let key = item.deskKey
                    guard let value = pending[key], panels.filter({ $0.deskKey == key }).count == 1 else { continue }
                    item.setLight(value)
                    pending[key] = nil
                }
                if pending.isEmpty { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            if !pending.isEmpty { message = L("Some devices are unavailable") }
            guard !Task.isCancelled, !awake.locked else { return }
            if !p.input.isEmpty {
                refreshInputs()
                if let mic = inputs.first(where: { $0.id.uid == p.input }) {
                    if input?.id != mic.id { selectMic(mic, mute: p.micMuted) }
                    else if let mute = p.micMuted, micMuted != mute { setMic(mic, mute) }
                } else { message = L("Some devices are unavailable") }
            }
            guard !p.output.isEmpty else { return }
            audio.refresh()
            guard let out = audio.devices.first(where: { $0.id.uid == p.output }) else {
                message = L("Some devices are unavailable"); return
            }
            audio.select(out)
            for _ in 0..<34 where audio.pending != nil {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
            }
            guard !awake.locked, !Task.isCancelled, audio.canControl(out) else { return }
            if let index = out.displayIndex(in: controls.panels.map(\.name)) {
                if let v = p.volume { controls.panels[index].setSound(v) }
            } else {
                if let v = p.volume { audio.setVolume(v, for: out) }
                if let mute = p.muted, let actual = audio.level?.muted, mute != actual { audio.toggleMute(for: out) }
            }
        }
    }
}
