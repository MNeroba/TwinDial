import Foundation

struct DeskProfile: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var lights: [String: Float] = [:]
    var output = ""
    var volume: Float?
    var muted: Bool?
    var input = ""
    var micMuted: Bool?
    var awake: AwakeMode?
    var duration = AwakeInterval.indefinitely
    var hotkey = 0
    var symbol: String?
    var tint: String?
    var favorite: Bool?
    var leaveAwake: Bool?
    var seconds: Int?
    var allowUnmute: Bool?

    // In v1 a missing mode meant "stop". Only new profiles default to "unchanged".
    var changesAwake: Bool { leaveAwake != true }
    mutating func clearAudio() { output = ""; volume = nil; muted = nil }
    mutating func clearInput() { input = ""; micMuted = nil }

    func previousValues(in snapshot: DeskProfile) -> DeskProfile {
        var old = snapshot
        old.lights = snapshot.lights.filter { lights[$0.key] != nil }
        if output.isEmpty { old.clearAudio() }
        else if output == snapshot.output {
            if volume == nil { old.volume = nil }
            if muted == nil { old.muted = nil }
            if old.volume == nil && old.muted == nil { old.clearAudio() }
        }
        if input.isEmpty || (input == snapshot.input && micMuted == nil) { old.clearInput() }
        if old.micMuted == false { old.micMuted = nil }
        old.allowUnmute = false
        old.leaveAwake = !changesAwake
        return old
    }
}

struct DeskRule: Identifiable, Codable, Equatable {
    enum Trigger: String, CaseIterable, Codable {
        case running = "App is running", absent = "App is closed"
        case connected = "Output is connected", disconnected = "Output is absent"
        case attached = "Display is connected", detached = "Display is absent"
        case alive = "Process is running", stopped = "Process is absent"
        case mains = "Using AC power", unplugged = "On battery"
        case window = "Time range", low = "Battery below"
        case time = "Daily at", app = "App starts", quit = "App quits"
        case audio = "Output connected", audioOff = "Output disconnected"
        case screen = "Display connected", screenOff = "Display disconnected"
        case process = "Process starts", exit = "Process exits"
        case ac = "AC connected", battery = "AC disconnected"
    }
    var id = UUID()
    var profile: UUID
    var enabled = true
    var trigger: Trigger = .time
    var minute = 1320
    var value = ""
    var label = ""

    // Optional additions keep existing workspace.v1 profiles and rules decodable.
    var extra: [RuleCondition]?
    var any: Bool?
    var days: Set<Int>?
    var priority: Int?
    var restore: Bool?
    var endMinute: Int?

    var first: RuleCondition {
        get { RuleCondition(id: id, trigger: trigger, minute: minute, end: endMinute ?? 1020, value: value, label: label) }
        set {
            trigger = newValue.trigger
            minute = newValue.minute
            endMinute = newValue.end
            value = newValue.value
            label = newValue.label
        }
    }
    var conditions: [RuleCondition] { [first] + (extra ?? []) }
    // Existing nil priorities retain their original ordering.
    var automaticPriority: Bool?
    var rank: Int {
        guard automaticPriority == true else { return priority ?? 0 }
        let weights = conditions.map { condition -> Int in
            switch condition.trigger {
            case .time, .window, .mains, .unplugged: return 10
            case .low, .ac, .battery: return 20
            case .connected, .disconnected, .attached, .detached, .audio, .audioOff, .screen, .screenOff: return 30
            default: return 40
            }
        }
        if any == true { return weights.min() ?? 0 }
        return (weights.max() ?? 0) + min(9, weights.count - 1)
    }

    func matches(_ s: DeskSnapshot) -> Bool {
        guard enabled else { return false }
        let items = conditions
        if any == true { return items.contains { $0.matches(s, days: days) } }
        // A Friday 22:00–06:00 shift stays Friday for all its conditions after midnight.
        let overnight = items.contains { $0.trigger == .window && $0.end < $0.minute && s.minute < $0.end }
        let day = overnight ? (s.weekday + 5) % 7 + 1 : s.weekday
        return (days?.contains(day) ?? true) && items.allSatisfy { $0.matches(s) }
    }

