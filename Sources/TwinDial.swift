import AppKit
import Combine
import CoreAudio
import OSLog
import ServiceManagement
import SwiftUI

@MainActor
final class Controls: NSObject, ObservableObject {
    @Published var panels: [Panel] = []
    @Published var listening = false
    @Published var output = ""
    @Published var login = SMAppService.mainApp.status == .enabled
    @Published var loginError = ""
    @Published var indicator = ""
    private var indicatorRevision = 0
    private var clearIndicator: Task<Void, Never>?
    private var recovery: Task<Void, Never>?
    private var reload: Task<Void, Never>?
    private var tap: MediaKeyTap?
    private let log = Logger(subsystem: "lv.mneroba.TwinDial", category: "Controls")
    private var outputListener: AudioObjectPropertyListenerBlock?
    private var watchdog: Task<Void, Never>?
    @Published private(set) var audioTarget: CGDirectDisplayID?
    @Published private(set) var trusted = false

    override init() {
        super.init()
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
        observeOutput()
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30), tolerance: .seconds(5)) }
                catch { return }
                guard let self else { return }
                self.checkAccess()
                if self.outputListener == nil { self.observeOutput() }
            }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(stop),
            name: NSApplication.willTerminateNotification, object: nil)
    }

    private var outputAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private func observeOutput() {
        var address = outputAddress
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in self?.updateOutput() }
        }
        let result = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),
                                                         &address, .main, listener)
        if result == noErr {
            outputListener = listener
            updateOutput()
        } else { log.error("CoreAudio listener unavailable, status \(result)") }
    }

    @objc private func stop() {
        watchdog?.cancel()
        recovery?.cancel()
        reload?.cancel()
        tap?.stop()
        for panel in panels { panel.retire() }
        if let outputListener {
            var address = outputAddress
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),
                                                   &address, .main, outputListener)
            self.outputListener = nil
        }
    }

    @objc func schedule() {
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
        updateOutput()
        for item in panels { item.refresh(rebind: true) }
    }

    func updateOutput() {
        let current = AudioOutputInfo.currentDefaultOutput()
        output = current?.name ?? "No audio output"
        if let current, current.transport != .other,
           let index = Dial.audioIndex(current.name, names: panels.map(\.name)) {
            audioTarget = panels[index].id
        } else { audioTarget = nil }
    }

    func opened() {
        updateOutput()
        checkAccess()
        let status = SMAppService.mainApp.status
        login = status == .enabled
        loginError = status == .requiresApproval ? "Allow TwinDial in Login Items." : ""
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
            loginError = SMAppService.mainApp.status == .requiresApproval ? "Allow TwinDial in Login Items." : ""
        } catch { loginError = error.localizedDescription }
        login = SMAppService.mainApp.status == .enabled
    }

    func handle(_ action: MediaKeyAction, fine: Bool) -> Bool {
        let step = action.signedDelta(fineStep: fine)
        if action.isBrightness {
            let mouse = NSEvent.mouseLocation
            guard let panel = panels.first(where: { $0.screen?.frame.contains(mouse) == true }) else { return false }
            panel.adjust(step, feedback: feedback("☀"))
        } else {
            guard let current = AudioOutputInfo.currentDefaultOutput(), current.transport != .other,
                  let index = Dial.audioIndex(current.name, names: panels.map(\.name)),
                  panels[index].volume != nil else { return false }
            let panel = panels[index]
            if action == .muteToggle { panel.mute(feedback: feedback("♪")) }
            else { panel.adjustSound(step, feedback: feedback("♪")) }
        }
        return true
    }

    private func feedback(_ symbol: String) -> (Float?) -> Void {
        indicatorRevision += 1
        let revision = indicatorRevision
        flash("…")
        return { [weak self] value in
            guard let self, self.indicatorRevision == revision else { return }
            self.flash(value.map { "\(symbol) \(Int(($0 * 100).rounded()))%" } ?? "\(symbol) ?")
        }
    }

    func flash(_ text: String) {
        clearIndicator?.cancel()
        indicator = text
        clearIndicator = Task {
            try? await Task.sleep(nanoseconds: 950_000_000)
            if !Task.isCancelled { indicator = "" }
        }
    }
}

@MainActor
final class MenuBarController: NSObject, NSApplicationDelegate {
    private let controls = Controls()
    private let awake = KeepAwake()
    private let panel = NSPopover()
    private var item: NSStatusItem?
    private var observation: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item = status
        guard let button = status.button else { return }
        button.target = self
        button.action = #selector(clicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        panel.behavior = .transient
        panel.contentViewController = NSHostingController(rootView: Popover(awake: awake, controls: controls))
        observation = controls.$indicator.combineLatest(awake.$interval).sink { [weak button] text, interval in
            let active = interval != nil
            let name = active ? "cup.and.saucer.fill" : "slider.horizontal.3"
            let label = active ? "TwinDial, Keep Awake active" : "TwinDial"
            button?.title = text
            button?.image = text.isEmpty ? NSImage(systemSymbolName: name, accessibilityDescription: label) : nil
            button?.toolTip = active ? "Right-click to stop Keep Awake" : "Right-click to keep awake indefinitely"
        }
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
