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
    @Published private(set) var brightnessError = ""
    @Published private(set) var volumeError = ""
    @Published private(set) var hdr = false
    // IORegistry can change between two panels' discovery walks. Check ownership
    // again when publishing on the main actor, even after a unique snapshot match.
    private static let owners = NSMapTable<NSNumber, Panel>.strongToWeakObjects()
    private var bus: ExternalDisplayDDC?

    private enum Change {
        case absolute(Float), step(Float), mute
    }

    /// One writer per feature. Relative changes wait for a live value, while a slider
    /// position supersedes earlier input, including a read that is still in flight.
    @MainActor private final class Level {
        let feature: ExternalDisplayDDC.Feature
        var maximum = 100
        var confirmed: Float = 1
        var changes: [Change] = []
        var hasAbsoluteTarget: Bool {
            if case .absolute = changes.first { return true }
            return false
        }
        var revision = 0
        var attempts = 0
        var writer: Task<Void, Never>?
        var feedback: ((Float?) -> Void)?

        init(_ feature: ExternalDisplayDDC.Feature) { self.feature = feature }

        func cancel() {
            writer?.cancel()
            writer = nil
            changes.removeAll()
            feedback = nil
        }
    }

    @Published var extended = true
    var floor: Float { extended && (route == .ddc || route == .hdr) ? -0.90 : 0 }
    private func bounded(_ value: Float, for level: Level) -> Float {
        level === light && value.isFinite ? max(floor, min(value, 1)) : Dial.clamp(value)
    }

    // Only keep the software component when the display is still at its minimum.
    private func measured(_ physical: Float, after logical: Float) -> Float {
        physical <= 0.001 && logical < 0 ? max(floor, logical) : physical
    }

    private func shade() {
        if brightness < 0 { dim(1 + brightness / 0.90) }
        else { hideOverlay() }
    }

    private let light = Level(.brightness)
    private let sound = Level(.volume)
    var lightSettled: Bool { light.writer == nil && brightnessError.isEmpty && !deferredRebind && route != .probing }
    var soundSettled: Bool { sound.writer == nil && volume != nil && volumeError.isEmpty && !deferredRebind }
    private var extraBeforeFallback: Float?
    private var savedVolume: Float?
    private var lastService: UInt64?
    private var overlay: NSWindow?
    private var awayID: UUID?
    private var needsRefresh = false

    func reserveBrightness(alternate: Bool = false) -> AwayBrightness? {
        guard active, awayID == nil, lightSettled, probe == nil, brightness >= 0 else { return nil }
        let token = UUID()
        let valid = { [weak self] in self?.awayID == token && self?.active == true }
        let release = { [weak self] in
            guard let self, self.awayID == token else { return }
            self.awayID = nil
            if self.needsRefresh {
                self.needsRefresh = false
                self.refresh(rebind: true)
            }
        }
        let useBus = alternate ? route == .hdr : route == .ddc
        if useBus, let bus, bus.isBound {
            awayID = token
            return .ddc(bus, valid: valid, release: release)
        }
        let useNative = alternate ? route == .ddc : route == .hdr || route == .dim
        if useNative && native.canChangeBrightness(for: id) {
            awayID = token
            return .native(id, provider: native, valid: valid, release: release)
        }
        return nil
    }

    private var probe: Task<Void, Never>?
    private var generation = 0
    private var active = true
    private let log = Logger(subsystem: "lv.mneroba.TwinDial", category: "Display")
    private var deferredRebind = false
    private var skipNative = false
    private var retry: Task<Void, Never>?
    private let retryDelays: [Duration]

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
        light.cancel()
        sound.cancel()
        bus = nil
        hideOverlay()
    }

    private func bind(_ device: ExternalDisplayDDC?) -> ExternalDisplayDDC? {
        guard let device, device.isBound else { return nil }
        let key = NSNumber(value: device.registryEntryID)
        if let owner = Self.owners.object(forKey: key), owner !== self,
           owner.bus?.registryEntryID == device.registryEntryID {
            log.error("DDC service already belongs to another display")
            return nil
        }
        Self.owners.setObject(self, forKey: key)
        return device
    }

    private func hideOverlay() {
        overlay?.orderOut(nil)
        overlay = nil
    }

    private func dim(_ value: Float) {
        guard value < 0.999, let screen else { hideOverlay(); return }
        if overlay == nil {
            overlay = DisplayShade(frame: screen.frame)
        }
        overlay?.setFrame(screen.frame, display: false)
        overlay?.alphaValue = CGFloat(1 - value) * 0.90
        overlay?.orderFrontRegardless()
    }

    private func recover(_ missing: [Level]) {
        guard active, retry == nil, let index = missing.map(\.attempts).min(),
              index < retryDelays.count else { return }
        let delay = retryDelays[index]
        log.notice("Scheduling display recovery attempt \(index + 1)")
        retry = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.retry = nil
            for level in missing { level.attempts += 1 }
            self.refresh(rebind: true, automatic: true)
        }
    }

    func refresh(rebind: Bool = false, automatic: Bool = false) {
        guard active else { return }
        if let overlay, let screen { overlay.setFrame(screen.frame, display: false) }
        if awayID != nil { needsRefresh = true; return }
        let rebind = rebind || bus?.isBound == false
        let nowHDR = native.isHDREnabled(for: id)
        let changed = hdr != nowHDR
        if changed || (rebind && !automatic) {
            skipNative = false
            light.attempts = 0
            sound.attempts = 0
            retry?.cancel()
            retry = nil
        }
        if !changed && (light.writer != nil || sound.writer != nil) {
            if rebind && !automatic {
                // A wake or topology change invalidates queued input. Let any
                // already-issued I/O finish before replacing the binding.
                light.writer?.cancel()
                sound.writer?.cancel()
            }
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
        let previous = route
        if changed || rebind {
            light.cancel()
            sound.cancel()
            bus = nil
            volume = nil
            route = .probing
        }
        hdr = nowHDR
        brightnessError = ""
        volumeError = ""
        checkingSound = true
        let lightStart = light.revision, audioStart = sound.revision
        let display = id, control = native, existing = bus
        let tryNative = nowHDR && !skipNative && control.isAvailable
        probe = Task {
            let (candidate, level) = await Task.detached(priority: .userInitiated) {
                let ddc = existing?.isBound == true ? existing : ExternalDisplayDDC(displayID: display)
                let value = tryNative && control.canChangeBrightness(for: display) ? control.brightness(for: display) : nil
                return (ddc, value)
            }.value
            guard token == generation else { return }
            let device = bind(candidate)
            if lastService != device?.registryEntryID {
                savedVolume = nil
                lastService = device?.registryEntryID
            }
            bus = device
            let useNative = Route.choose(hdr: nowHDR, adjustable: level != nil, native: level, ddc: false) == .hdr
            let hardware = useNative ? nil : Dial.reading(await device?.read(.brightness))
            guard token == generation else { return }
            var missing: [Level] = []
            if lightStart == light.revision {
                if useNative, let level {
                    route = .hdr
                    brightness = measured(level, after: extraBeforeFallback ?? light.confirmed)
                    shade()
                } else if let hardware {
                    route = .ddc
                    brightness = measured(hardware.0, after: extraBeforeFallback ?? light.confirmed)
                    light.maximum = hardware.1
                    shade()
                } else {
                    route = .dim
                    if brightness < 0 { extraBeforeFallback = brightness; brightness = Dial.clamp(1 + brightness / 0.90) }
                    else if previous != .dim && overlay == nil { brightness = 1 }
                    dim(brightness)
                    missing.append(light)
                }
                light.confirmed = brightness
                if route != .dim { light.attempts = 0; extraBeforeFallback = nil }
                if !light.changes.isEmpty { startWriter(light) }
            }
            let audio = Dial.reading(await device?.read(.volume))
            guard token == generation else { return }
            if audioStart == sound.revision {
                volume = audio?.0
                if let audio {
                    sound.maximum = audio.1
                    sound.confirmed = audio.0
                    sound.attempts = 0
                } else {
                    missing.append(sound)
                }
            }
            checkingSound = false
            probe = nil
            recover(missing)
        }
    }

    func adjust(_ step: Float, feedback: ((Float?) -> Void)? = nil) {
        enqueue(.step(step), for: light, feedback: feedback)
    }

    func adjustSound(_ step: Float, feedback: ((Float?) -> Void)? = nil) {
        enqueue(.step(step), for: sound, feedback: feedback)
    }

    func mute(feedback: ((Float?) -> Void)?) { enqueue(.mute, for: sound, feedback: feedback) }
    func setSound(_ value: Float, feedback: ((Float?) -> Void)? = nil) {
        enqueue(.absolute(value), for: sound, feedback: feedback)
    }
    func setLight(_ value: Float, feedback: ((Float?) -> Void)? = nil) {
        enqueue(.absolute(value), for: light, feedback: feedback)
    }

    private func enqueue(_ change: Change, for level: Level, feedback: ((Float?) -> Void)? = nil) {
        guard active, !deferredRebind else { return }
        var change = change
        if level === light {
            if awayID != nil {
                if case .step(let delta) = change { change = .absolute(brightness + delta) }
                awayID = nil
                needsRefresh = false
            }
            if native.isHDREnabled(for: id) != hdr { refresh(rebind: true) }
        } else if volume == nil || bus == nil { return }
        if case .absolute(let value) = change {
            if level === light && route == .probing { return }
            level.changes.removeAll()
            publish(bounded(value, for: level), for: level)
            feedback?(bounded(value, for: level))
        }
        level.changes.append(change)
        level.feedback = feedback
        if level === light { brightnessError = "" } else { volumeError = "" }
        if level === light && route == .probing { return }
        startWriter(level)
    }

    private func publish(_ value: Float, for level: Level) {
        if level === light { brightness = value } else { volume = value }
    }

    private func target(for level: Level, hardware: Bool) -> Float {
        var value = level.confirmed
        for change in level.changes {
            switch change {
            case .absolute(let position): value = bounded(position, for: level)
            case .step(let delta):
                let minimum: Float = hardware ? 1 / Float(level.maximum) : 0
                let step = max(abs(delta), minimum)
                if delta != 0 { value = bounded(value + (delta < 0 ? -step : step), for: level) }
            case .mute:
                if value > 0 { savedVolume = value; value = 0 }
                else { value = savedVolume ?? 0.15 }
            }
        }
        level.changes.removeAll(keepingCapacity: true)
        return value
    }

    private func startWriter(_ level: Level) {
        level.revision += 1
        guard level.writer == nil else { return }
        if level === light && route == .dim {
            extraBeforeFallback = nil
            brightness = target(for: light, hardware: false)
            light.confirmed = brightness
            dim(brightness)
            light.feedback?(brightness)
            light.feedback = nil
            return
        }
        let token = generation
        level.writer = Task {
            await drive(level, token: token)
            guard token == generation else { return }
            level.writer = nil
            if deferredRebind && light.writer == nil && sound.writer == nil {
                refresh(rebind: true, automatic: true)
            }
        }
    }

    private func drive(_ level: Level, token: Int) async {
        guard token == generation, !Task.isCancelled else { return }
        let useNative = level === light && route == .hdr
        let device = bus
        // Every new key burst starts from hardware. A failed read must never turn
        // Volume Down into an absolute write based on an old, possibly louder level.
        if !level.hasAbsoluteTarget {
            let live: (Float, Int)?
            if useNative {
                let control = native, display = id
                live = await Task.detached(priority: .userInitiated) {
                    control.brightness(for: display).map { ($0, 1) }
                }.value
            } else {
                live = Dial.reading(await device?.read(level.feature))
            }
            guard token == generation, !Task.isCancelled else { return }
            if let live, live.0.isFinite, (0...1).contains(live.0) {
                level.confirmed = level === light ? measured(live.0, after: level.confirmed) : live.0
                level.maximum = live.1
            } else if !level.hasAbsoluteTarget {
                fail(level, native: useNative)
                return
            }
        }

        while token == generation && !Task.isCancelled && !level.changes.isEmpty {
            let fromKey = !level.hasAbsoluteTarget
            let logical = target(for: level, hardware: !useNative)
            let requested = max(0, logical)
            if fromKey { level.feedback?(logical) }
            publish(logical, for: level)
            let actual: Float?
            if useNative {
                let tolerance = min(0.035, max(0.005, abs(requested - level.confirmed) / 2))
                actual = await Self.writeNative(native, display: id, target: requested, tolerance: tolerance)
            } else {
                let units = Int((requested * Float(level.maximum)).rounded())
                let ok = await device?.write(level.feature, units)
                guard token == generation, !Task.isCancelled else { return }
                if level.hasAbsoluteTarget { continue }
                let reply = ok == true ? Dial.reading(await device?.read(level.feature)) : nil
                guard token == generation, !Task.isCancelled else { return }
                if let reply { level.maximum = reply.1 }
                actual = reply?.0
            }
            guard token == generation, !Task.isCancelled else { return }
            if level.hasAbsoluteTarget { continue }
            guard let actual, actual.isFinite, (0...1).contains(actual) else {
                fail(level, native: useNative)
                return
            }
            level.confirmed = level === light ? measured(actual, after: logical) : actual
            if level.changes.isEmpty {
                publish(level.confirmed, for: level)
                if level === light { shade() }
                let tolerance = useNative ? 0.035 : max(0.035, 0.5 / Float(level.maximum))
                if abs(actual - requested) > tolerance {
                    if level === light { brightnessError = L("Display returned a different brightness.") }
                    else { volumeError = L("Display returned a different volume.") }
                }
                level.feedback?(level.confirmed)
                level.feedback = nil
            }
        }
    }

    // Allow a slow HDR transition to settle before treating an acknowledged but
    // ineffective write as unavailable. Never replay a target on the fallback route.
    private nonisolated static func writeNative(_ control: DisplayServicesBrightnessProvider,
                                               display: UInt32, target: Float, tolerance: Float) async -> Float? {
        guard !Task.isCancelled, control.isHDREnabled(for: display),
              control.canChangeBrightness(for: display), control.setBrightness(target, for: display) else { return nil }
        for delay in [45, 100, 160] {
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return nil }
            guard control.isHDREnabled(for: display) else { return nil }
            if let value = control.brightness(for: display), (0...1).contains(value),
               abs(value - target) <= tolerance { return value }
        }
        return nil
    }

    private func fail(_ level: Level, native: Bool) {
        level.changes.removeAll()
        level.feedback?(nil)
        level.feedback = nil
        if level === light {
            brightness = light.confirmed
            shade()
            brightnessError = L("Brightness unconfirmed. Last known level shown.")
        } else {
            volume = nil
            volumeError = L("Volume unavailable. Check DDC/CI.")
        }
        let message = level === light ? brightnessError : volumeError
        log.error("Level unconfirmed: \(message, privacy: .public)")
        if native {
            skipNative = true
            deferredRebind = true
        } else {
            recover([level])
        }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
