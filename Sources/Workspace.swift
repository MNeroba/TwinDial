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
    let proximity = Proximity()
    var settingUpDistance = false {
        didSet { updateDistance() }
    }
    var distanceConfig: ProximityOptions {
        var next = data.preferences.dimming
        if !data.automation || pausedUntil != nil || awake.locked || settingUpDistance { next.enabled = false }
        return next
    }
    func updateDistance() {
        proximity.configure(distanceConfig, preview: proximity.preview && !awake.locked && !settingUpDistance && distanceConfig.enabled)
    }
    private var saveTask: Task<Void, Never>?
    func flush() {
        saveTask?.cancel()
        do { try DeskStore.save(data, to: .standard) }
        catch { message = L("Settings could not be saved") }
    }
    let controls: Controls
    let awake: KeepAwake
    let updates = Updater()
    var audio: AudioOutputs { controls.audio }
    @Published var data: DeskData {
        didSet {
            #if !INTERFACE_TEST
            saveTask?.cancel()
            saveTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                self?.flush()
            }
            if oldValue.automaticChecks != data.automaticChecks || oldValue.automaticInstall != data.automaticInstall {
                if !data.automaticChecks || !data.automaticInstall { updates.discard() }
            }
            updateDistance()
            #endif
            awake.allowLocked = data.allowLocked
            if !data.allowLocked && awake.locked { awake.stop() }
            if oldValue.options != data.options {
                configure()
                if !oldValue.preferences.remember && data.preferences.remember { rememberCurrentLevel() }
                if oldValue.preferences.muteKey != data.preferences.muteKey { bindKeys() }
                if (!oldValue.preferences.notify && data.preferences.notify) ||
                    (!oldValue.preferences.lowAlert && data.preferences.lowAlert) { Notices.authorize() }
            }

            if oldValue.standard != data.standard { syncPanels() }
            if oldValue.profiles.map(\.hotkey) != data.profiles.map(\.hotkey) { bindKeys() }
            if oldValue.rules != data.rules || oldValue.automation != data.automation {
                previous = nil
                recheck = true
                held = held.filter { id in
                    guard let prior = oldValue.rules.first(where: { $0.id == id }) else { return false }
                    return data.rules.contains(prior)
                }
                if !data.automation || !data.rules.contains(where: \.enabled) { endAutomation() }
            }
        }
    }
    let meter = MicMeter()
    @Published var gain: Float?
    @Published var pinned = false
    @Published var pausedUntil: Date?
    @Published var history: [String] = []
    private var recheck = true
    @Published private(set) var held = Set<UUID>()
    @Published private(set) var activeRule: UUID?
    @Published private(set) var snapshot: DeskSnapshot?
    @Published private(set) var switchingProfile = false
    @Published private(set) var partial = false
    @Published private(set) var modified = false
    private var expected: DeskProfile?
    private var lastManual = Date.distantPast
    private var manualChoice: Task<Void, Never>?
    private var manualOutput = false
    private var manualInput = false
    private var manualLights = Set<String>()
    private var manualSound = false
    private var request = UUID()
    private var automaticRequest = false
    private var names = Set<String>()
    private var warned = Set<String>()
    private var lastOutput: AudioOutput.ID?
    private var audioTask: Task<Void, Never>?
    private var smartTask: Task<Void, Never>?
    private var preferredTask: Task<Void, Never>?
    private var profileOutput: String?
    private var profileInput: String?
    private var restoredVolume = false
    private var volumes = UserDefaults.standard.dictionary(forKey: "volume.v1") as? [String: Float] ?? [:]
    private var volumeObservers = Set<AnyCancellable>()
    private var memorySave: Task<Void, Never>?

    private struct Saved {
        let rule: DeskRule
        var state: DeskProfile
        var target: DeskProfile
        var awakeRevision: Int
        let highlighted: UUID?
        var deadline: Date?
        var limit: SessionLimit
    }
    private var stack: [Saved] = []

    private func configure() {
        let options = data.preferences
        awake.adaptiveActivity = options.adaptiveActivity == true
        awake.chooseInterface = options.interface == DeskOptions.autoInterface
        awake.networkInterface = awake.chooseInterface ? "" : options.interface ?? ""
        awake.batteryFloor = options.protect ? options.floor : 0
        awake.cpuThreshold = options.cpu
        awake.networkThreshold = options.network
        awake.idleSeconds = options.grace
        awake.downloadFolders = options.folders.map { URL(fileURLWithPath: $0) }
        controls.hud.scale = CGFloat(options.hudScale) / 100
        controls.hud.position = options.hudPosition
        controls.hud.delay = options.hudDelay * 100
        awake.checkBattery()
    }

    private func watchVolumes(_ panels: [Panel]) {
        volumeObservers.removeAll()
        for panel in panels {
            panel.$volume.removeDuplicates().sink { [weak self, weak panel] value in
                guard let self, let panel, let out = self.audio.current,
                      let i = out.displayIndex(in: panels.map(\.name)), panels[i] === panel else { return }
                self.levelChanged(value, output: out, panel: panel)
            }.store(in: &volumeObservers)
        }
    }

    private func rememberCurrentLevel() {
        guard let output = audio.current else { return }
        if let index = output.displayIndex(in: controls.panels.map(\.name)) {
            remember(controls.panels[index].volume, for: output)
        } else { remember(audio.level?.volume, for: output) }
    }

    private func watchAudio() {
        names = Set(audio.devices.map { $0.id.uid })
        lastOutput = audio.current?.id
        restoredVolume = false
        if let out = audio.current, !out.transport.isDisplay { levelChanged(audio.level?.volume, output: out) }
        audio.$devices.dropFirst().sink { [weak self] devices in
            guard let self else { return }
            let next = Set(devices.map { $0.id.uid })
            let changed = next.symmetricDifference(self.names)
            self.names = next
            self.warned.formIntersection(next)
            guard !changed.isDisjoint(with: self.data.preferences.priority) else { return }
            self.preferredTask?.cancel()
            self.preferredTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                guard let self, !self.awake.locked, !self.switchingProfile, Date().timeIntervalSince(self.lastManual) > 30,
                      let id = self.data.preferences.priority.first(where: { self.names.contains($0) }),
                      let out = self.audio.devices.first(where: { $0.id.uid == id }) else { return }
                self.audio.select(out)
            }
        }.store(in: &bindings)
        audio.$current.dropFirst().sink { [weak self] out in
            guard let self, self.lastOutput != out?.id else { return }
            self.lastOutput = out?.id
            if !self.switchingProfile { self.manualInput = false }
            self.battery = ""
            self.nextBattery = .distantPast
            self.restoredVolume = out != nil && self.profileOutput == out?.id.uid
            self.audioTask?.cancel()
            self.smartTask?.cancel()
            guard let out else { return }
            self.audioTask = Task { [weak self] in
                guard let self, self.audio.current?.id == out.id else { return }
                if let i = out.displayIndex(in: self.controls.panels.map(\.name)) {
                    let panel = self.controls.panels[i]
                    self.levelChanged(panel.volume, output: out, panel: panel)
                } else { self.levelChanged(self.audio.level?.volume, output: out) }
                if self.panelVisible() || self.data.preferences.lowAlert { self.refreshBattery() }
            }
            let preferred = self.data.preferences.perDevice?[out.id.uid]?.input ??
                (out.transport == .bluetooth ? self.data.preferences.smartMic : "")
            if !preferred.isEmpty && self.profileInput == nil && !self.manualInput {
                self.smartTask = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(900)) } catch { return }
                    guard let self, self.audio.current?.id == out.id, !self.awake.locked,
                          self.profileInput == nil, !self.manualInput else { return }
                    self.refreshInputs()
                    let selected = preferred == DeskOptions.builtInMic
                        ? self.inputs.first(where: { $0.transport == .builtIn })
                        : self.inputs.first(where: { $0.id.uid == preferred })
                    if let mic = selected,
                       self.input?.id != mic.id,
                       self.micMuted != true || AudioOutputInfo.inputMuted(mic) == true {
                        self.selectMic(mic, manual: false)
                    }
                }
            }
        }.store(in: &bindings)
        audio.$level.dropFirst().sink { [weak self] level in
            guard let self, let out = self.audio.current, !out.transport.isDisplay, self.restoredVolume, !self.switchingProfile else { return }
            self.remember(level?.volume, for: out)
        }.store(in: &bindings)
    }

    private func levelChanged(_ value: Float?, output: AudioOutput, panel: Panel? = nil) {
        guard let value, audio.current?.id == output.id, !awake.locked else { return }
        guard !restoredVolume else { if !switchingProfile { remember(value, for: output) }; return }
        guard audio.canControl(output), !switchingProfile, !restoring else { return }
        let options = data.preferences
        let cap = options.limit(for: output.id.uid, headphones: output.transport == .bluetooth || output.transport == .headphones)
        let target = min(cap, options.remember ? volumes[output.id.uid] ?? value : value)
        if abs(target - value) <= 0.01 {
            restoredVolume = true
            remember(value, for: output)
            return
        }
        restoring = true
        Task { [weak self, weak panel] in
            guard let self else { return }
            defer { self.restoring = false }
            guard self.audio.canControl(output), !self.awake.locked, !self.switchingProfile else { return }
            if let panel { panel.setSound(target) }
            else { self.audio.setVolume(target, for: output) }
            try? await Task.sleep(for: .milliseconds(450))
            guard self.audio.canControl(output), !self.switchingProfile else { return }
            self.audio.refresh()
            let actual = panel == nil ? self.audio.level?.volume : panel?.volume
            if let actual, abs(actual - target) < 0.036 {
                self.remember(actual, for: output)
            } else { self.message = L("Volume unconfirmed") }
            self.restoredVolume = true
        }
    }
    private var restoring = false

    private func remember(_ value: Float?, for output: AudioOutput) {
        guard data.preferences.remember, let value, volumes[output.id.uid] != value else { return }
        volumes[output.id.uid] = value
        memorySave?.cancel()
        memorySave = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            self?.saveVolumes()
        }
    }

    func saveVolumes() { UserDefaults.standard.set(volumes, forKey: "volume.v1") }

    func toggleMic() {
        refreshInputs()
        guard let input, let micMuted else { message = L("Microphone unavailable"); return }
        setMic(input, !micMuted)
    }

    func setGain(_ value: Float, for mic: AudioOutput) {
        if AudioOutputInfo.setInputLevel(value, for: mic) { gain = value }
        else { message = L("Microphone unavailable"); refreshInputs() }
    }

    func pause(_ minutes: Int) {
        pausedUntil = minutes > 0 ? Date().addingTimeInterval(Double(minutes * 60)) : nil
        previous = nil
        updateDistance()
        recheck = minutes == 0
        log(minutes == 0 ? L("Resumed") : L("Paused"))
    }

    func wakeUp() {
        previous = nil
        proximity.reset()
        updateDistance()
        recheck = data.preferences.wake
    }

    private func log(_ event: String) {
        history.insert(Date().formatted(date: .omitted, time: .standard) + "   " + event, at: 0)
        if history.count > 50 { history.removeLast() }
    }

    @Published var welcome = false
    @Published var editRequest: DeskProfile?
    @Published var deleteRequest: DeskProfile?
    @Published var section = 0
    @Published var last: UUID?
    @Published var message = ""
    @Published var inputs: [AudioOutput] = []
    @Published var input: AudioOutput?
    @Published var micMuted: Bool?
    @Published var battery = ""
    var panelVisible: () -> Bool = { false }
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
        #if INTERFACE_TEST
        data = DeskData()
        return
        #else
        let first = UserDefaults.standard.data(forKey: DeskStore.legacy) == nil &&
            UserDefaults.standard.data(forKey: DeskStore.key) == nil && !UserDefaults.standard.bool(forKey: "intro.v1")
        let loaded = DeskStore.load(.standard)
        var initial = loaded.0
        if first {
            initial.preferences.adaptiveActivity = true
            initial.preferences.interface = DeskOptions.autoInterface
        }
        data = initial
        welcome = first
        proximity.displays.controls = controls
        proximity.displays.onApplied = { [weak self] name, hardware in
            self?.proximity.recordEvent(name + " · " + L(hardware ? "Hardware dimmed" : "Software shade"))
        }
        proximity.displays.onFailure = { [weak self] name in
            self?.proximity.recordEvent(name + " · " + L("Check display brightness"))
            self?.message = name + " · " + L("Check display brightness")
        }
        proximity.saveCalibration = { [weak self] id, result in
            guard let self, self.data.preferences.dimming.address == id else { return }
            self.data.preferences.dimming.apply(result)
            self.flush()
        }
        if loaded.1 { message = L("Settings recovery used. Check profiles.") }
        updateDistance()
        controls.onManual = { [weak self] panel, sound in
            if sound { self?.touchSound() } else { self?.touchLight(panel) }
        }
        awake.allowLocked = data.allowLocked
        controls.$panels.sink { [weak self] panels in
            guard let self else { return }
            self.watchVolumes(panels)
            for panel in panels { panel.extended = !self.data.standard.contains(panel.deskKey) }
        }.store(in: &bindings)
        controls.absoluteLink = { [weak self] in self?.data.preferences.absoluteLink == true }
        controls.linked = { [weak self] in self?.data.linked == true }
        configure()
        watchAudio()
        awake.completion = { [weak self] reason in
            if self?.data.preferences.notify == true { Notices.send(reason) }
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.publisher(for: name)
                .sink { [weak self] _ in
                    self?.proximity.endPreview(ProximityOptions())
                }.store(in: &bindings)
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            NSWorkspace.shared.notificationCenter.publisher(for: name)
                .sink { [weak self] _ in self?.updateDistance() }.store(in: &bindings)
        }
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.proximity.reset() }.store(in: &bindings)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in Task { @MainActor in self?.wakeUp() } }.store(in: &bindings)
        awake.$locked.dropFirst().sink { [weak self] locked in
            if locked {
                self?.meter.stop()
                self?.previous = nil
                self?.applying?.cancel()
                self?.switchingInput?.cancel()
                self?.proximity.endPreview(ProximityOptions())
            } else { self?.recheck = true }
            Task { @MainActor in self?.updateDistance() }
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
        #endif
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
                if number == 10 { if !desk.awake.locked { desk.toggleMic() }; return }
                if let p = desk.data.profiles.first(where: { $0.hotkey == number }) { desk.apply(p) }
            }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        bindKeys()
    }

    private func bindKeys() {
        for ref in hotkeys { UnregisterEventHotKey(ref) }
        hotkeys.removeAll()
        if data.preferences.muteKey {
            var ref: EventHotKeyRef?
            let key = EventHotKeyID(signature: Self.signature, id: 10)
            let status = RegisterEventHotKey(UInt32(kVK_ANSI_M), UInt32(controlKey | optionKey), key,
                                            GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { hotkeys.append(ref) }
            else { message = L("Shortcut unavailable") }
        }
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
        if mic != input { meter.stop(); input = mic }
        let level = mic.flatMap(AudioOutputInfo.inputLevel)
        if level != gain { gain = level }
        if muted != micMuted { micMuted = muted }
    }

    func selectMic(_ mic: AudioOutput, mute: Bool? = nil, manual: Bool = true) {
        if manual { touchInput() }
        smartTask?.cancel()
        meter.stop()
        guard AudioOutputInfo.selectInput(mic) else { message = L("Microphone unavailable"); return }
        switchingInput?.cancel()
        switchingInput = Task {
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            guard !awake.locked else { return }
            refreshInputs()
            guard input?.id == mic.id else { message = L("Microphone unavailable"); return }
            if let mute { setMic(mic, mute, manual: false) }
        }
    }

    private var muteRevision = 0
    func setMic(_ mic: AudioOutput, _ mute: Bool, manual: Bool = true) {
        if manual { touchInput() }
        muteRevision += 1
        let revision = muteRevision
        if !AudioOutputInfo.muteInput(mic, mute) { message = L("Microphone unavailable") }
        refreshInputs()
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            refreshInputs()
            guard revision == muteRevision else { return }
            let confirmed = input?.id == mic.id && micMuted == mute
            if !confirmed { message = L("Microphone unavailable") }
            if manual { controls.hud.microphone(mic.name, muted: confirmed ? mute : nil) }
        }
    }

    func opened() {
        refreshInputs()
        refreshBattery()
    }

    private func refreshBattery() {
        guard data.showBattery || data.preferences.lowAlert, let current = audio.current, current.transport == .bluetooth else { battery = ""; return }
        guard current.id.uid != lastDevice || nextBattery < Date() else { return }
        nextBattery = Date().addingTimeInterval(60)
        lastDevice = current.id.uid
        Task {
            let result = await Task.detached(priority: .utility) { DeviceProbe.battery(current.name) }.value
            guard audio.current?.id == current.id else { return }
            battery = result ?? ""
            let levels = battery.split(separator: "%").compactMap { Int($0.filter(\.isNumber)) }
            guard data.preferences.lowAlert, let low = levels.min() else { return }
            if low <= data.preferences.lowCharge {
                if warned.insert(current.id.uid).inserted {
                    Notices.send(L("Low battery") + " · " + current.name + " · " + battery)
                }
            } else if low >= data.preferences.lowCharge + 5 { warned.remove(current.id.uid) }
        }
    }

    private func tick() async {
        if data.automaticChecks { updates.scheduled(install: data.automaticInstall) }
        awake.checkBattery()
        if data.preferences.lowAlert && !awake.locked { refreshBattery() }
        if !restoredVolume, let output = audio.current {
            if let i = output.displayIndex(in: controls.panels.map(\.name)) {
                let panel = controls.panels[i]
                levelChanged(panel.volume, output: output, panel: panel)
            } else if !output.transport.isDisplay { levelChanged(audio.level?.volume, output: output) }
        }
        if let until = pausedUntil, until <= Date() { pause(0) }
        if let expected, !awake.locked, !switchingProfile, !modified, !partial {
            modified = changed(expected, current: capture())
        }
        if (panelVisible() && data.showSound && data.showMic) || (section == SettingsPane.routing.rawValue && NSApp.isActive) { refreshInputs() }
        guard (section == 2 && NSApp.isActive) || (pausedUntil == nil && data.automation && data.rules.contains(where: \.enabled) && !awake.locked) else {
            previous = nil
            return
        }
        let rules = data.rules.filter(\.enabled)
        let inspect = section == 2 && NSApp.isActive
        let events = Set((inspect ? data.rules : rules).flatMap(\.conditions).map(\.trigger))
        var state = DeskSnapshot()
        if !events.isDisjoint(with: [.process, .exit, .alive, .stopped]) {
            guard let names = await Task.detached(priority: .utility, operation: { DeviceProbe.processes() }).value else { return }
            state.processes = names
        }
        let parts = Calendar.current.dateComponents([.hour,.minute,.weekday], from: Date())
        state.weekday = parts.weekday ?? 1
        state.minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        if !events.isDisjoint(with: [.app, .quit, .running, .absent]) {
            state.apps = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        }
        if events.contains(.low) { state.charge = ActivitySample.charge }
        if !events.isDisjoint(with: [.ac, .battery, .mains, .unplugged]) || events.contains(.low) { state.ac = SessionLimit.pluggedIn }
        state.displays = Set(controls.panels.map(\.deskKey))
        state.audio = Set(audio.devices.map { $0.id.uid })
        snapshot = state
        guard !awake.locked, data.automation, pausedUntil == nil, data.rules.filter(\.enabled) == rules else { return }
        evaluate(state)
    }

    func touchLight(_ panel: Panel) {
        manualLights.insert(panel.deskKey)
        for i in stack.indices { stack[i].state.lights[panel.deskKey] = nil }
        if expected?.lights[panel.deskKey] != nil { modified = true }
    }
    func touchSound() {
        restoredVolume = true
        manualSound = true
        for i in stack.indices { stack[i].state.clearAudio() }
        if expected?.output.isEmpty == false { modified = true }
    }
    func chooseOutput(_ out: AudioOutput) {
        preferredTask?.cancel()
        lastManual = Date()
        manualOutput = true
        touchSound()
        manualChoice?.cancel()
        manualChoice = Task {
            for _ in 0..<35 where audio.pending != nil {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            guard !awake.locked, manualOutput else { return }
            audio.select(out)
        }
    }
    func touchInput() {
        manualInput = true
        switchingInput?.cancel()
        smartTask?.cancel()
        for i in stack.indices { stack[i].state.clearInput() }
        if expected?.input.isEmpty == false { modified = true }
    }

    private func changed(_ p: DeskProfile, current: DeskProfile) -> Bool {
        if p.changesAwake && p.awake != current.awake { return true }
        if !p.output.isEmpty && (p.output != current.output || (p.muted != nil && p.muted != current.muted)
            || (p.volume.map { abs($0 - (current.volume ?? -1)) > 0.036 } ?? false)) { return true }
        if !p.input.isEmpty && (p.input != current.input || (p.micMuted != nil && p.micMuted != current.micMuted)) { return true }
        return p.lights.contains { abs($0.value - (current.lights[$0.key] ?? -2)) > 0.036 }
    }

    private func restore(_ saved: Saved) {
        let current = capture(), target = saved.target
        var prior = saved.state
        prior.lights = prior.lights.filter { key, _ in
            guard let v = current.lights[key], let expected = target.lights[key] else { return false }
            return abs(v - expected) < 0.036
        }
        if current.output != target.output { prior.clearAudio() }
        if let v = target.volume, abs(v - (current.volume ?? -1)) > 0.036 { prior.volume = nil }
        if let m = target.muted, m != current.muted { prior.muted = nil }
        if prior.output == current.output && prior.volume == nil && prior.muted == nil { prior.clearAudio() }
        if current.input != target.input || (target.micMuted != nil && current.micMuted != target.micMuted) {
            prior.clearInput()
        }
        if awake.revision != saved.awakeRevision { prior.leaveAwake = true }
        if saved.deadline.map({ $0 <= Date() }) == true { prior.awake = nil }
        prior.seconds = nil
        prior.name = data.profiles.first(where: { $0.id == saved.highlighted })?.name ?? L("Restored")
        apply(prior, automatic: true, end: saved.deadline, limit: saved.limit)
        last = saved.highlighted
        expected = data.profiles.first { $0.id == last }
        log(L("Restored") + " · " + (expected?.name ?? L("Profile")))
    }

    // When multiple layers end in the same tick, combine disjoint fields.
    // The topmost writer supplies the expected value, the oldest supplies the baseline.
    private func unwind(keeping ids: Set<UUID>) -> Saved? {
        guard let last = stack.last, !ids.contains(last.rule.id) else { return nil }
        var result = stack.removeLast()
        while let older = stack.last, !ids.contains(older.rule.id) {
            var next = stack.removeLast()
            next.state.lights.merge(result.state.lights) { oldest, _ in oldest }
            next.target.lights.merge(result.target.lights) { _, latest in latest }
            if next.state.output.isEmpty {
                next.state.output = result.state.output
                next.state.volume = result.state.volume
                next.state.muted = result.state.muted
            }
            if !result.target.output.isEmpty {
                next.target.output = result.target.output
                next.target.volume = result.target.volume
                next.target.muted = result.target.muted
            }
            if next.state.input.isEmpty {
                next.state.input = result.state.input
                next.state.micMuted = result.state.micMuted
            }
            if !result.target.input.isEmpty {
                next.target.input = result.target.input
                next.target.micMuted = result.target.micMuted
            }
            if !next.state.changesAwake && result.state.changesAwake {
                next.state.leaveAwake = false
                next.state.awake = result.state.awake
                next.state.duration = result.state.duration
                next.deadline = result.deadline
                next.limit = result.limit
            }
            if result.target.changesAwake { next.awakeRevision = result.awakeRevision }
            result = next
        }
        return result
    }

    private func endAutomation() {
        held = []
        activeRule = nil
        if let saved = unwind(keeping: []), !awake.locked { restore(saved) }
        else if automaticRequest { applying?.cancel() }
        stack.removeAll()
    }

    func evaluate(_ state: DeskSnapshot) {
        guard !awake.locked, data.automation, pausedUntil == nil else { return }
        let rules = data.rules.filter(\.enabled)
        let candidates = DeskRule.contenders(rules, held: held, previous: previous, current: state, recheck: recheck)
        let priorHeld = held
        held = candidates.first?.momentary == true ? [] : Set(candidates.filter { !$0.momentary }.map(\.id))
        previous = state
        recheck = false
        let winner = candidates.first
        for skipped in candidates.dropFirst() where !priorHeld.contains(skipped.id) {
            log((data.profiles.first { $0.id == skipped.profile }?.name ?? "") + " · " + L("Lower priority"))
        }
        if let winner, activeRule == winner.id {
            if let prior = stack.last, prior.rule.id == winner.id, prior.rule != winner {
                stack.removeLast()
            } else { return }
        }
        activeRule = winner?.id
        if let undo = unwind(keeping: held) {
            if winner == nil || winner?.id == stack.last?.rule.id {
                restore(undo)
                if !stack.isEmpty { stack[stack.count - 1].awakeRevision = awake.revision }
                return
            }
            // Transfer the old baseline into the incoming operation (one hardware request).
            stack.append(undo)
        }
        guard let rule = winner, let p = data.profiles.first(where: { $0.id == rule.profile }) else { return }
        var plan = p
        var baseline = capture()
        var highlighted = last
        var deadline = awake.endDate
        var limit = awake.limit
        if let old = stack.last, !held.contains(old.rule.id) {
            stack.removeLast()
            for (key, v) in old.state.lights where abs((baseline.lights[key] ?? -2) - (old.target.lights[key] ?? 2)) < 0.036 {
                baseline.lights[key] = v
                if plan.lights[key] == nil { plan.lights[key] = v }
            }
            if !old.state.output.isEmpty && baseline.output == old.target.output &&
                (old.target.volume.map { abs($0 - (baseline.volume ?? -1)) < 0.036 } ?? true) &&
                (old.target.muted == nil || old.target.muted == baseline.muted) {
                baseline.output = old.state.output
                baseline.volume = old.state.volume
                baseline.muted = old.state.muted
                if plan.output.isEmpty { plan.output = baseline.output; plan.volume = baseline.volume; plan.muted = baseline.muted }
            }
            if !old.state.input.isEmpty && baseline.input == old.target.input &&
                (old.target.micMuted == nil || old.target.micMuted == baseline.micMuted) {
                baseline.input = old.state.input
                baseline.micMuted = old.state.micMuted
                if plan.input.isEmpty { plan.input = baseline.input; plan.micMuted = baseline.micMuted }
            }
            if old.state.changesAwake && awake.revision == old.awakeRevision {
                deadline = old.deadline
                limit = old.limit
                baseline.awake = old.deadline.map { $0 <= Date() } == true ? nil : old.state.awake
                if !p.changesAwake { plan.leaveAwake = false; plan.awake = baseline.awake; plan.duration = old.state.duration }
            }
            highlighted = old.highlighted
        }
        if rule.reversible {
            stack.append(Saved(rule: rule, state: p.previousValues(in: baseline), target: p,
                               awakeRevision: awake.revision, highlighted: highlighted, deadline: deadline, limit: limit))
        } else { stack.removeAll() }
        log(p.name + " · " + rule.conditions.filter { $0.matches(state) }.map { L($0.trigger.rawValue) }.joined(separator: ", ") + " · " + String(rule.rank))
        apply(plan, automatic: true, end: p.changesAwake ? nil : deadline, limit: p.changesAwake ? .none : limit)
        if !stack.isEmpty { stack[stack.count - 1].awakeRevision = awake.revision }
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
            p.duration = awake.interval ?? .indefinitely
            if let end = awake.endDate { p.seconds = max(1, Int(end.timeIntervalSinceNow.rounded())) }
            if awake.limit != .none { p.leaveAwake = true }
        }
        return p
    }

    func apply(_ p: DeskProfile, automatic: Bool = false, end: Date? = nil, limit: SessionLimit = .none) {
        guard !awake.locked else { return }
        switchingInput?.cancel()
        applying?.cancel()
        if !automatic {
            activeRule = nil
            held = []
            stack.removeAll()
            lastManual = Date()
        }
        automaticRequest = automatic
        request = UUID()
        let token = request
        preferredTask?.cancel()
        smartTask?.cancel()
        manualInput = false
        manualChoice?.cancel()
        manualOutput = false
        manualSound = false
        manualLights = []
        switchingProfile = true
        partial = false
        modified = false
        expected = p
        profileInput = p.input.isEmpty ? nil : p.input
        profileOutput = p.volume == nil ? nil : p.output
        last = p.id
        message = ""
        if p.changesAwake {
            if let mode = p.awake {
                let until = end ?? p.seconds.map { Date().addingTimeInterval(Double($0)) }
                awake.start(limit == .none ? p.duration : .indefinitely, mode: mode, limit: limit, until: until)
                if awake.error != nil || awake.mode != mode || !awake.active { problem(L("Keep Awake")) }
            } else {
                awake.stop()
                if awake.active { problem(L("Keep Awake")) }
            }
        }
        applying = Task {
            defer {
                if token == request {
                    profileInput = nil
                    profileOutput = nil
                    switchingProfile = false
                    if !Task.isCancelled {
                        if partial { log(p.name + " · " + L("Partially applied") + " · " + message) }
                        else if !p.lights.isEmpty || !p.output.isEmpty || !p.input.isEmpty { log(p.name + " · " + L("Applied")) }
                    }
                }
            }
            guard !Task.isCancelled, !awake.locked else { return }
            // Independent readiness: a sleeping display must not delay audio or mute.
            async let video: Void = applyLights(p)
            async let output: Void = applyOutput(p, automatic: automatic)
            await applyInput(p, automatic: automatic)
            _ = await (video, output)
        }
    }

    private func problem(_ detail: String) {
        partial = true
        message = message.isEmpty ? detail : message + " · " + detail
    }

    private func applyLights(_ p: DeskProfile) async {
        var pending = p.lights
        var sent = [String: ObjectIdentifier]()
        for step in 0..<76 {
            guard !Task.isCancelled, !awake.locked else { return }
            let panels = controls.panels
            for (key, target) in pending {
                if manualLights.contains(key) { pending[key] = nil; continue }
                let matches = panels.filter { $0.deskKey == key }
                guard matches.count == 1, let panel = matches.first, panel.route != .probing else { continue }
                if panel.route == .dim && step < 70 { continue }
                guard target >= panel.floor else {
                    pending[key] = nil
                    problem(panel.name + " · " + L("Extra Dim"))
                    continue
                }
                if sent[key] != ObjectIdentifier(panel) {
                    panel.setLight(target)
                    sent[key] = ObjectIdentifier(panel)
                }
                if panel.lightSettled && abs(panel.brightness - target) < 0.036 { pending[key] = nil }
            }
            if pending.isEmpty { return }
            try? await Task.sleep(for: .milliseconds(200))
        }
        if !Task.isCancelled { problem(L("Some devices are unavailable") + " · " + L("Brightness")) }
    }

    private func applyInput(_ p: DeskProfile, automatic: Bool) async {
        guard !p.input.isEmpty else { return }
        var selected = false
        for _ in 0..<60 {
            guard !Task.isCancelled, !awake.locked, !manualInput else { return }
            refreshInputs()
            if let mic = inputs.first(where: { $0.id.uid == p.input }) {
                if input?.id == mic.id {
                    guard let mute = p.micMuted, micMuted != mute else { return }
                    guard mute || !automatic || p.allowUnmute == true, micMuted != nil else {
                        problem(L("Microphone unchanged")); return
                    }
                    setMic(mic, mute, manual: false)
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled, !manualInput else { return }
                    refreshInputs()
                    if input?.id != mic.id || micMuted != mute { problem(L("Microphone unavailable")) }
                    return
                }
                if !selected {
                    if automatic && micMuted == true && AudioOutputInfo.inputMuted(mic) != true && p.allowUnmute != true {
                        problem(L("Microphone unchanged")); return
                    }
                    meter.stop()
                    selected = AudioOutputInfo.selectInput(mic)
                    if !selected { break }
                }
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
        if !Task.isCancelled { problem(L("Microphone unavailable")) }
    }

    private func applyOutput(_ p: DeskProfile, automatic: Bool) async {
        guard !p.output.isEmpty else { return }
        let switched = audio.current?.id.uid != p.output
        var requested = false
        for i in 0..<76 {
            guard !Task.isCancelled, !awake.locked, !manualOutput else { return }
            if i % 5 == 0 { audio.refresh() }
            if audio.pending == nil, let out = audio.devices.first(where: { $0.id.uid == p.output }) {
                if !requested {
                    requested = true
                    audio.select(out)
                }
                guard audio.canControl(out) || audio.pending != nil else { break }
                if audio.canControl(out) {
                    if manualSound { return }
                    if out.transport.isDisplay {
                        if p.volume == nil { return }
                        if let index = out.displayIndex(in: controls.panels.map(\.name)), let value = p.volume {
                            let cap = data.preferences.limit(for: p.output, headphones: false)
                            let v = (switched || automatic) ? min(value, cap) : value
                            expected?.volume = v
                            if !stack.isEmpty && stack.last?.target.id == p.id { stack[stack.count - 1].target.volume = v }
                            let panel = controls.panels[index]
                            if !panel.checkingSound && panel.volume != nil {
                                panel.setSound(v)
                                for _ in 0..<30 where !panel.soundSettled {
                                    try? await Task.sleep(for: .milliseconds(100))
                                    guard !Task.isCancelled, !manualSound, !awake.locked else { return }
                                }
                                if !panel.soundSettled || abs((panel.volume ?? -1) - v) > 0.036 { problem(L("Volume unconfirmed")) }
                                else { remember(v, for: out) }
                                return
                            }
                        }
                    } else if audio.level != nil || (p.volume == nil && p.muted == nil) {
                        if let v = p.volume {
                            let cap = data.preferences.limit(for: p.output, headphones: out.transport == .bluetooth || out.transport == .headphones)
                            let target = (switched || automatic) ? min(v, cap) : v
                            expected?.volume = target
                            if !stack.isEmpty && stack.last?.target.id == p.id { stack[stack.count - 1].target.volume = target }
                            audio.setVolume(target, for: out)
                            try? await Task.sleep(for: .milliseconds(300))
                            guard !Task.isCancelled, !manualSound, !awake.locked else { return }
                            audio.refresh()
                            if !audio.canControl(out) || abs((audio.level?.volume ?? -1) - target) > 0.036 {
                                problem(L("Volume unconfirmed"))
                            } else { remember(target, for: out) }
                        }
                        if let mute = p.muted, mute != audio.level?.muted, audio.canControl(out) {
                            audio.toggleMute(for: out)
                            try? await Task.sleep(for: .milliseconds(300))
                            guard !Task.isCancelled, !manualSound else { return }
                            audio.refresh()
                            if !audio.canControl(out) || audio.level?.muted != mute { problem(L("The device did not confirm mute.")) }
                        }
                        return
                    }
                }
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
        if !Task.isCancelled { problem(L("Audio output") + " · " + L("Unconfirmed")) }
    }
}
