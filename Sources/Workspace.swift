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
            #if !INTERFACE_TEST
            if let bytes = try? JSONEncoder().encode(data) { UserDefaults.standard.set(bytes, forKey: Self.key) }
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
            if !data.automation || !data.rules.contains(where: \.enabled) { stack.removeAll() }
            if oldValue.standard != data.standard { syncPanels() }
            if oldValue.profiles.map(\.hotkey) != data.profiles.map(\.hotkey) { bindKeys() }
            if oldValue.rules != data.rules || oldValue.automation != data.automation { previous = nil }
        }
    }
    let meter = MicMeter()
    @Published var gain: Float?
    @Published var pinned = false
    @Published var pausedUntil: Date?
    @Published var history: [String] = []
    private var recheck = false
    private var names = Set<String>()
    private var warned = Set<String>()
    private var lastOutput: AudioOutput.ID?
    private var audioTask: Task<Void, Never>?
    private var smartTask: Task<Void, Never>?
    private var preferredTask: Task<Void, Never>?
    private var profileOutput: String?
    private var profileInput: String?
    private var switchingProfile = false
    private var restoredVolume = false
    private var volumes = UserDefaults.standard.dictionary(forKey: "volume.v1") as? [String: Float] ?? [:]
    private var volumeObservers = Set<AnyCancellable>()
    private var memorySave: Task<Void, Never>?

    private struct Saved {
        let rule: DeskRule
        let state: DeskProfile
        let highlighted: UUID?
        let deadline: Date?
        let limit: SessionLimit
    }
    private var stack: [Saved] = []

    private func configure() {
        let options = data.preferences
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
        restoredVolume = true
        rememberCurrentLevel()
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
                guard let self, !self.awake.locked, !self.switchingProfile,
                      let id = self.data.preferences.priority.first(where: { self.names.contains($0) }),
                      let out = self.audio.devices.first(where: { $0.id.uid == id }) else { return }
                self.audio.select(out)
            }
        }.store(in: &bindings)
        audio.$current.dropFirst().sink { [weak self] out in
            guard let self, self.lastOutput != out?.id else { return }
            self.lastOutput = out?.id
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
            if out.transport == .bluetooth && self.profileInput == nil {
                self.smartTask = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(900)) } catch { return }
                    guard let self, self.audio.current?.id == out.id, !self.awake.locked,
                          self.profileInput == nil, !self.data.preferences.smartMic.isEmpty else { return }
                    self.refreshInputs()
                    if let mic = self.inputs.first(where: { $0.id.uid == self.data.preferences.smartMic }),
                       self.input?.id != mic.id { self.selectMic(mic) }
                }
            }
        }.store(in: &bindings)
        audio.$level.dropFirst().sink { [weak self] level in
            guard let self, let out = self.audio.current, !out.transport.isDisplay, self.restoredVolume else { return }
            self.remember(level?.volume, for: out)
        }.store(in: &bindings)
    }

    private func levelChanged(_ value: Float?, output: AudioOutput, panel: Panel? = nil) {
        guard let value, audio.current?.id == output.id, !awake.locked else { return }
        guard !restoredVolume else { remember(value, for: output); return }
        restoredVolume = true
        let options = data.preferences
        let target = options.initialLevel(value, saved: volumes[output.id.uid],
            headphones: output.transport == .bluetooth || output.transport == .headphones)
        guard profileOutput != output.id.uid, abs(target - value) > 0.001 else { remember(value, for: output); return }
        Task { [weak self, weak panel] in
            guard let self, self.audio.canControl(output), !self.awake.locked else { return }
            if let panel { panel.setSound(target) }
            else { self.audio.setVolume(target, for: output) }
        }
    }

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
        recheck = minutes == 0
        log(minutes == 0 ? L("Resumed") : L("Paused"))
    }

    func wakeUp() {
        previous = nil
        recheck = data.preferences.wake
    }

    private func log(_ event: String) {
        history.insert(Date().formatted(date: .omitted, time: .standard) + "   " + event, at: 0)
        if history.count > 50 { history.removeLast() }
    }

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
        let stored = UserDefaults.standard.data(forKey: Self.key)
        data = stored.flatMap { try? JSONDecoder().decode(DeskData.self, from: $0) } ?? DeskData()
        awake.allowLocked = data.allowLocked
        controls.$panels.sink { [weak self] panels in
            guard let self else { return }
            self.watchVolumes(panels)
            for panel in panels { panel.extended = !self.data.standard.contains(panel.deskKey) }
        }.store(in: &bindings)
        controls.linked = { [weak self] in self?.data.linked == true }
        configure()
        watchAudio()
        awake.completion = { [weak self] reason in
            if self?.data.preferences.notify == true { Notices.send(reason) }
        }
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in Task { @MainActor in self?.wakeUp() } }.store(in: &bindings)
        awake.$locked.dropFirst().sink { [weak self] locked in
            if locked { self?.meter.stop(); self?.previous = nil }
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

    func selectMic(_ mic: AudioOutput, mute: Bool? = nil) {
        smartTask?.cancel()
        meter.stop()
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
        if !restoredVolume, let output = audio.current, !output.transport.isDisplay {
            levelChanged(audio.level?.volume, output: output)
        }
        if let until = pausedUntil, until <= Date() { pause(0) }
        if (panelVisible() && data.showSound && data.showMic) || (section == 4 && NSApp.isActive) { refreshInputs() }
        guard pausedUntil == nil, data.automation, data.rules.contains(where: \.enabled), !awake.locked else {
            previous = nil
            return
        }
        let rules = data.rules.filter(\.enabled)
        let events = Set(rules.flatMap(\.conditions).map(\.trigger))
        var state = DeskSnapshot()
        if events.contains(.process) || events.contains(.exit) {
            guard let names = await Task.detached(priority: .utility, operation: { DeviceProbe.processes() }).value else { return }
            state.processes = names
        }
        let parts = Calendar.current.dateComponents([.hour,.minute,.weekday], from: Date())
        state.weekday = parts.weekday ?? 1
        state.minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        if events.contains(.app) || events.contains(.quit) {
            state.apps = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        }
        if events.contains(.low) { state.charge = ActivitySample.charge }
        if events.contains(.ac) || events.contains(.battery) || events.contains(.low) { state.ac = SessionLimit.pluggedIn }
        state.displays = Set(controls.panels.map(\.deskKey))
        state.audio = Set(audio.devices.map { $0.id.uid })
        guard !awake.locked, data.automation, pausedUntil == nil, data.rules.filter(\.enabled) == rules else { return }
        evaluate(state)
    }

    func evaluate(_ state: DeskSnapshot) {
        guard !awake.locked, data.automation, pausedUntil == nil else { return }
        let rules = data.rules.filter(\.enabled)
        let winner = DeskRule.winner(rules, previous: previous, current: state, recheck: recheck)
        previous = state
        recheck = false
        var returnTo: Saved?
        while let saved = stack.last, !rules.contains(saved.rule) || !saved.rule.matches(state) {
            returnTo = stack.removeLast()
        }
        if let saved = returnTo, winner == nil || (stack.last?.rule.rank ?? -1) > (winner?.rank ?? -1) {
            var prior = saved.state
            if saved.deadline.map({ $0 <= Date() }) == true || !saved.limit.valid() { prior.awake = nil }
            apply(prior, automatic: true, end: saved.deadline, limit: saved.limit)
            last = saved.highlighted
            log(L("Restored") + " · " + (data.profiles.first { $0.id == last }?.name ?? L("Profile")))
        }
        guard let rule = winner, let profile = data.profiles.first(where: { $0.id == rule.profile }) else { return }
        if let top = stack.last, top.rule.rank > rule.rank { return }
        if rule.restore == true {
            if !stack.contains(where: { $0.rule.id == rule.id }) {
                stack.append(returnTo.map { Saved(rule: rule, state: $0.state, highlighted: $0.highlighted,
                                                  deadline: $0.deadline, limit: $0.limit) }
                    ?? Saved(rule: rule, state: capture(), highlighted: last, deadline: awake.endDate, limit: awake.limit))
            }
        } else { stack.removeAll() }
        log(profile.name + " · " + L(rule.trigger.rawValue) + " · " + String(rule.rank))
        apply(profile, automatic: true)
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

    func apply(_ p: DeskProfile, automatic: Bool = false, end: Date? = nil, limit: SessionLimit = .none) {
        guard !awake.locked else { return }
        switchingInput?.cancel()
        applying?.cancel()
        if !automatic { stack.removeAll() }
        preferredTask?.cancel()
        if !p.input.isEmpty { smartTask?.cancel() }
        switchingProfile = true
        profileInput = p.input.isEmpty ? nil : p.input
        profileOutput = p.volume == nil ? nil : p.output
        last = p.id
        message = ""
        if let mode = p.awake {
            awake.start(limit == .none ? p.duration : .indefinitely, mode: mode, limit: limit, until: end)
        } else { awake.stop() }
        applying = Task {
            defer {
                if !Task.isCancelled {
                    profileInput = nil
                    profileOutput = nil
                    switchingProfile = false
                }
            }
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
            if !p.output.isEmpty { await applyOutput(p, automatic: automatic) }
            guard !Task.isCancelled, !awake.locked else { return }
            if !p.input.isEmpty {
                refreshInputs()
                if let mic = inputs.first(where: { $0.id.uid == p.input }) {
                    if input?.id != mic.id { selectMic(mic, mute: p.micMuted) }
                    else if let mute = p.micMuted, micMuted != mute { setMic(mic, mute) }
                } else { message = L("Some devices are unavailable") }
            }
        }
    }

    private func applyOutput(_ p: DeskProfile, automatic: Bool) async {
        let switched = audio.current?.id.uid != p.output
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
            if let v = p.volume {
                let cap = data.preferences.safe && (switched || automatic) && (out.transport == .bluetooth || out.transport == .headphones)
                audio.setVolume(cap ? min(v, Float(data.preferences.cap) / 100) : v, for: out)
            }
            if let mute = p.muted, let actual = audio.level?.muted, mute != actual { audio.toggleMute(for: out) }
        }
    }
}
