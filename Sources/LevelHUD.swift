import AppKit
import SwiftUI

struct LevelDisplay: Equatable {
    enum Kind { case brightness, volume, microphone }
    let kind: Kind
    let name: String
    let value: Float?
    let muted: Bool

    init(_ kind: Kind, name: String, value: Float?, muted: Bool = false) {
        self.kind = kind
        self.name = name
        self.value = value.flatMap { $0.isFinite ? max(kind == .brightness ? -0.90 : 0, min(1, $0)) : nil }
        self.muted = kind != .brightness && muted
    }

    var glyph: String {
        guard let value else { return "exclamationmark.triangle" }
        if kind == .microphone { return muted ? "mic.slash.fill" : "mic.fill" }
        if kind == .brightness { return value < 0 ? "moon.fill" : "sun.max.fill" }
        if muted || value == 0 { return "speaker.slash.fill" }
        if value < 1 / 3 { return "speaker.wave.1.fill" }
        return value < 2 / 3 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }

    var label: String {
        guard let value else { return L("Unconfirmed") }
        if kind == .microphone { return muted ? L("Muted") : L("Microphone on") }
        return muted ? L("Muted") : value.formatted(.percent.precision(.fractionLength(0)))
    }

    // Fractional segments still show a change for Shift-Option adjustments.
    func fill(_ segment: Int) -> CGFloat {
        muted || kind == .microphone ? 0 : CGFloat(Dial.clamp(abs(value ?? 0) * 16 - Float(segment)))
    }

    static let size = CGSize(width: 200, height: 190)
    static func frame(in visible: CGRect, scale: CGFloat = 1, position: String = "Bottom") -> CGRect {
        let size = CGSize(width: Self.size.width * scale, height: Self.size.height * scale)
        let inset = min(140, max(0, (visible.height - size.height) / 2))
        let y = position == "Center" ? visible.midY - size.height / 2 :
            (position == "Top" ? visible.maxY - size.height - inset : visible.minY + inset)
        return CGRect(x: (visible.midX - size.width / 2).rounded(), y: y,
                      width: size.width, height: size.height)
    }
}

private struct LevelView: View {
    let level: LevelDisplay
    let scale: CGFloat

    var body: some View {
        VStack(spacing: 12) {
            Text(level.name).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle).frame(width: 164)
            Image(systemName: level.glyph)
                .font(.system(size: 56, weight: .medium)).frame(height: 65)
            Text(level.label).font(.system(size: 21, weight: .semibold, design: .rounded))
                .monospacedDigit()
            HStack(spacing: 2) {
                ForEach(0..<16, id: \.self) { i in
                    Color.primary.opacity(0.16)
                        .overlay(alignment: .leading) {
                            (level.kind == .brightness ? Color.orange : Color.teal)
                                .frame(width: 8 * level.fill(i))
                        }
                        .frame(width: 8, height: 8)
                        .clipShape(RoundedRectangle(cornerRadius: 1.5))
                }
            }
        }
        .frame(width: LevelDisplay.size.width, height: LevelDisplay.size.height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(.primary.opacity(0.12)))
        .scaleEffect(scale)
        .frame(width: LevelDisplay.size.width * scale, height: LevelDisplay.size.height * scale)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((level.kind == .brightness ? L("Brightness, ") : (level.kind == .microphone ? L("Microphone") + " " : L("Volume, "))) + level.name)
        .accessibilityValue(level.label)
    }
}

private final class IndicatorWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class LevelHUD: ObservableObject {
    private let window = IndicatorWindow(contentRect: CGRect(origin: .zero, size: LevelDisplay.size),
                                         styleMask: [.borderless, .nonactivatingPanel],
                                         backing: .buffered, defer: true)
    private var hideTask: Task<Void, Never>?
    private var revision = 0
    var scale: CGFloat = 1
    var position = "Bottom"
    var delay = 1200

    init() {
        window.level = .statusBar
        window.backgroundColor = .clear
        window.isOpaque = false
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        window.animationBehavior = .none
    }

    // Reserve the HUD at input time. A slow DDC readback must not replace a
    // newer adjustment, even if it came from a different display or control.
    func begin(_ kind: LevelDisplay.Kind, name: String, display: CGDirectDisplayID?,
               muted: Bool = false) -> (Float?) -> Void {
        revision &+= 1
        let token = revision
        return { [weak self] value in
            guard let self, self.revision == token, let display,
                  let screen = NSScreen.screens.first(where: { $0.displayID == display }) else { return }
            self.show(LevelDisplay(kind, name: name, value: value, muted: muted), on: screen)
        }
    }

    func systemVolume(_ name: String, muted: Bool) -> (Float?) -> Void {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        return begin(.volume, name: name, display: screen?.displayID, muted: muted)
    }

    func microphone(_ name: String, muted: Bool?) {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        begin(.microphone, name: name, display: screen?.displayID, muted: muted ?? false)(muted == nil ? nil : 1)
    }

    func dismiss() {
        revision &+= 1
        hideTask?.cancel()
        window.orderOut(nil)
    }

    private func show(_ level: LevelDisplay, on screen: NSScreen) {
        hideTask?.cancel()
        if let host = window.contentView as? NSHostingView<LevelView> {
            host.rootView = LevelView(level: level, scale: scale)
        } else {
            window.contentView = NSHostingView(rootView: LevelView(level: level, scale: scale))
        }
        let frame = LevelDisplay.frame(in: screen.visibleFrame, scale: scale, position: position)
        if window.frame != frame { window.setFrame(frame, display: true) }
        window.alphaValue = 1
        if !window.isVisible { window.orderFrontRegardless() }
        hideTask = Task { [weak window, delay] in
            do {
                try await Task.sleep(for: .milliseconds(delay))
                if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    for i in (1...10).reversed() {
                        try await Task.sleep(for: .milliseconds(18))
                        window?.alphaValue = CGFloat(i - 1) / 10
                    }
                }
                window?.orderOut(nil)
            } catch { return }
        }
    }
}
