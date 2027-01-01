import SwiftUI

// Construct the actual SwiftUI views with no event taps, hardware writes or app launch.
@main @MainActor
struct InterfaceTests {
    static func size<V: View>(_ view: V) -> CGSize {
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        precondition(size.width > 0 && size.height > 0 && size.height.isFinite)
        host.setFrameSize(size)
        host.layoutSubtreeIfNeeded()
        return size
    }

    static func main() {
        let app = NSApplication.shared
        if app.applicationIconImage == nil { app.applicationIconImage = NSImage(size: NSSize(width: 32, height: 32)) }
        precondition(StatusIcon.standard.isTemplate && !StatusIcon.active.isTemplate)
        precondition(StatusIcon.active.size == StatusIcon.standard.size)
        let full = CGRect(x: -1440, y: 0, width: 1440, height: 900)
        let shade = DisplayShade(frame: full)
        precondition(shade.frame == full && shade.ignoresMouseEvents && !shade.canBecomeKey)
        precondition(shade.level.rawValue > NSWindow.Level.statusBar.rawValue)
        precondition(shade.level.rawValue > NSWindow.Level.mainMenu.rawValue)
        print("Full-frame click-through shade above menu bar passed")
        let controls = Controls()
        let awake = KeepAwake(power: PowerRequest(acquire: { _ in 1 }, release: { _ in true }))
        let desk = Workspace(controls, awake)
        controls.panels = [Panel(id: 1, name: "X27U"), Panel(id: 2, name: "Dell")]
        let profile = DeskProfile(name: "Evening", symbol: "moon.fill", tint: "teal")
        let rule = DeskRule(profile: profile.id, trigger: .window, minute: 1320,
                            extra: [RuleCondition(trigger: .ac)], days: [2,3,4,5,6], priority: 10,
                            restore: true, endMinute: 360)
        desk.data = DeskData(profiles: [profile], rules: [rule])
        desk.data.preferences.dimming.select("ble:watch", name: "Apple Watch")
        desk.data.preferences.dimming.apply(SignalCalibration(desk: -52, away: -76, threshold: -68, returnThreshold: -60))
        for index in 0..<18 { desk.proximity.recordEvent("Signal " + String(index)) }
        precondition(desk.proximity.history.count == 16 && desk.proximity.history[0].hasSuffix("Signal 17"))
        desk.input = AudioOutput(id: .init(object: 1234, uid: "test"), name: "Test input", transport: .usb)
        desk.inputs = [desk.input!]
        desk.gain = 0.3
        desk.micMuted = false
        for code in ["en", "ru", "lv"] {
            desk.language = code
            for section in 0...7 {
                desk.section = section
                let frame = size(Preferences(desk: desk, controls: controls, audio: controls.audio))
                precondition(frame.width == 770)
            }
            _ = size(RuleEditor(desk: desk, audio: controls.audio, controls: controls, rule: rule))
            _ = size(ProfileEditor(desk: desk, audio: controls.audio, controls: controls, profile: profile))
            func measure() -> CGSize {
                size(Popover(awake: awake, controls: controls, desk: desk, audio: controls.audio))
            }
            desk.data.preferences.compact = false
            desk.data.preferences.collapsed = []
            let regular = measure()
            desk.data.preferences.compact = true
            let compact = measure()
            desk.data.preferences.collapsed = Set(desk.data.preferences.order)
            let folded = measure()
            precondition(regular.width == 390 && compact.height < regular.height && folded.height < compact.height)
            print("Interface \(code): regular \(regular), compact \(compact), collapsed \(folded)")
        }
        print("Interface checks passed")
        controls.panels = []
        var work = DeskProfile(name: "Work")
        work.awake = .system
        work.duration = .hour
        let trigger = DeskRule(profile: work.id, trigger: .app, value: "test", restore: true)
        desk.data = DeskData(profiles: [work], rules: [trigger])
        let idle = DeskSnapshot()
        var running = idle
        running.apps = ["test"]
        desk.evaluate(idle)
        desk.evaluate(running)
        precondition(awake.active && awake.mode == .system && desk.last == work.id)
        desk.evaluate(running)
        precondition(desk.history.count == 1, "Do not repeat a held condition")
        desk.evaluate(idle)
        precondition(!awake.active && desk.last == nil, "Restore inactive Keep Awake")
        desk.pause(30)
        desk.evaluate(running)
        precondition(!awake.active)
        desk.pause(0)
        desk.evaluate(running)
        precondition(!awake.active, "Do not replay an app launch on resume")
        desk.evaluate(idle)
        desk.evaluate(running)
        precondition(awake.active)
        desk.apply(profile)
        desk.evaluate(idle)
        precondition(desk.last == profile.id, "Manual profile cancels restore")
        var morning = DeskProfile(name: "Morning")
        morning.awake = .display
        let hours = DeskRule(profile: morning.id, trigger: .window, minute: 480, priority: 10, restore: true, endMinute: 1080)
        var high = trigger
        high.priority = 50
        high.trigger = .running
        desk.data = DeskData(profiles: [morning, work], rules: [hours, high])
        running.minute = 475
        desk.evaluate(running)
        precondition(desk.last == work.id)
        running.minute = 480
        desk.evaluate(running)
        precondition(desk.last == work.id)
        running.apps = []
        running.minute = 540
        desk.evaluate(running)
        precondition(desk.last == morning.id && awake.mode == .display)
        awake.start(.five, mode: .system)
        running.minute = 1080
        desk.evaluate(running)
        precondition(awake.mode == .system && awake.interval == .five, "Preserve manual timer")
        desk.apply(desk.newProfile())
        precondition(awake.interval == .five)
        awake.stop()
        desk.data = DeskData(profiles: [morning, work], rules: [hours, high])
        running.minute = 600
        desk.evaluate(running)
        precondition(awake.active && awake.mode == .display, "Start in an existing schedule")
        running.apps = ["test"]
        desk.evaluate(running)
        precondition(awake.mode == .system)
        desk.data.automation = false
        precondition(!awake.active, "Disable unwinds all reversible layers")
        print("Automation lifecycle checks passed")
    }
}