    var momentary: Bool { conditions.contains { $0.trigger == .time } }
    var reversible: Bool { restore == true && !momentary }
    var persistent: Bool { conditions.allSatisfy { !$0.event } }

    func fires(previous: DeskSnapshot, current: DeskSnapshot) -> Bool {
        guard matches(current) else { return false }
        let edges = conditions.filter(\.event)
        if any == true {
            return conditions.contains {
                $0.matches(current, days: days) && ($0.event ? !$0.matches(previous) : !$0.matches(previous, days: days))
            }
        }
        if edges.isEmpty { return !matches(previous) }
        return edges.allSatisfy { !$0.matches(previous) }
    }

    // Only observed events can enter. State rules remain contenders while true.
    static func contenders(_ rules: [DeskRule], held: Set<UUID>, previous: DeskSnapshot?,
                           current: DeskSnapshot, recheck: Bool) -> [DeskRule] {
        rules.enumerated().filter { _, rule in
            guard rule.matches(current) else { return false }
            if held.contains(rule.id) && !rule.momentary { return true }
            if let previous, rule.fires(previous: previous, current: current) { return true }
            return recheck && rule.persistent
        }.sorted { lhs, rhs in
            lhs.element.rank == rhs.element.rank ? lhs.offset < rhs.offset : lhs.element.rank > rhs.element.rank
        }.map(\.element)
    }

    static func winner(_ rules: [DeskRule], previous: DeskSnapshot?, current: DeskSnapshot,
                       recheck: Bool) -> DeskRule? {
        contenders(rules, held: [], previous: previous, current: current, recheck: recheck).first
    }
}

struct RuleCondition: Codable, Equatable, Identifiable {
    var id = UUID()
    var trigger: DeskRule.Trigger = .ac
    var minute = 480
    var end = 1020
    var value = ""
    var label = ""

