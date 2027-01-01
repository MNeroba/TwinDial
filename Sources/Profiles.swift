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
}

struct DeskRule: Identifiable, Codable, Equatable {
    enum Trigger: String, CaseIterable, Codable {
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

    func matches(_ s: DeskSnapshot) -> Bool {
        guard enabled else { return false }
        switch trigger {
        case .time: return s.minute == minute
        case .app, .quit: return !value.isEmpty && s.apps.contains(value)
        case .audio, .audioOff: return !value.isEmpty && s.audio.contains(value)
        case .screen, .screenOff: return !value.isEmpty && s.displays.contains(value)
        case .process, .exit: return !value.isEmpty && s.processes.contains(value)
        case .ac, .battery: return s.ac
        }
    }

    func fires(previous: DeskSnapshot, current: DeskSnapshot) -> Bool {
        guard enabled else { return false }
        switch trigger {
        case .quit, .audioOff, .screenOff, .exit, .battery: return matches(previous) && !matches(current)
        default: return !matches(previous) && matches(current)
        }
    }
}

struct DeskSnapshot {
    var minute = 0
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
}
