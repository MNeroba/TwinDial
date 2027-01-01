import AppKit

// Compile the real Panel against deterministic display providers. No monitor writes.
struct DisplayServicesBrightnessProvider: Sendable {
    let isAvailable = true
    func isHDREnabled(for id: UInt32) -> Bool { id == 2 || id == 4 }
    func canChangeBrightness(for id: UInt32) -> Bool { true }
    func brightness(for id: UInt32) -> Float? { 0.6 }
    func setBrightness(_ value: Float, for id: UInt32) -> Bool { id == 4 }
}

actor Transport {
    static let shared = Transport()
    var ids = [UInt32: Set<UUID>]()
    var writing = false
    var blocked: CheckedContinuation<Void, Never>?
    typealias Feature = ExternalDisplayDDC.Feature
    var levels: [Feature: Int] = [.brightness: 80, .volume: 80]
    var writes: [Int] = []
    var rejectRead = false
    var blockNext = false
    func external(_ feature: Feature, _ value: Int) { levels[feature] = value }
    func failNext() { rejectRead = true }
    func pauseNext() { blockNext = true }
    var paused: Bool { blocked != nil }

    func read(id: UInt32, connection: UUID, feature: Feature) async -> (Int, Int)? {
        ids[id, default: []].insert(connection)
        if id == 3 { return nil }
        if id == 5 && feature == .volume && count(id) < 3 { return nil }
        if id == 6 || id == 7 {
            if blockNext {
                blockNext = false
                await withCheckedContinuation { blocked = $0 }
            }
            if rejectRead { rejectRead = false; return nil }
            return (levels[feature]!, id == 7 ? 10 : 100)
        }
        return (50, 100)
    }
    func write(_ id: UInt32, feature: Feature, value: Int) async -> Bool {
        if id == 6 || id == 7 {
            writes.append(value)
            levels[feature] = value
            return true
        }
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
    nonisolated var registryEntryID: UInt64 { id == 8 ? 6 : UInt64(id) }
    let id: UInt32
    let connection = UUID()
    init?(displayID: UInt32) { id = displayID }
    func read(_ feature: Feature) async -> (current: Int, max: Int)? {
        await Transport.shared.read(id: id, connection: connection, feature: feature)
    }
    func write(_ feature: Feature, _ value: Int) async -> Bool {
        await Transport.shared.write(id, feature: feature, value: value)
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
        let partial = LevelDisplay(.brightness, name: "Dell", value: 0.09375)
        precondition(partial.fill(0) == 1 && partial.fill(1) == 0.5 && partial.fill(2) == 0)
        precondition(partial.glyph == "sun.max.fill")
        let muted = LevelDisplay(.volume, name: "Mac", value: 0.8, muted: true)
        precondition(muted.label == L("Muted") && muted.fill(0) == 0 && muted.glyph == "speaker.slash.fill")
        precondition(LevelDisplay(.volume, name: "Acer", value: 0).glyph == "speaker.slash.fill")
        precondition(LevelDisplay(.volume, name: "Acer", value: .nan).label == L("Unconfirmed"))
        precondition(LevelDisplay(.brightness, name: "Dell", value: 1.5).fill(15) == 1)
        let left = CGRect(x: -1920, y: 170, width: 1920, height: 1000)
        let frame = LevelDisplay.frame(in: left)
        precondition(frame.midX == left.midX && frame.minY == left.minY + 140 && left.contains(frame))
        print("On-screen level, mute and placement checks passed")
        let example = AwayBrightness.Reading(0.32, units: 100)!
        precondition(example.target(reduction: 75) == 0.08 && AwayBrightness.Reading(0)?.target(reduction: 75) == nil)
        let nativeFloor = AwayBrightness.Reading(0.12)!
        precondition(nativeFloor.target(reduction: 90) == 0.03)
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
        try await eventually("failed write rolls back") { p.brightness == 0.5 && !p.brightnessError.isEmpty && p.volumeError.isEmpty }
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
        let inert = Panel(id: 4, name: "HDR no effect", retryDelays: delays)
        inert.refresh(rebind: true)
        try await eventually("HDR before ineffective write") { inert.route == .hdr }
        inert.adjust(-1.0 / 64)
        try await eventually("acknowledged but ineffective HDR falls back") {
            inert.route == .ddc && inert.brightness == 0.5
        }
        inert.retire()

        let late = Panel(id: 5, name: "Late audio", retryDelays: delays)
        late.refresh(rebind: true)
        try await eventually("missing initial volume with working brightness") {
            !late.checkingSound && late.volume == nil && late.route == .ddc
        }
        try await eventually("initial audio retries independently") {
            await wire.count(5) == 3 && late.volume == 0.5
        }
        late.retire()

        let live = Panel(id: 6, name: "External controls", retryDelays: delays)
        live.refresh(rebind: true)
        try await eventually("cached levels") { live.volume == 0.8 && live.brightness == 0.8 }
        let duplicate = Panel(id: 8, name: "Duplicate proxy", retryDelays: [])
        duplicate.refresh(rebind: true)
        try await eventually("one physical proxy cannot drive two panels") {
            duplicate.route == .dim && !duplicate.checkingSound && duplicate.volume == nil
        }
        duplicate.retire()
        await wire.external(.volume, 10)
        var confirmed: Float?
        live.adjustSound(-1.0 / 16) { confirmed = $0 }
        try await eventually("volume down follows external change from 80 to 10") {
            confirmed == 0.04 && live.volume == 0.04
        }
        await wire.external(.brightness, 20)
        live.adjust(-1.0 / 16) { confirmed = $0 }
        try await eventually("brightness down follows external change") { confirmed == 0.14 }
        await wire.external(.volume, 32)
        live.mute { confirmed = $0 }
        try await eventually("mute reads current volume") { confirmed == 0 }
        live.mute { confirmed = $0 }
        try await eventually("restore physical level") { confirmed == 0.32 }

        await wire.pauseNext()
        live.adjustSound(1.0 / 16)
        try await eventually("live read pending") { await wire.paused }
        live.adjustSound(1.0 / 16)
        live.adjustSound(1.0 / 16)
        await wire.resume()
        try await eventually("rapid keys coalesce into one target") { live.volume == 0.51 }
        await wire.pauseNext()
        live.adjustSound(-1.0 / 16)
        try await eventually("second live read pending") { await wire.paused }
        var sliderFeedback: [Float?] = []
        live.setSound(0.231) { sliderFeedback.append($0) }
        precondition(sliderFeedback == [0.231], "Preview the slider immediately")
        await wire.resume()
        try await eventually("slider overrides in-flight keys") { live.volume == 0.23 }
        precondition(sliderFeedback == [0.231, 0.23], "Show the rounded hardware value")
        await wire.failNext()
        live.adjustSound(-1.0 / 16) { sliderFeedback.append($0) }
        try await eventually("failed live read never uses cached level") { live.volume == nil }
        precondition(sliderFeedback == [0.231, 0.23, nil], "Do not show a stale value after a failed read")
        let history = await wire.writes
        precondition(history == [4, 14, 0, 32, 51, 23])
        try await eventually("volume recovers after read failure") { live.volume == 0.23 }

        await wire.pauseNext()
        live.adjustSound(0.1)
        try await eventually("read started before rebind") { await wire.paused }
        let previousCount = await wire.count(6)
        live.refresh(rebind: true)
        await wire.resume()
        try await eventually("rebind discards pending relative command") {
            await wire.count(6) > previousCount && live.volume == 0.23
        }
        await wire.pauseNext()
        live.adjustSound(0.1)
        try await eventually("read started before retirement") { await wire.paused }
        live.retire()
        await wire.resume()
        try await Task.sleep(for: .milliseconds(50))
        let afterRetire = await wire.writes
        precondition(afterRetire == history, "Retired panel cannot send delayed key writes")

        await wire.external(.volume, 5)
        await wire.external(.brightness, 5)
        let small = Panel(id: 7, name: "Ten steps", retryDelays: delays)
        small.refresh(rebind: true)
        try await eventually("ten-step monitor") { small.volume == 0.5 }
        var confirmedLight: Float?
        small.adjustSound(1.0 / 64) { confirmed = $0 }
        small.adjust(-1.0 / 64) { confirmedLight = $0 }
        try await eventually("fine keys move at least one hardware unit") {
            confirmed == 0.6 && confirmedLight == 0.4
        }
        small.setLight(-1.5) { confirmedLight = $0 }
        try await eventually("Extra Dim sends only zero to DDC") {
            let last = await wire.writes.last
            return last == 0 && confirmedLight == -0.90
        }
        small.adjust(0.1) { confirmedLight = $0 }
        try await eventually("keys preserve software offset") { abs((confirmedLight ?? 0) + 0.8) < 0.001 }
        await wire.external(.brightness, 5)
        small.adjust(0.1) { confirmedLight = $0 }
        try await eventually("external brightness releases shade") { confirmedLight == 0.6 }
        let lease = small.reserveBrightness()!
        let physical = await lease.dim(75)
        let reduced = await wire.levels[.brightness]
        precondition(physical && reduced == 2 && small.brightness == 0.6, "Keep temporary brightness out of profiles")
        let didReturn = await lease.restore()
        let normal = await wire.levels[.brightness]
        precondition(didReturn && normal == 6)
        let changed = small.reserveBrightness()!
        _ = await changed.dim(75)
        await wire.external(.brightness, 4)
        _ = await changed.restore()
        let manualLevel = await wire.levels[.brightness]
        precondition(manualLevel == 4, "Respect manual hardware changes")
        await wire.external(.brightness, 0)
        let minimum = small.reserveBrightness()!
        let canDim = await minimum.dim(75)
        precondition(!canDim, "At hardware minimum use software")
        _ = await minimum.restore()
        small.retire()
        print("Verified temporary physical brightness, restoration and minimum fallback")
        print("Recovery tests passed")
    }
}