    var event: Bool {
        switch trigger {
        case .audio, .audioOff, .screen, .screenOff, .app, .quit, .process, .exit, .ac, .battery, .time: true
        default: false
        }
    }
    var valid: Bool {
        switch trigger {
        case .time, .ac, .battery, .mains, .unplugged: return true
        case .window: return end != minute
        case .low: return (1...100).contains(Int(value) ?? 0)
        default: return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    func matches(_ s: DeskSnapshot, days: Set<Int>? = nil) -> Bool {
        guard valid else { return false }
        let overnight = trigger == .window && end < minute && s.minute < end
        let day = overnight ? (s.weekday + 5) % 7 + 1 : s.weekday
        guard days?.contains(day) ?? true else { return false }
        switch trigger {
        case .time: return s.minute == minute
        case .window: return minute < end ? s.minute >= minute && s.minute < end : s.minute >= minute || s.minute < end
        case .low: return !s.ac && (s.charge ?? 101) < (Int(value) ?? 0)
        case .app, .quit, .running, .absent: return s.apps.contains(value) == (trigger == .app || trigger == .running)
        case .audio, .audioOff, .connected, .disconnected: return s.audio.contains(value) == (trigger == .audio || trigger == .connected)
        case .screen, .screenOff, .attached, .detached: return s.displays.contains(value) == (trigger == .screen || trigger == .attached)
        case .process, .exit, .alive, .stopped: return s.processes.contains(value) == (trigger == .process || trigger == .alive)
        case .ac, .battery, .mains, .unplugged: return s.ac == (trigger == .ac || trigger == .mains)
        }
    }
}

struct DeskSnapshot {
    var minute = 0
    var weekday = 1
    var charge: Int?
    var apps = Set<String>()
    var audio = Set<String>()
    var displays = Set<String>()
    var processes = Set<String>()
    var ac = false
}

struct DeskData: Codable {
    var profiles: [DeskProfile] = []
    var rules: [DeskRule] = []
    var linked = false
    var standard = Set<String>()
    var allowLocked = false
    // Keep the key for 0.5.0 readers. The manual mode now lasts only until relaunch.
    var preferred = AwakeMode.display
    var showSound = true
    var showDisplays = true
    var showAwake = true
    var showMic = true
    var showBattery = true
    var automation = true
    var automaticChecks = true
    var automaticInstall = false
    var options: DeskOptions?
    var preferences: DeskOptions {
        get { options ?? DeskOptions() }
        set { options = newValue }
    }
}

struct DeskOptions: Codable, Equatable {
    var remember = false
    var safe = false
    var cap = 40
    static let builtInMic = "TwinDial:builtInInput"
    static let autoInterface = "TwinDial:activeInterface"
    var adaptiveActivity: Bool?
    var smartMic = ""
    var muteKey = false
    var lowAlert = false
    var lowCharge = 20
    var priority: [String] = []
    var labels: [String: String] = [:]
    var protect = false
    var floor = 20
    var countdown = false
    var notify = false
    var folders: [String] = []
    var cpu = 20
    var network = 100
    var grace = 60
    var wake = false
    var compact = false
    var order = ["Sound", "Brightness", "Keep Awake"]
    var collapsed = Set<String>()
    var opacity = 100
    var hudScale = 100
    var hudPosition = "Bottom"
    var hudDelay = 12
    var absoluteLink: Bool?
    var hideSetup: Bool?
    var wheel: Bool?
    var interface: String?
    var perDevice: [String: DevicePolicy]?
    var proximity: ProximityOptions?
    var dimming: ProximityOptions {
        get { proximity ?? ProximityOptions() }
        set { proximity = newValue }
    }
    func limit(for uid: String, headphones: Bool) -> Float {
        let policy = perDevice?[uid]
        if let cap = policy?.cap { return Float(cap) / 100 }
        return safe && (policy?.headphones ?? headphones) ? Float(cap) / 100 : 1
    }

    func initialLevel(_ level: Float, saved: Float?, headphones: Bool) -> Float {
        let target = remember ? saved ?? level : level
        return min(max(0, target), safe && headphones ? Float(cap) / 100 : 1)
    }
}

struct DevicePolicy: Codable, Equatable {
    var cap: Int?
    var input: String?
    var headphones: Bool?
}
struct ProximityOptions: Codable, Equatable {
    var enabled = false
    var address = ""
    var name = ""
    var threshold = -75
    var delay = 20
    var opacity = 75
    var disconnect = false
    var adaptiveSignal: Bool?
    var calibrations: [String: SignalCalibration]?
    var calibration: SignalCalibration? { calibrations?[address] }
    var signalLifetime: Double {
        address.hasPrefix("ble:") ? Double(calibration?.signalLifetime ?? 6) : 6
    }
    var returnThreshold: Int {
        if let c = calibration, c.threshold == threshold { return c.returnThreshold }
        return threshold + 8
    }

    mutating func select(_ id: String, name: String) {
        guard id != address else { self.name = name; return }
        enabled = false
        disconnect = false
        address = id
        self.name = name
        threshold = calibration?.threshold ?? -75
    }
    mutating func apply(_ value: SignalCalibration) {
        guard !address.isEmpty, value.valid else { return }
        var records = calibrations ?? [:]
        records[address] = value
        calibrations = records
        threshold = value.threshold
    }
    mutating func forget() {
        calibrations?[address] = nil
        select("", name: "")
    }
}

// A nearby reading arms the detector. Missing RSSI never counts as weak signal.
struct DistanceGate {
    var armed = false
    var dimmed = false
    var since: TimeInterval?
    private var near = 0
    private var lastPacket = -Double.infinity
    private var lastWeak = -Double.infinity
    private var firstNeutral: Double?
    private var confirmed = false

    private mutating func clearPending() {
        since = nil
        firstNeutral = nil
        lastWeak = -.infinity
        confirmed = false
    }

    mutating func sample(_ signal: Int?, disconnected: Bool, idle: Double, now: Double,
                         config: ProximityOptions, fresh: Bool = true, adjustment: Int = 0) {
        let le = config.address.hasPrefix("ble:")
        let valid = signal.flatMap { (-126 ... -1).contains($0) ? $0 : nil }
        let lostConnection = !le && disconnected && config.disconnect
        let close = valid.map { $0 >= config.returnThreshold + adjustment } ?? false
        let weak = valid.map { $0 <= config.threshold + adjustment } ?? false
        let active = !idle.isFinite || idle < 1.5

        // Hold the previous nearby observation across a short LE radio gap.
        // Never start or confirm a departure from silence.
        if le && now - lastPacket > 30 {
            armed = false
            near = 0
            dimmed = false
            clearPending()
        }
        if active {
            dimmed = false
            clearPending()
        }
        if valid == nil && !lostConnection {
            near = 0
            if le && armed && !dimmed {
                if now - lastWeak > 30 { clearPending() }
                return
            }
            dimmed = false
            clearPending()
            armed = !le && config.disconnect && !disconnected
            return
        }
        if fresh && valid != nil { lastPacket = now }
        if close && fresh { armed = true }
        if fresh || lostConnection { near = close ? min(2, near + 1) : 0 }
        if near >= 2 {
            dimmed = false
            clearPending()
            return
        }
        guard armed, !active, !dimmed else { return }
        if !weak && !lostConnection {
            // A single bounce into the band between the two thresholds
            // pauses confirmation without throwing away the entire delay.
            if firstNeutral == nil { firstNeutral = now }
            if now - (firstNeutral ?? now) >= 6 { clearPending() }
            return
        }
        if fresh || lostConnection {
            if le && now - lastWeak > 30 { clearPending() }
            if let firstNeutral, now - firstNeutral >= 6 { clearPending() }
            firstNeutral = nil
            lastWeak = now
            if since == nil { since = now }
            else { confirmed = true }
        }
        guard let since, confirmed || lostConnection, idle >= Double(config.delay),
              now - since >= Double(config.delay) else { return }
        if le && !fresh && (config.signalLifetime > 6 || now - lastWeak > 6) { return }
        dimmed = true
    }
}

// Keep v1 intact for downgrades. Never replace unreadable data with empty settings.
enum DeskStore {
    static let key = "workspace.v2"
    static let backup = key + ".backup"
    static let legacy = "workspace.v1"
    static func decode(_ bytes: Data) throws -> DeskData {
        guard bytes.count <= 4_194_304 else { throw CocoaError(.fileReadTooLarge) }
        let data = try JSONDecoder().decode(DeskData.self, from: bytes)
        let ids = Set(data.profiles.map(\.id))
        let o = data.preferences
        guard ids.count == data.profiles.count, Set(data.rules.map(\.id)).count == data.rules.count,
              data.profiles.allSatisfy({ p in
                  (0...9).contains(p.hotkey) && !p.name.isEmpty && p.lights.values.allSatisfy { (-0.9...1).contains($0) }
                  && (0...1).contains(p.volume ?? 0) && (0...31536000).contains(p.seconds ?? 0)
              }), data.rules.allSatisfy({ rule in
                  ids.contains(rule.profile) && rule.conditions.allSatisfy {
                      $0.valid && (0..<1440).contains($0.minute) && (0..<1440).contains($0.end)
                  } && (rule.days ?? []).allSatisfy { (1...7).contains($0) }
              }), Set(o.order) == Set(DeskOptions().order), o.order.count == 3,
              Set(o.priority).count == o.priority.count, (5...100).contains(o.cap),
              (60...100).contains(o.opacity), (65...140).contains(o.hudScale), (5...50).contains(o.hudDelay),
              (15...600).contains(o.grace), (5...95).contains(o.cpu), (1...5000).contains(o.network),
              (10...120).contains(o.dimming.delay), (-95 ... -45).contains(o.dimming.threshold),
              (10...90).contains(o.dimming.opacity),
              (o.dimming.calibrations ?? [:]).values.allSatisfy(\.valid),
              (o.perDevice ?? [:]).values.allSatisfy({ (0...100).contains($0.cap ?? 0) })
        else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }

    static func load(_ defaults: UserDefaults) -> (DeskData, Bool) {
        var recovered = false
        for name in [key, backup, legacy] {
            guard let raw = defaults.data(forKey: name) else { continue }
            if let data = try? decode(raw) {
                if name != key { defaults.set(raw, forKey: key) }
                if name == legacy { defaults.set(raw, forKey: backup) }
                return (data, recovered)
            }
            defaults.set(raw, forKey: name + ".unreadable")
            recovered = true
        }
        return (DeskData(), recovered)
    }

    static func save(_ data: DeskData, to defaults: UserDefaults) throws {
        let bytes = try JSONEncoder().encode(data)
        _ = try decode(bytes)
        if let old = defaults.data(forKey: key), (try? decode(old)) != nil {
            defaults.set(old, forKey: backup)
        }
        defaults.set(bytes, forKey: key)
    }
}
