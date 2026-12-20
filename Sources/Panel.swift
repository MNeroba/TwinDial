import AppKit
import SwiftUI
import OSLog

@MainActor
final class Panel: ObservableObject, Identifiable {
    let id: CGDirectDisplayID
    let name: String
    let native = DisplayServicesBrightnessProvider()
    @Published private(set) var route = Route.probing
    @Published private(set) var brightness: Float = 1
    @Published private(set) var volume: Float?
    @Published private(set) var checkingSound = true
    @Published private(set) var error = ""
    @Published private(set) var hdr = false
    private var bus: ExternalDisplayDDC?
    private var bMax = 100, vMax = 100
    private var savedVolume: Float?
    private var overlay: NSWindow?
    private var probe: Task<Void, Never>?
    private var lightWriter: Task<Void, Never>?
    private var audioWriter: Task<Void, Never>?
    private var lightRevision = 0, audioRevision = 0
    private var generation = 0
    private var active = true
    private let log = Logger(subsystem: "lv.mneroba.TwinDial", category: "Display")
    private var confirmedLight: Float = 1
    private var deferredRebind = false
    private var skipNative = false
    private var hadVolume = false
    private var hadDDC = false
    private var retry: Task<Void, Never>?
    private var attempts = 0
    private let retryDelays: [Duration]
    private var pendingStep: Float = 0

    init(id: CGDirectDisplayID, name: String,
         retryDelays: [Duration] = [.seconds(1), .seconds(3), .seconds(9)]) {
        self.retryDelays = retryDelays
        self.id = id
        self.name = name
    }

    var screen: NSScreen? { NSScreen.screens.first { $0.displayID == id } }

    func retire() {
        active = false
        retry?.cancel()
        generation += 1
        probe?.cancel()
        lightWriter?.cancel()
        audioWriter?.cancel()
        hideOverlay()
    }

    private func hideOverlay() {
        overlay?.orderOut(nil)
        overlay = nil
    }

    private func dim(_ value: Float) {
        guard value < 0.999, let screen else { hideOverlay(); return }
        if overlay == nil {
            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.ignoresMouseEvents = true
            window.isOpaque = false
            window.hasShadow = false
            window.backgroundColor = .black
            window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            window.isReleasedWhenClosed = false
            window.setAccessibilityElement(false)
            overlay = window
        }
        overlay?.setFrame(screen.frame, display: false)
        overlay?.alphaValue = CGFloat(1 - value) * 0.90
        overlay?.orderFrontRegardless()
    }

