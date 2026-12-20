import AppKit

// Compile the real Panel against deterministic display providers. No monitor writes.
struct DisplayServicesBrightnessProvider: Sendable {
    let isAvailable = true
    func isHDREnabled(for id: UInt32) -> Bool { id == 2 }
    func canChangeBrightness(for id: UInt32) -> Bool { true }
    func brightness(for id: UInt32) -> Float? { 0.6 }
    func setBrightness(_ value: Float, for id: UInt32) -> Bool { false }
}

actor Transport {
    static let shared = Transport()
    var ids = [UInt32: Set<UUID>]()
    var writing = false
    var blocked: CheckedContinuation<Void, Never>?
    func read(id: UInt32, connection: UUID) -> (Int, Int)? {
        ids[id, default: []].insert(connection)
        return id == 3 ? nil : (50, 100)
    }
    func write(_ id: UInt32) async -> Bool {
        if id == 1 && !writing {
            writing = true
            await withCheckedContinuation { blocked = $0 }
        }
        return false
    }
    func resume() {
        blocked?.resume()
        blocked = nil
    }
    func count(_ id: UInt32) -> Int { ids[id]?.count ?? 0 }
}

actor ExternalDisplayDDC {
    enum Feature { case brightness, volume }
    nonisolated let isBound = true
    var consecutiveIOFailures: Int { id == 3 ? 5 : 0 }
    let id: UInt32
    let connection = UUID()
    init?(displayID: UInt32) { id = displayID }
    func read(_ feature: Feature) async -> (current: Int, max: Int)? {
        await Transport.shared.read(id: id, connection: connection)
    }
    func write(_ feature: Feature, _ value: Int) async -> Bool {
        await Transport.shared.write(id)
    }
}

@main @MainActor
struct RecoveryTests {
    static func eventually(_ name: String, _ condition: @MainActor () async -> Bool) async throws {
        for _ in 0..<300 {
            if await condition() { print("OK", name); return }
            try await Task.sleep(for: .milliseconds(10))
        }
        fatalError(name)
    }

    static func main() async throws {
        let wire = Transport.shared
        let delays: [Duration] = [.milliseconds(120), .milliseconds(150)]
        let p = Panel(id: 1, name: "SDR", retryDelays: delays)
        p.refresh(rebind: true)
        try await eventually("initial DDC read") { p.volume == 0.5 && p.route == .ddc }
        p.setSound(0.75)
        try await eventually("write started") { await wire.writing }
        p.refresh(rebind: true)
        await wire.resume()
        try await eventually("wake during write rebinds") {
            await wire.count(1) == 2 && p.volume == 0.5
        }
        p.setSound(0.8)
        try await eventually("volume recovers without opening menu") {
            await wire.count(1) == 3 && p.volume == 0.5
        }
        p.setLight(0.8)
        try await eventually("failed write rolls back") { p.brightness == 0.5 && !p.error.isEmpty }
        p.retire()
        try await Task.sleep(for: .milliseconds(220))
        let count = await wire.count(1)
        precondition(count == 3, "Removed display must not reconnect")

        let hdr = Panel(id: 2, name: "HDR", retryDelays: delays)
        hdr.refresh(rebind: true)
        try await eventually("native HDR") { hdr.route == .hdr && hdr.brightness == 0.6 }
        hdr.setLight(0.4)
        try await eventually("failed HDR falls back") { hdr.route == .ddc && hdr.brightness == 0.5 }
        hdr.refresh(rebind: true)
        try await eventually("manual refresh retries native") { hdr.route == .hdr }
        hdr.retire()

        let dead = Panel(id: 3, name: "Offline", retryDelays: delays)
        dead.refresh(rebind: true)
        try await eventually("bounded retries") { await wire.count(3) == 3 }
        try await Task.sleep(for: .milliseconds(350))
        let attempts = await wire.count(3)
        precondition(attempts == 3 && dead.route == .dim && dead.volume == nil)
        dead.retire()
        print("Recovery tests passed")
    }
}
