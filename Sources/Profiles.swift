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
}

struct DeskRule: Identifiable, Codable, Equatable {
    enum Trigger: String, CaseIterable, Codable {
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
    var rank: Int { priority ?? 0 }

    func matches(_ s: DeskSnapshot) -> Bool {
        guard enabled else { return false }
        let items = conditions
        if any == true { return items.contains { $0.matches(s, days: days) } }
        // A Friday 22:00–06:00 shift stays Friday for all its conditions after midnight.
        let overnight = items.contains { $0.trigger == .window && $0.end < $0.minute && s.minute < $0.end }
        let day = overnight ? (s.weekday + 5) % 7 + 1 : s.weekday
        return (days?.contains(day) ?? true) && items.allSatisfy { $0.matches(s) }
    }

    func fires(previous: DeskSnapshot, current: DeskSnapshot) -> Bool {
        !matches(previous) && matches(current)
    }

    static func winner(_ rules: [DeskRule], previous: DeskSnapshot?, current: DeskSnapshot,
                       recheck: Bool) -> DeskRule? {
        var best: DeskRule?
        for rule in rules where rule.matches(current) {
            let entered = previous.map { !rule.matches($0) } ?? false
            // Legacy disconnect/quit rules are edges, not an instruction to apply every time
            // the Mac wakes without that device. Ranges and positive states can be resumed.
            let resume = recheck && rule.conditions.contains {
                $0.resumable && $0.matches(current, days: rule.any == true ? rule.days : nil)
            }
            guard (entered || resume), rule.rank > (best?.rank ?? Int.min) else { continue }
            best = rule
        }
        return best
    }
}

struct RuleCondition: Codable, Equatable, Identifiable {
    var id = UUID()
    var trigger: DeskRule.Trigger = .ac
    var minute = 480
    var end = 1020
    var value = ""
    var label = ""

    var resumable: Bool {
        switch trigger {
        case .audioOff, .screenOff, .exit, .quit, .battery: return false
        default: return true
        }
    }
    var valid: Bool {
        switch trigger {
        case .time, .ac, .battery: return true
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
        case .app, .quit: return s.apps.contains(value) == (trigger == .app)
        case .audio, .audioOff: return s.audio.contains(value) == (trigger == .audio)
        case .screen, .screenOff: return s.displays.contains(value) == (trigger == .screen)
        case .process, .exit: return s.processes.contains(value) == (trigger == .process)
        case .ac, .battery: return s.ac == (trigger == .ac)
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

    func initialLevel(_ level: Float, saved: Float?, headphones: Bool) -> Float {
        let target = remember ? saved ?? level : level
        return min(max(0, target), safe && headphones ? Float(cap) / 100 : 1)
    }
}
