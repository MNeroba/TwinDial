import AppKit

// Borderless windows can still be constrained below the menu bar by AppKit.
@MainActor
final class DisplayShade: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        ignoresMouseEvents = true
        isOpaque = false
        hasShadow = false
        backgroundColor = .black
        level = NSWindow.Level(rawValue: max(NSWindow.Level.statusBar.rawValue,
                                             NSWindow.Level.popUpMenu.rawValue) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        setAccessibilityElement(false)
        setFrame(frame, display: false)
    }
}

// Temporary physical changes are kept separate from normal sliders and profile snapshots.
// All writes use the same channel and scale that supplied the live baseline.
@MainActor
final class AwayBrightness {
    struct Reading {
        let value: Float
        let units: Int
        init?(_ value: Float, units: Int = 0) {
            guard value.isFinite, (0...1).contains(value), (0...65535).contains(units) else { return nil }
            self.value = value
            self.units = units
        }
        func target(reduction: Int) -> Float? {
            let scaled = value * Float(100 - min(90, max(10, reduction))) / 100
            let next = units == 0 ? max(0.03, scaled) : (scaled * Float(units)).rounded() / Float(units)
            return next < value - tolerance ? next : nil
        }
        var tolerance: Float { units == 0 ? 0.012 : 0.45 / Float(units) }
        func matches(_ target: Float) -> Bool { abs(value - target) <= tolerance }
    }

    let read: () async -> Reading?
    let write: (Float, Int) async -> Bool
    let valid: () -> Bool
    let release: () -> Void
    private(set) var atMinimum = false
    private var original: Reading?
    private var target: Float = 0

    init(read: @escaping () async -> Reading?, write: @escaping (Float, Int) async -> Bool,
         valid: @escaping () -> Bool = { true }, release: @escaping () -> Void = {}) {
        self.read = read
        self.write = write
        self.valid = valid
        self.release = release
    }

    static func native(_ id: CGDirectDisplayID, provider: DisplayServicesBrightnessProvider,
                       valid: @escaping () -> Bool, release: @escaping () -> Void = {}) -> AwayBrightness {
        AwayBrightness(read: {
            guard provider.isAvailable, provider.canChangeBrightness(for: id),
                  let value = provider.brightness(for: id) else { return nil }
            return Reading(value)
        }, write: { value, _ in
            guard provider.canChangeBrightness(for: id) else { return false }
            return provider.setBrightness(value, for: id)
        }, valid: valid, release: release)
    }

    static func ddc(_ bus: ExternalDisplayDDC, valid: @escaping () -> Bool,
                    release: @escaping () -> Void) -> AwayBrightness {
        AwayBrightness(read: {
            guard let (value, units) = Dial.reading(await bus.read(.brightness)) else { return nil }
            return Reading(value, units: units)
        }, write: { value, units in
            await bus.write(.brightness, Int((value * Float(units)).rounded()))
        }, valid: { valid() && bus.isBound }, release: release)
    }

    func dim(_ reduction: Int, stillAway: () -> Bool = { true }) async -> Bool {
        guard valid(), stillAway(), let before = await read(),
              valid(), stillAway() else { return false }
        guard let next = before.target(reduction: reduction) else {
            atMinimum = true
            return false
        }
        original = before
        target = next
        // A failed acknowledgement may still have reached the panel.
        _ = await write(next, before.units)
        for delay in [80, 160, 260] {
            guard valid() else { return false }
            try? await Task.sleep(for: .milliseconds(delay))
            if let actual = await read(), actual.units == before.units, valid(),
               actual.value < before.value - before.tolerance,
               abs(actual.value - next) <= max(before.tolerance, 0.025) {
                target = actual.value
                return true
            }
        }
        return false
    }

    // Leave a newer change from the monitor buttons, macOS or a profile alone.
    @discardableResult
    func restore() async -> Bool {
        defer { release() }
        guard let before = original else { return true }
        for _ in 0..<3 {
            guard valid() else { return false }
            if let current = await read(), valid(), current.units == before.units {
                guard current.matches(target) else { return true }
                _ = await write(before.value, before.units)
                try? await Task.sleep(for: .milliseconds(120))
                if let actual = await read(), actual.units == before.units, actual.matches(before.value) { return true }
            }
            try? await Task.sleep(for: .milliseconds(220))
        }
        return false
    }
}
