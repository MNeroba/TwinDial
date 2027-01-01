import AppKit

/// Serialize dim/restore for each screen independently. Never cancel an issued DDC
/// write: if the user returns during readback, its inverse must run afterwards.
@MainActor
final class AwayDisplays {
    weak var controls: Controls?
    var onApplied: (String, Bool) -> Void = { _, _ in }
    var onFailure: (String) -> Void = { _ in }

    private final class Session {
        var hardware: AwayBrightness?
        var shade: DisplayShade?
        var operation: Task<Void, Never>?
    }
    private var sessions: [CGDirectDisplayID: Session] = [:]
    private var cleanup: Task<Void, Never>?
    var busy: Bool { cleanup != nil || !sessions.isEmpty }

    func show(_ reduction: Int) {
        for screen in NSScreen.screens {
            guard let id = screen.displayID else { continue }
            if let current = sessions[id] {
                if let shade = current.shade, shade.frame != screen.frame {
                    shade.setFrame(screen.frame, display: false)
                }
                continue
            }
            let session = Session()
            sessions[id] = session
            let previous = cleanup
            session.operation = Task { [weak self, weak session] in
                await previous?.value
                guard let self, let session, self.sessions[id] === session else { return }
                var hardware: AwayBrightness?
                let panel = self.controls?.panels.first { $0.id == id }
                if CGDisplayIsBuiltin(id) != 0 {
                    hardware = .native(id, provider: Self.native, valid: {
                        CGDisplayIsOnline(id) != 0 && CGDisplayIsBuiltin(id) != 0
                    })
                } else {
                    for _ in 0..<12 where panel?.route == .probing || panel?.checkingSound == true {
                        try? await Task.sleep(for: .milliseconds(100))
                        guard self.sessions[id] === session else { return }
                    }
                    hardware = panel?.reserveBrightness()
                }
                for attempt in 0...1 {
                    guard let channel = hardware else { break }
                    session.hardware = channel
                    let confirmed = await channel.dim(reduction) { self.sessions[id] === session }
                    guard self.sessions[id] === session else { return }
                    if confirmed {
                        self.onApplied(screen.localizedName, true)
                        return
                    }
                    let unchanged = channel.valid()
                    let restored = await channel.restore()
                    session.hardware = nil
                    guard self.sessions[id] === session else { return }
                    if !restored && unchanged { self.onFailure(screen.localizedName) }
                    guard attempt == 0, !channel.atMinimum, restored, unchanged else { break }
                    hardware = panel?.reserveBrightness(alternate: true)
                }
                guard self.sessions[id] === session, NSScreen.screens.contains(where: { $0.displayID == id }) else { return }
                let shade = DisplayShade(frame: screen.frame)
                shade.alphaValue = CGFloat(min(90, max(10, reduction))) / 100
                shade.orderFrontRegardless()
                session.shade = shade
                self.onApplied(screen.localizedName, false)
            }
        }
    }

    private static let native = DisplayServicesBrightnessProvider()

    func hide() {
        guard !sessions.isEmpty else { return }
        let old = sessions
        sessions.removeAll()
        let previous = cleanup
        let jobs = old.map { id, session in
            session.shade?.orderOut(nil)
            return Task { @MainActor [weak self] in
                await session.operation?.value
                if let hardware = session.hardware, !(await hardware.restore()) {
                    let name = self?.controls?.panels.first { $0.id == id }?.name ?? L("Brightness")
                    self?.onFailure(name)
                }
            }
        }
        let token = UUID()
        cleanupID = token
        cleanup = Task { [weak self] in
            await previous?.value
            for job in jobs { await job.value }
            if self?.cleanupID == token { self?.cleanup = nil }
        }
    }

    private var cleanupID = UUID()

    func finish() async {
        hide()
        await cleanup?.value
    }
}
