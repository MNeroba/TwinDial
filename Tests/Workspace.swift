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
        var gate = DistanceGate()
        let settings = ProximityOptions()
        for (now, rssi, result) in [(0,-85,false),(21,-85,false),(22,-56,false),(25,-80,false),
                                    (46,-80,true),(47,-60,true),(48,-61,false),(50,127,false)] {
            gate.sample(rssi, disconnected: false, idle: 60, now: Double(now), config: settings)
            precondition(gate.dimmed == result)
        }
        gate.sample(-90, disconnected: false, idle: 70, now: 55, config: settings)
        gate.sample(-90, disconnected: false, idle: 100, now: 78, config: settings)
        precondition(!gate.dimmed, "Signal loss must require re-arming")
        gate.sample(-50, disconnected: false, idle: 90, now: 80, config: settings)
        gate.sample(nil, disconnected: true, idle: 120, now: 81, config: settings)
        gate.sample(nil, disconnected: true, idle: 150, now: 112, config: settings)
        precondition(!gate.dimmed, "Disconnect is opt-in")
        var fallback = settings
        fallback.disconnect = true
        gate.sample(-54, disconnected: false, idle: 5, now: 115, config: fallback)
        gate.sample(nil, disconnected: true, idle: 8, now: 118, config: fallback)
        gate.sample(nil, disconnected: true, idle: 35, now: 145, config: fallback)
        precondition(gate.dimmed)
        gate.sample(nil, disconnected: true, idle: 0, now: 146, config: fallback)
        precondition(!gate.dimmed, "Input immediately restores light")
        testDepartures()
        try testAutomaticSettings()
        var atDesk = CalibrationRun(away: false, started: 0)
        var atDoor = CalibrationRun(away: true, started: 10)
        for t in 0..<10 {
            atDesk.observe(t == 1 ? -96 : -52, at: Double(t))
            atDoor.observe(-52, at: Double(10 + t))
        }
        precondition(atDoor.window.count == 0, "Exclude the walk")
        atDoor.observe(127, at: 20)
        atDoor.observe(-76, at: 20)
        atDoor.observe(-76, at: 20)
        precondition(atDoor.window.count == 1 && !atDoor.window.usable)
        for t in 21...30 { atDoor.observe(t == 22 ? -50 : -76, at: Double(t)) }
        precondition(atDoor.window.count == 10)
        precondition(!atDesk.finished(at: 9.9) && atDesk.finished(at: 10))
        var sparse = CalibrationRun(away: false, started: 0)
        sparse.observe(-70, at: -1)
        sparse.observe(127, at: 0)
        sparse.observe(0, at: 0.1)
        sparse.observe(-70, at: 1)
        sparse.observe(-70, at: 1.3)
        sparse.observe(nil, at: 9)
        precondition(!sparse.finished(at: 10) && sparse.window.count == 1)
        for t in [13, 25, 37] { sparse.observe(-70, at: Double(t)) }
        precondition(sparse.finished(at: 37) && sparse.window.count == 4)
        sparse.observe(-48, at: 38)
        precondition(sparse.window.count == 4)
        var distant = CalibrationRun(away: true, started: 40)
        distant.observe(-70, at: 49.9)
        for t in [50, 51, 52, 53] { distant.observe(-86, at: Double(t)) }
        precondition(!distant.finished(at: 60), "A short burst needs a longer span")
        distant.observe(-86, at: 63)
        precondition(distant.finished(at: 63) && distant.window.count == 5)
        var timeout = CalibrationRun(away: true, started: 0)
        for t in [10, 25, 50, 70] { timeout.observe(-80, at: Double(t)) }
        precondition(!timeout.finished(at: 69.9) && timeout.finished(at: 70))
        precondition(!timeout.window.usable && timeout.window.count == 3)
        precondition(SignalCalibration.fit(desk: sparse.window, away: timeout.window) == nil)
        let slow = SignalCalibration.fit(desk: sparse.window, away: distant.window)!
        var beacon = ProximityOptions()
        beacon.select("ble:slow", name: "Slow LE")
        beacon.apply(slow)
        beacon.delay = 10
        precondition(beacon.signalLifetime == 15)
        var slowGate = DistanceGate()
        slowGate.sample(-70, disconnected: false, idle: 5, now: 0, config: beacon)
        slowGate.sample(-86, disconnected: false, idle: 17, now: 12, config: beacon)
        slowGate.sample(-86, disconnected: false, idle: 27, now: 22, config: beacon, fresh: false)
        precondition(!slowGate.dimmed, "Cached weak signal cannot confirm departure")
        slowGate.sample(-86, disconnected: false, idle: 29, now: 24, config: beacon)
        precondition(slowGate.dimmed)
        slowGate.sample(nil, disconnected: false, idle: 45, now: 40, config: beacon, fresh: false)
        precondition(!slowGate.dimmed && !slowGate.armed)
        print("Sparse LE, short bursts, walk exclusion, timeout and fresh departure checks passed")
        let fit = SignalCalibration.fit(desk: atDesk.window, away: atDoor.window)!
        precondition(fit.desk == -52 && fit.away == -76 && fit.threshold == -68 && fit.returnThreshold == -60)
        precondition(SignalCalibration.fit(desk: atDoor.window, away: atDesk.window) == nil)
        precondition(SignalCalibration.fit(desk: atDesk.window, away: atDesk.window) == nil)
        var custom = ProximityOptions()
        custom.select("ble:watch", name: "Apple Watch")
        custom.apply(fit)
        custom.select("airpods", name: "AirPods")
        precondition(custom.calibration == nil && custom.threshold == -75)
        custom.select("ble:watch", name: "Apple Watch")
        precondition(custom.returnThreshold == -60 && custom.threshold == -68)
        precondition(custom.signalLifetime == 6)
        var dynamicGate = DistanceGate()
        dynamicGate.sample(-55, disconnected: false, idle: 5, now: 0, config: custom)
        dynamicGate.sample(-70, disconnected: false, idle: 10, now: 5, config: custom)
        dynamicGate.sample(-70, disconnected: false, idle: 30, now: 25, config: custom)
        precondition(dynamicGate.dimmed)
        dynamicGate.sample(-59, disconnected: false, idle: 31, now: 26, config: custom)
        dynamicGate.sample(-59, disconnected: false, idle: 32, now: 27, config: custom, fresh: false)
        precondition(dynamicGate.dimmed, "Cached LE data cannot count as a second return sample")
        dynamicGate.sample(-59, disconnected: false, idle: 33, now: 28, config: custom)
        precondition(!dynamicGate.dimmed)
        var saved = DeskData()
        saved.preferences.dimming = custom
        let restored = try DeskStore.decode(JSONEncoder().encode(saved))
        precondition(restored.preferences.dimming == custom)
        custom.forget()
        precondition(custom.calibrations?.isEmpty == true)
        print("Calibration timing, signal quality, thresholds and per-device storage passed")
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
        let saved = SignalCalibration(desk: -55, away: -82, threshold: -74, returnThreshold: -66)
        var signal = DeskSignal()
        for i in 0..<7 { signal.observe(-50, at: Double(i), reference: saved) }
        precondition(signal.offset == 3)
        for i in 7..<20 { signal.observe(-81, at: Double(i), reference: saved) }
        precondition(signal.offset == 3, "Away readings cannot change the baseline")
        for i in 21..<32 { signal.observe(-60, at: Double(i), reference: saved) }
        precondition(signal.offset == -3)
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
        data.preferences.dimming.select("ble:test", name: "Watch")
        data.preferences.dimming.apply(saved)
        data.preferences.cpu = 45
        data.preferences.interface = "en1"
        let oldBytes = try JSONEncoder().encode(data)
        let restored = try DeskStore.decode(oldBytes)
        precondition(restored.rules.first?.rank == 8 && restored.preferences.cpu == 45)
        precondition(restored.preferences.adaptiveActivity == nil && restored.preferences.interface == "en1")
        precondition(restored.preferences.dimming.calibration == saved)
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

    static func testDepartures() {
        var options = ProximityOptions()
        options.select("ble:device", name: "LE")
        options.apply(SignalCalibration(desk: -55, away: -82, threshold: -74, returnThreshold: -66))
        options.enabled = true
        options.delay = 10
        options.opacity = 80
        var gate = DistanceGate()
        func tick(_ t: Double, _ value: Int?, idle: Double = 60, fresh: Bool = true) {
            gate.sample(value, disconnected: false, idle: idle, now: t, config: options, fresh: fresh)
        }
        tick(0, -51, idle: 0)
        tick(7, nil)
        precondition(gate.armed && !gate.dimmed)
        tick(9, -82)
        tick(13, -73)
        tick(16, -80)
        tick(18, -71)
        precondition(gate.since == 9 && !gate.dimmed)
        tick(19, -82)
        precondition(gate.dimmed)
        tick(20, -66)
        tick(21, -66, fresh: false)
        precondition(gate.dimmed)
        tick(22, -55)
        precondition(!gate.dimmed)
        tick(24, -77)
        tick(31, nil)
        tick(34, nil)
        precondition(!gate.dimmed && gate.since == 24)
        tick(36, -79)
        precondition(gate.dimmed)
        tick(37, -80, idle: 0)
        precondition(!gate.dimmed && gate.since == nil)
        tick(40, -82)
        tick(51, -82, fresh: false)
        precondition(!gate.dimmed, "A cached sample cannot confirm departure")
        tick(72, nil)
        tick(75, -82)
        tick(86, -82)
        precondition(!gate.armed && !gate.dimmed, "Re-arm after a long gap")
        tick(90, -55)
        tick(91, -75)
        tick(92, -70)
        tick(99, -72)
        tick(102, -75)
        precondition(!gate.dimmed && gate.since == 102, "Sustained recovery cancels countdown")
        tick(104, -82, idle: 0)
        tick(110, -82, idle: 6)
        tick(114, -82, idle: 10)
        precondition(!gate.dimmed)
        tick(120, -82, idle: 16)
        precondition(gate.dimmed)
        print("LE departure, hysteresis, inactivity, stale signal and return checks passed")
    }
}
