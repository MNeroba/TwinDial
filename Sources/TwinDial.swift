import AppKit
import Combine
import OSLog
import ServiceManagement
import SwiftUI

@MainActor
final class Controls: NSObject, ObservableObject {
    @Published var panels: [Panel] = []
    @Published var listening = false
    let audio = AudioOutputs()
    @Published var login = SMAppService.mainApp.status == .enabled
    @Published var loginError = ""
    let hud = LevelHUD()
    private var recovery: Task<Void, Never>?
    private var reload: Task<Void, Never>?
    private var tap: MediaKeyTap?
    private let log = Logger(subsystem: "lv.mneroba.TwinDial", category: "Controls")
    private var watchdog: Task<Void, Never>?
    @Published private(set) var trusted = false

    override init() {
        super.init()
        #if INTERFACE_TEST
        return
        #else
        audio.start()
        detect()
        NotificationCenter.default.addObserver(self, selector: #selector(schedule), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for event in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(schedule), name: event, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(checkAccess), name: NSApplication.didBecomeActiveNotification, object: nil)
        checkAccess()
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30), tolerance: .seconds(5)) }
                catch { return }
                guard let self else { return }
                self.checkAccess()
                self.audio.refresh()
            }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(stop),
            name: NSApplication.willTerminateNotification, object: nil)
        #endif
    }

    @objc private func stop() {
        watchdog?.cancel()
        recovery?.cancel()
        reload?.cancel()
        tap?.stop()
        for panel in panels { panel.retire() }
        hud.dismiss()
        audio.stop()
    }

    @objc func schedule() {
        hud.dismiss()
        reload?.cancel()
        reload = Task {
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard !Task.isCancelled else { return }
            detect()
            checkAccess()
        }
    }

    @Published var refreshing = false
    private var refreshIndicator: Task<Void, Never>?
    func detect() {
        refreshing = true
        refreshIndicator?.cancel()
        refreshIndicator = Task { [weak self] in
            for _ in 0..<75 {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                if self?.panels.contains(where: { $0.checkingSound }) != true { break }
            }
            self?.refreshing = false
        }
        let old = panels
        var next: [Panel] = []
        for screen in NSScreen.screens {
            guard let id = screen.displayID, CGDisplayIsBuiltin(id) == 0,
                  CGDisplayIsInMirrorSet(id) == 0 else { continue }
            let name = screen.localizedName
            let current = old.first { $0.id == id && $0.name == name } ?? Panel(id: id, name: name)
            next.append(current)
        }
        for item in old where !next.contains(where: { $0 === item }) { item.retire() }
        panels = next
        audio.refresh()
        for item in panels { item.refresh(rebind: true) }
    }

    func opened() {
        audio.refresh()
        checkAccess()
        let status = SMAppService.mainApp.status
        login = status == .enabled
        loginError = status == .requiresApproval ? L("Allow TwinDial in Login Items.") : ""
        for item in panels { item.refresh() }
    }

    @objc func checkAccess() {
        let allowed = MediaKeyTap.isAccessibilityTrusted
        if allowed != trusted { trusted = allowed }
        if !allowed {
            if listening { log.notice("Accessibility revoked") }
            tap?.stop()
            tap = nil
            if listening { listening = false }
            return
        }
        if tap?.isEnabled != true {
            tap?.stop()
            let next = MediaKeyTap { [weak self] key, fine in self?.handle(key, fine: fine) ?? false }
            if next.start() { tap = next }
        }
        let enabled = tap?.isEnabled == true
        if enabled != listening {
            listening = enabled
            log.notice("Media key capture active: \(enabled)")
        }
    }

    func request() {
        if !MediaKeyTap.isAccessibilityTrusted {
            MediaKeyTap.promptForAccessibility()
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
        recovery?.cancel()
        recovery = Task {
            for _ in 0..<90 {
                guard !Task.isCancelled else { return }
                checkAccess()
                if listening { return }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            loginError = SMAppService.mainApp.status == .requiresApproval ? L("Allow TwinDial in Login Items.") : ""
        } catch { loginError = error.localizedDescription }
        login = SMAppService.mainApp.status == .enabled
    }

    var onManual: (Panel, Bool) -> Void = { _,_ in }
    var absoluteLink: () -> Bool = { false }
    var linked: () -> Bool = { false }
    func handle(_ action: MediaKeyAction, fine: Bool) -> Bool {
        let step = action.signedDelta(fineStep: fine)
        if action.isBrightness {
            let mouse = NSEvent.mouseLocation
            guard let panel = panels.first(where: { $0.screen?.frame.contains(mouse) == true }) else { return false }
            onManual(panel, false)
            let common = panel.brightness + step
            panel.adjust(step, feedback: hud.begin(.brightness, name: panel.name, display: panel.id))
            if linked() {
                for other in panels where other !== panel {
                    onManual(other, false)
                    if absoluteLink() { other.setLight(common) } else { other.adjust(step) }
                }
            }
        } else {
            guard let current = AudioOutputInfo.currentDefaultOutput(),
                  let index = current.displayIndex(in: panels.map(\.name)),
                  panels[index].volume != nil else { return false }
            let panel = panels[index]
            let feedback = hud.begin(.volume, name: panel.name, display: panel.id)
            onManual(panel, true)
            if action == .muteToggle { panel.mute(feedback: feedback) }
            else { panel.adjustSound(step, feedback: feedback) }
        }
        return true
    }
}

@MainActor
final class MenuBarController: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let controls = Controls()
    private let awake = KeepAwake()
    private lazy var desk = Workspace(controls, awake)
    private let panel = NSPopover()
    private var preferences: NSWindow?

    private func showPreferences() {
        panel.performClose(nil)
        if preferences == nil {
            let view = Preferences(desk: desk, controls: controls, audio: controls.audio)
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.title = "TwinDial"
            window.isReleasedWhenClosed = false
            window.center()
            preferences = window
        }
        desk.refreshInputs()
        if desk.section == 2 && desk.distanceConfig.enabled { desk.proximity.configure(desk.distanceConfig, preview: true) }
        NSApp.activate()
        preferences?.makeKeyAndOrderFront(nil)
    }
    private var item: NSStatusItem?
    private var observers = Set<AnyCancellable>()
    private var tooltip: Task<Void, Never>?
    private var countdown: Task<Void, Never>?

    private func updateClock() {
        countdown?.cancel()
        guard let button = item?.button else { return }
        button.title = ""
        guard desk.data.preferences.countdown, awake.active, awake.timed else { return }
        countdown = Task { [weak self, weak button] in
            while !Task.isCancelled {
                guard let self, self.awake.timed, let button else { return }
                button.title = " " + self.awake.remaining
                do { try await Task.sleep(for: .seconds(1), tolerance: .milliseconds(50)) } catch { return }
            }
        }
    }

    private func stylePanel(pinned: Bool) {
        panel.behavior = pinned ? .applicationDefined : .transient
        if let window = panel.contentViewController?.view.window {
            window.level = pinned ? .floating : .popUpMenu
            window.alphaValue = CGFloat(desk.data.preferences.opacity) / 100
        }
    }

    func popoverDidClose(_ notification: Notification) {
        desk.meter.stop()
    }

    @objc private func menuAction(_ sender: NSMenuItem) {
        switch sender.tag {
        case 1: awake.toggle()
        case 2: desk.toggleMic()
        case 3: desk.data.preferences.compact.toggle()
        case 4: showPreferences()
        case 5: NSApp.terminate(nil)
        case 6: desk.pause(desk.pausedUntil == nil ? 60 : 0)
        default:
            if let id = sender.representedObject as? UUID, let p = desk.data.profiles.first(where: { $0.id == id }) {
                desk.apply(p)
            }
        }
    }

    private func context(_ button: NSStatusBarButton) {
        let menu = NSMenu()
        func add(_ title: String, _ symbol: String, _ tag: Int, checked: Bool = false, profile: UUID? = nil) {
            let item = NSMenuItem(title: title, action: #selector(menuAction(_:)), keyEquivalent: "")
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.state = checked ? .on : .off
            item.target = self
            item.tag = tag
            item.representedObject = profile
            menu.addItem(item)
        }
        desk.refreshInputs()
        add(L("Keep Awake"), "cup.and.saucer", 1, checked: awake.active)
        if let muted = desk.micMuted { add(muted ? L("Unmute microphone") : L("Mute microphone"), "mic", 2) }
        if !desk.data.profiles.isEmpty {
            menu.addItem(.separator())
            for p in desk.data.profiles {
                add(p.name, p.symbol ?? "square.stack", 0, checked: desk.last == p.id, profile: p.id)
            }
        }
        menu.addItem(.separator())
        if desk.data.automation {
            add(desk.pausedUntil == nil ? L("Pause") + " · " + L("Automation") + " 1 " + L("hr") :
                L("Resume") + " · " + L("Automation"), "bolt", 6)
        }
        add(L("Compact mode"), "rectangle.compress.vertical", 3, checked: desk.data.preferences.compact)
        add(L("Settings"), "gearshape", 4)
        add(L("Quit"), "power", 5)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        desk.panelVisible = { [weak self] in self?.panel.isShown == true }
        desk.settings = { [weak self] in self?.showPreferences() }
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item = status
        guard let button = status.button else { return }
        button.target = self
        button.action = #selector(clicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        panel.delegate = self
        tooltip = Task { [weak self, weak button] in
            while !Task.isCancelled {
                guard let self, let button else { return }
                var lines = ["TwinDial"]
                if let p = self.desk.data.profiles.first(where: { $0.id == self.desk.last }) {
                    lines.append(p.name + (self.desk.modified ? " •" : ""))
                }
                if let out = self.controls.audio.current {
                    lines.append(out.name + (self.controls.audio.level.map { " · " + $0.volume.formatted(.percent.precision(.fractionLength(0))) } ?? ""))
                }
                if self.desk.micMuted == true { lines.append(L("Microphone") + " · " + L("Muted")) }
                if self.awake.active {
                    lines.append(L(self.awake.mode.rawValue) + " · " + (self.awake.limit == .none ? self.awake.remaining : self.awake.limit.title))
                } else { lines.append(L("Keep Awake") + " ⌥ + " + L("Click")) }
                button.toolTip = lines.joined(separator: "\n")
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }
        desk.$pinned.sink { [weak self] value in
            self?.stylePanel(pinned: value)
        }.store(in: &observers)
        desk.$data.map { $0.preferences.countdown }.removeDuplicates().sink { [weak self] _ in
            Task { @MainActor in self?.updateClock() }
        }.store(in: &observers)
        panel.contentViewController = NSHostingController(rootView: Popover(awake: awake, controls: controls, desk: desk, audio: controls.audio))
        awake.$interval.sink { [weak self, weak button] interval in
            Task { @MainActor in self?.updateClock() }
            button?.imagePosition = .imageLeading
            let active = interval != nil
            button?.image = active ? StatusIcon.active : StatusIcon.standard
            button?.toolTip = "TwinDial · " + L("Keep Awake") + " ⌥ + " + L("Click")
        }.store(in: &observers)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard desk.proximity.displays.busy else { return .terminateNow }
        Task { @MainActor in
            await desk.proximity.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        desk.meter.stop()
        desk.flush()
        desk.saveVolumes()
        desk.updates.onQuit(automatic: desk.data.automaticInstall && desk.data.automaticChecks)
    }

    @objc private func clicked(_ button: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            context(button)
            return
        }
        if NSApp.currentEvent?.modifierFlags.contains(.option) == true {
            awake.toggle()
            if awake.error == nil || panel.isShown { return }
        }
        if panel.isShown {
            panel.performClose(nil)
        } else {
            controls.opened()
            desk.opened()
            NSApp.activate()
            panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            stylePanel(pinned: desk.pinned)
            panel.contentViewController?.view.window?.makeKey()
        }
    }
}

#if !INTERFACE_TEST
@main
struct TwinDialApp: App {
    @NSApplicationDelegateAdaptor(MenuBarController.self) private var controller
    var body: some Scene { Settings { EmptyView() } }
}
#endif
