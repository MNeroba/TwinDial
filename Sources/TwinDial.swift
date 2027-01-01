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
        audio.start()
        detect()
        if !MediaKeyTap.isAccessibilityTrusted && !UserDefaults.standard.bool(forKey: "didAskForMediaKeys") {
            UserDefaults.standard.set(true, forKey: "didAskForMediaKeys")
            request()
        }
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

    func detect() {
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

    var linked: () -> Bool = { false }
    func handle(_ action: MediaKeyAction, fine: Bool) -> Bool {
        let step = action.signedDelta(fineStep: fine)
        if action.isBrightness {
            let mouse = NSEvent.mouseLocation
            guard let panel = panels.first(where: { $0.screen?.frame.contains(mouse) == true }) else { return false }
            panel.adjust(step, feedback: hud.begin(.brightness, name: panel.name, display: panel.id))
            if linked() {
                for other in panels where other !== panel { other.adjust(step) }
            }
        } else {
            guard let current = AudioOutputInfo.currentDefaultOutput(),
                  let index = current.displayIndex(in: panels.map(\.name)),
                  panels[index].volume != nil else { return false }
            let panel = panels[index]
            let feedback = hud.begin(.volume, name: panel.name, display: panel.id)
            if action == .muteToggle { panel.mute(feedback: feedback) }
            else { panel.adjustSound(step, feedback: feedback) }
        }
        return true
    }
}

@MainActor
final class MenuBarController: NSObject, NSApplicationDelegate {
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
        NSApp.activate()
        preferences?.makeKeyAndOrderFront(nil)
    }
    private var item: NSStatusItem?
    private var observation: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        desk.panelVisible = { [weak self] in self?.panel.isShown == true }
        desk.settings = { [weak self] in self?.showPreferences() }
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item = status
        guard let button = status.button else { return }
        button.target = self
        button.action = #selector(clicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        panel.behavior = .transient
        panel.contentViewController = NSHostingController(rootView: Popover(awake: awake, controls: controls, desk: desk, audio: controls.audio))
        observation = awake.$interval.sink { [weak button] interval in
            let active = interval != nil
            button?.image = active
                ? NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: "TwinDial, Keep Awake active")
                : StatusIcon.standard
            button?.toolTip = active ? L("Right-click to stop Keep Awake") : L("Right-click to keep awake indefinitely")
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        desk.updates.onQuit(automatic: desk.data.automaticInstall && desk.data.automaticChecks)
    }

    @objc private func clicked(_ button: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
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
            panel.contentViewController?.view.window?.makeKey()
        }
    }
}

@main
struct TwinDialApp: App {
    @NSApplicationDelegateAdaptor(MenuBarController.self) private var controller
    var body: some Scene { Settings { EmptyView() } }
}
