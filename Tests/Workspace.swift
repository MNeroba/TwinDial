import Foundation
import CryptoKit

@main
struct WorkspaceTests {
    static func main() throws {
        for (key, pair) in Language.terms {
            precondition(!pair.ru.isEmpty && !pair.lv.isEmpty)
            precondition(Language.text(key, code: "en") == key)
            precondition(Language.text(key, code: "ru") == pair.ru)
            precondition(Language.text(key, code: "lv") == pair.lv)
        }
        for item in DeskRule.Trigger.allCases { precondition(Language.terms[item.rawValue] != nil) }
        precondition(Language.text("Brightness", code: "ru") == "Яркость")
        precondition(Language.text("Brightness", code: "lv") == "Spilgtums")
        var p = DeskProfile(name: "Night")
        p.lights["display"] = -0.5
        p.awake = .system
        p.duration = .eightHours
        var rule = DeskRule(profile: p.id)
        let a = DeskSnapshot(minute: 1319)
        var b = DeskSnapshot(minute: 1320)
        precondition(rule.fires(previous: a, current: b))
        precondition(!rule.fires(previous: b, current: b))
        b.audio.insert("headphones")
        b.apps.insert("com.example.editor")
        b.displays.insert("display")
        b.ac = true
        b.processes.insert("swift")
        for (start, end, value) in [(DeskRule.Trigger.audio, DeskRule.Trigger.audioOff, "headphones"),
                                    (.app, .quit, "com.example.editor"), (.screen, .screenOff, "display"),
                                    (.process, .exit, "swift"), (.ac, .battery, "")] {
            rule.trigger = start
            rule.value = value
            precondition(rule.fires(previous: a, current: b))
            precondition(!rule.fires(previous: b, current: b))
            rule.trigger = end
            precondition(rule.fires(previous: b, current: a))
            precondition(!rule.fires(previous: a, current: b))
        }
        rule.enabled = false
        precondition(!rule.fires(previous: b, current: a))
        let encoded = try JSONEncoder().encode(DeskData(profiles: [p], rules: [rule]))
        let decoded = try JSONDecoder().decode(DeskData.self, from: encoded)
        precondition(decoded.profiles == [p] && decoded.rules == [rule])
        precondition(decoded.options == nil && !decoded.preferences.safe)
        var upgraded = decoded
        upgraded.preferences.safe = true
        upgraded.preferences.remember = true
        let config = upgraded.preferences
        precondition(config.initialLevel(0.7, saved: 0.9, headphones: true) == 0.4)
        precondition(config.initialLevel(0.2, saved: nil, headphones: true) == 0.2)
        precondition(config.initialLevel(0.7, saved: 0.9, headphones: false) == 0.9)
        let roundTrip = try JSONDecoder().decode(DeskData.self, from: JSONEncoder().encode(upgraded))
        precondition(roundTrip.profiles == decoded.profiles && roundTrip.options == config)
        var night = DeskRule(profile: p.id, trigger: .window, minute: 1320)
        night.endMinute = 360
        night.days = [6]
        var late = DeskSnapshot(minute: 90, weekday: 7)
        precondition(night.matches(late))
        late.minute = 360
        precondition(!night.matches(late))
        late.minute = 100
        night.extra = [RuleCondition(trigger: .audio, value: "headphones")]
        precondition(!night.matches(late))
        late.audio = ["headphones"]
        precondition(night.matches(late), "All conditions follow the overnight start day")
        late.audio = []
        night.any = true
        precondition(night.matches(late))
        var critical = DeskRule(profile: p.id, trigger: .low, value: "20")
        critical.priority = 9
        late.charge = 19
        precondition(DeskRule.winner([night, critical], previous: nil, current: late, recheck: true)?.id == critical.id)
        late.ac = true
        precondition(!critical.matches(late))
        precondition(DeskRule.winner([night], previous: late, current: late, recheck: false) == nil)
        var quit = DeskRule(profile: p.id, trigger: .quit, value: "Steam")
        quit.extra = [RuleCondition(trigger: .window, minute: 1320, end: 360)]
        precondition(!quit.fires(previous: a, current: b))
        var gaming = b
        gaming.apps.insert("Steam")
        precondition(quit.fires(previous: gaming, current: b))
        var manual = p
        manual.input = "usb"
        manual.micMuted = false
        manual.output = "airpods"
        p.leaveAwake = true
        let returnTo = p.previousValues(in: manual)
        precondition(returnTo.input.isEmpty && returnTo.output.isEmpty && !returnTo.changesAwake)
        try testAutomaticSettings()
        try testRetiredSensorMigration()
        let domain = "TwinDial.Test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(encoded, forKey: DeskStore.legacy)
        let loaded = DeskStore.load(defaults)
        precondition(!loaded.1 && loaded.0.profiles == decoded.profiles)
        defaults.set(Data("broken".utf8), forKey: DeskStore.key)
        let backup = DeskStore.load(defaults)
        precondition(backup.1 && backup.0.profiles == decoded.profiles && defaults.data(forKey: DeskStore.legacy) == encoded)
        let content = Data("test".utf8)
        let hash = SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined()
        let file = "TwinDial-0.10.0-macos-arm64.zip"
        let asset = ReleaseAsset(name: file, size: 4, digest: "sha256:" + hash,
              browser_download_url: "https://github.com/MNeroba/TwinDial/releases/download/v0.10.0/" + file)
        let release = ReleaseInfo(tag_name: "v0.10.0", draft: false, prerelease: false, assets: [asset])
        precondition(release.newer(than: "0.9.9") && !release.newer(than: "1.0.0"))
        precondition(release.package == asset && ReleaseInfo.valid(content, asset: asset))
        precondition(!ReleaseInfo.valid(Data("oops".utf8), asset: asset))
        precondition(ReleaseInfo.components("0.1.1.dev") == nil && ReleaseInfo.components("../1") == nil)
        print("Workspace and update tests passed")
    }