    private func recover() {
        guard active, retry == nil, attempts < retryDelays.count else { return }
        let delay = retryDelays[attempts]
        attempts += 1
        log.notice("Scheduling display recovery attempt \(self.attempts)")
        retry = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.retry = nil
            self.refresh(rebind: true, automatic: true)
        }
    }

    private func writerFinished() {
        if deferredRebind && lightWriter == nil && audioWriter == nil {
            deferredRebind = false
            refresh(rebind: true, automatic: true)
        }
    }

    func refresh(rebind: Bool = false, automatic: Bool = false) {
        guard active else { return }
        if let overlay, let screen { overlay.setFrame(screen.frame, display: false) }
        let nowHDR = native.isHDREnabled(for: id)
        let changed = hdr != nowHDR
        if changed || (rebind && !automatic) {
            skipNative = false
            attempts = 0
        }
        if !changed && (lightWriter != nil || audioWriter != nil) {
            deferredRebind = deferredRebind || rebind
            return
        }
        if !changed && !rebind && probe != nil { return }
        deferredRebind = false
        retry?.cancel()
        retry = nil
        generation += 1
        let token = generation
        probe?.cancel()
        if changed || rebind {
            lightWriter?.cancel()
            audioWriter?.cancel()
            lightWriter = nil
            audioWriter = nil
            bus = nil
            volume = nil
        }
        hdr = nowHDR
        error = ""
        checkingSound = true
        let previous = route
        if changed || rebind { route = .probing }
        let lightStart = lightRevision, audioStart = audioRevision
        let display = id, control = native, existing = bus
        let tryNative = nowHDR && !skipNative && control.isAvailable
        probe = Task {
            let (device, level) = await Task.detached(priority: .userInitiated) {
                let ddc = existing?.isBound == true ? existing : ExternalDisplayDDC(displayID: display)
                let value = tryNative && control.canChangeBrightness(for: display) ? control.brightness(for: display) : nil
                return (ddc, value)
            }.value
            guard token == generation else { return }
            bus = device
            let useNative = Route.choose(hdr: nowHDR, adjustable: level != nil, native: level, ddc: false) == .hdr
            let hardware = useNative ? nil : Dial.reading(await device?.read(.brightness))
            guard token == generation else { return }
            if lightStart == lightRevision {
                if useNative, let level {
                    route = .hdr
                    brightness = level
                    hideOverlay()
                } else if let hardware {
                    route = .ddc
                    brightness = hardware.0
                    bMax = hardware.1
                    hideOverlay()
                } else {
                    route = .dim
                    if previous != .dim && overlay == nil { brightness = 1 }
                    dim(brightness)
                }
                confirmedLight = brightness
                if route == .ddc { hadDDC = true }
                if pendingStep != 0 {
                    let step = pendingStep
                    pendingStep = 0
                    adjust(step)
                }
            }
            let sound = Dial.reading(await device?.read(.volume))
            guard token == generation else { return }
            if audioStart == audioRevision {
                volume = sound?.0
                vMax = sound?.1 ?? 100
            }
            let failures = await device?.consecutiveIOFailures ?? 0
            guard token == generation else { return }
            if sound != nil { hadVolume = true }
            let lost = (hadVolume && sound == nil) || (hadDDC && route == .dim)
            if lost || failures >= 3 || (rebind && attempts == 0 && (device == nil || route == .dim)) {
                recover()
            } else if retry == nil {
                attempts = 0
            }
            checkingSound = false
            probe = nil
        }
    }

    func adjust(_ step: Float) {
        if native.isHDREnabled(for: id) != hdr { refresh(rebind: true) }
        guard route != .probing else {
            pendingStep = max(-1, min(1, pendingStep + step))
            return
        }
        var base = brightness
        if route == .hdr && lightWriter == nil, let live = native.brightness(for: id),
           live.isFinite, (0...1).contains(live) { base = live }
        setLight(base + step)
    }

    func setLight(_ value: Float) {
        guard active, route != .probing else { return }
        if native.isHDREnabled(for: id) != hdr { refresh(rebind: true); return }
        lightRevision += 1
        brightness = Dial.clamp(value)
        error = ""
        if route == .dim { confirmedLight = brightness; dim(brightness); return }
        guard lightWriter == nil else { return }
        let token = generation, display = id, control = native
        lightWriter = Task {
            defer {
                if token == generation {
                    lightWriter = nil
                    writerFinished()
                }
            }
            while active && token == generation {
                let revision = lightRevision, target = brightness
                let actual: Float?
                if route == .hdr {
                    actual = await Task.detached(priority: .userInitiated) {
                        guard control.isHDREnabled(for: display), control.canChangeBrightness(for: display),
                              control.setBrightness(target, for: display) else { return nil as Float? }
                        try? await Task.sleep(nanoseconds: 45_000_000)
                        return control.brightness(for: display)
                    }.value
                } else {
                    let ok = await bus?.write(.brightness, Int((target * Float(bMax)).rounded()))
                    guard token == generation else { return }
                    if revision != lightRevision { continue }
                    actual = ok == true ? Dial.reading(await bus?.read(.brightness))?.0 : nil
                }
                guard token == generation else { return }
                if revision != lightRevision { continue }
                if let actual, actual.isFinite, (0...1).contains(actual) {
                    confirmedLight = actual
                    brightness = actual
                    if abs(actual - target) > 0.035 { error = "Display returned a different brightness." }
                } else {
                    brightness = confirmedLight
                    log.error("Brightness write unconfirmed on \(self.route.rawValue, privacy: .public)")
                    if route == .hdr {
                        skipNative = true
                        deferredRebind = true
                    } else {
                        error = "Brightness unconfirmed. Last known level shown."
                        recover()
                    }
                }
                break
            }
        }
    }

    func toggleMute() {
        guard let current = volume else { return }
        if current > 0 { savedVolume = current; setSound(0) }
        else { setSound(savedVolume ?? 0.15) }
    }

    func setSound(_ value: Float) {
        guard active, volume != nil, let bus else { return }
        audioRevision += 1
        volume = Dial.clamp(value)
        error = ""
        guard audioWriter == nil else { return }
        let token = generation
        audioWriter = Task {
            defer {
                if token == generation {
                    audioWriter = nil
                    writerFinished()
                }
            }
            while active && token == generation, let level = volume {
                let revision = audioRevision
                let ok = await bus.write(.volume, Int((level * Float(vMax)).rounded()))
                guard token == generation else { return }
                if revision != audioRevision { continue }
                let actual = ok ? Dial.reading(await bus.read(.volume))?.0 : nil
                guard token == generation else { return }
                if revision != audioRevision { continue }
                volume = actual
                if actual == nil {
                    error = "Volume unavailable. Check DDC/CI."
                    log.error("Volume write unconfirmed")
                    recover()
                }
                else if abs((actual ?? 0) - level) > 0.035 { error = "Display returned a different volume." }
                break
            }
        }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