    static func testAutomaticSettings() throws {
        let profile = DeskProfile(name: "Evening")
        let old = DeskRule(profile: profile.id, priority: 8)
        var schedule = DeskRule(profile: profile.id, trigger: .window, minute: 1200, endMinute: 420, automaticPriority: true)
        let video = DeskRule(profile: profile.id, trigger: .running, value: "test", automaticPriority: true)
        precondition(video.rank > schedule.rank && old.rank == 8)
        schedule.extra = [RuleCondition(trigger: .attached, value: "monitor")]
        precondition(schedule.rank == 31)
        schedule.any = true
        precondition(schedule.rank == 10)
        var data = DeskData(profiles: [profile], rules: [old])
        data.preferences.cpu = 45
        data.preferences.interface = "en1"
        let oldBytes = try JSONEncoder().encode(data)
        var legacy = try JSONSerialization.jsonObject(with: oldBytes) as! [String: Any]
        var options = legacy["options"] as! [String: Any]
        precondition(options["compact"] as? Bool == false)
        options["compact"] = true
        legacy["options"] = options
        let restored = try DeskStore.decode(JSONSerialization.data(withJSONObject: legacy))
        precondition(restored.rules.first?.rank == 8 && restored.preferences.cpu == 45)
        precondition(restored.preferences.adaptiveActivity == nil && restored.preferences.interface == "en1")
        data.preferences.adaptiveActivity = true
        data.preferences.interface = DeskOptions.autoInterface
        data.rules = [video, schedule]
        let roundTrip = try DeskStore.decode(JSONEncoder().encode(data))
        precondition(roundTrip.rules == data.rules && roundTrip.preferences == data.preferences)
        var threshold = ActivityThreshold()
        for _ in 0..<4 { _ = threshold.threshold(for: 25, network: false) }
        precondition(threshold.threshold(for: 100, network: false) == 10)
        let prior = ActivitySample(time: 1, busy: 1, idle: 2, traffic: ["en0":[0,0],"en1":[0,0]])
        let later = ActivitySample(time: 2, busy: 2, idle: 3, traffic: ["en0":[2048,0],"en1":[1024,0]])
        precondition(later.rate(since: prior, network: true, busiestOnly: true) == 2)
        precondition(later.rate(since: prior, network: true) == 3)
        print("Adaptive thresholds, scenario priority and migration checks passed")
    }

    static func testRetiredSensorMigration() throws {
        let domain = "TwinDial.Migration." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let profile = DeskProfile(name: "Headphones", lights: ["screen": -0.3], output: "pods", volume: 0.3)
        let rule = DeskRule(profile: profile.id, trigger: .connected, value: "pods", priority: 17)
        var data = DeskData(profiles: [profile], rules: [rule])
        data.preferences.remember = true
        data.preferences.perDevice = ["pods": DevicePolicy(cap: 30)]
        data.automaticInstall = true
        var root = try JSONSerialization.jsonObject(with: JSONEncoder().encode(data)) as! [String: Any]
        var options = root["options"] as! [String: Any]
        options["proximity"] = [
            "enabled": true, "address": "ble:old-watch", "name": "Apple Watch",
            "threshold": -74, "delay": 10, "opacity": 80, "disconnect": false,
            "calibrations": ["ble:old-watch": ["desk": -55, "away": -82, "threshold": -74, "returnThreshold": -66]]
        ] as [String: Any]
        options["futureOption"] = 42
        root["options"] = options
        let raw = try JSONSerialization.data(withJSONObject: root)
        for key in [DeskStore.key, DeskStore.backup] { defaults.set(raw, forKey: key) }
        let (migrated, recovered) = DeskStore.load(defaults)
        precondition(!recovered && migrated.preferences == data.preferences && migrated.automaticInstall)
        precondition(migrated.automation && migrated.rules == [rule] && migrated.profiles == [profile])
        var connected = DeskSnapshot()
        connected.audio.insert("pods")
        precondition(migrated.rules[0].fires(previous: DeskSnapshot(), current: connected))
        precondition(!migrated.rules[0].fires(previous: connected, current: connected))
        for key in [DeskStore.key, DeskStore.backup] {
            let bytes = defaults.data(forKey: key)!
            let cleaned = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
            let remaining = cleaned["options"] as! [String: Any]
            precondition(remaining["proximity"] == nil && remaining["futureOption"] as? Int == 42)
        }
        let imported = try DeskStore.decode(raw)
        let exported = try JSONEncoder().encode(imported)
        precondition(!String(decoding: exported, as: UTF8.self).contains("old-watch"))
        precondition(imported.rules == [rule] && imported.preferences == data.preferences)
        defaults.set(Data("broken".utf8), forKey: DeskStore.key)
        let backup = DeskStore.load(defaults)
        precondition(backup.1 && backup.0.profiles == [profile] && backup.0.rules == [rule])
        print("Retired sensor migration, backup recovery and headphone rule preservation passed")
    }
}
