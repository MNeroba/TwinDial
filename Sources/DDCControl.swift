// Adapted 2026-12-20 from aquitaine/OpenDisplay, GPL-3.0-or-later. See NOTICE.
#if os(macOS)
import CoreGraphics
import Foundation
import IOKit

/// Serialize complete request/reply pairs across old and new handles for one proxy.
/// Keep the slot occupied during the quiet period even when the caller is cancelled.
actor DDCTransactions {
    static let shared = DDCTransactions()
    private var queues: [UInt64: [CheckedContinuation<Void, Never>]] = [:]

    func acquire(_ id: UInt64) async {
        if queues[id] == nil {
            queues[id] = []
            return
        }
        await withCheckedContinuation { queues[id, default: []].append($0) }
    }

    func finish(_ id: UInt64) {
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            if queues[id]?.isEmpty == true {
                queues[id] = nil
            } else {
                queues[id]?.removeFirst().resume()
            }
        }
    }
}

/// On an E2422HS connected through a Thunderbolt dock, the first packet after
/// a read can be ignored. Probe with Get VCP only. Never infer a level from
/// the stale bytes following a DDC null reply. Reset on each new binding.
struct DDCTransferMode {
    private let eligible: Bool
    private(set) var pairRequests = false
    private(set) var pairWrites = false

    init(vendor: UInt32, model: UInt32) {
        eligible = vendor == 4268 && model == 61753 // DEL E2422HS
    }

    mutating func observe(_ bytes: [UInt8], code: UInt8, paired: Bool) -> (current: Int, max: Int)? {
        if bytes.starts(with: [0x6e, 0x80, 0xbe]) {
            if eligible { pairRequests = true }
            return nil
        }
        let level = ExternalDisplayDDC.scanReply(in: bytes, vcp: code)
        if paired, pairRequests, let level, level.max > 0, level.current <= level.max {
            pairWrites = true
        }
        return level
    }
}

/// DDC/CI control of an external display via the private IOAVService I2C channel.
public actor ExternalDisplayDDC {
    public enum Feature: UInt8, Sendable {
        case brightness = 0x10
        case volume = 0x62
    }

    private typealias CreateFn = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<AnyObject>?
    private typealias WriteFn = @convention(c) (AnyObject, UInt32, UInt32, UnsafePointer<UInt8>?, UInt32) -> Int32
    private typealias ReadFn = @convention(c) (AnyObject, UInt32, UInt32, UnsafeMutablePointer<UInt8>?, UInt32) -> Int32

    private var mode: DDCTransferMode
    private let service: AnyObject
    private let writeFn: WriteFn
    private let readFn: ReadFn

    /// The `DCPAVServiceProxy` registry entry `service` was created from, retained for this actor's
    /// lifetime (released in `deinit`). Kept so the binding can tell when it has gone stale: macOS
    /// may terminate and re-create the proxy across sleep/DarkWake while the display itself never
    /// leaves the topology, and an `IOAVService` made from the old proxy then quietly talks to
    /// nothing. Holding our own reference keeps the entry object valid to *ask* about, even after
    /// IOKit has terminated it.
    private let boundProxy: io_service_t

    /// Registry entry id of the bound proxy — stable for the proxy's life and never reused, so two
    /// controllers with different ids are bound to different proxies. Lets the app tell a real
    /// rebind (new proxy) from one that landed back on the same, live proxy.
    public nonisolated let registryEntryID: UInt64

    /// True while the bound proxy is still attached to the IOService plane. A terminated service is
    /// detached from the plane, so false means this binding is dead and must be rebuilt. One cheap
    /// synchronous IOKit call, safe from any thread — no actor hop, no bus traffic.
    public nonisolated var isBound: Bool {
        IORegistryEntryInPlane(boundProxy, kIOServicePlane) != 0
    }

    private static let i2cChip: UInt32 = 0x37    // DDC/CI 7-bit I2C address
    private static let i2cSource: UInt32 = 0x51  // host source address (the "dataAddress" arg)

    // DDC/CI reads are flaky and easily desynchronized (a previous reply can linger in the panel's
    // buffer). Retry a few times, validate strictly, and give the panel time to prepare each reply.
    // The first attempt uses the shorter delay (proven sufficient on healthy panels); retries wait
    // longer since a slow panel is the main reason a first attempt fails.
    private static let readRetries = 5
    private static let readReplyFirstNanos: UInt64 = 60_000_000  // 60ms on the first attempt
    private static let readReplyNanos: UInt64 = 100_000_000      // 100ms on retries

    /// Binds to the external display's IOAVService, or fails if the display is the built-in, has no
    /// AV service, or the SPI is unavailable.
    public init?(displayID: CGDirectDisplayID) {
        guard CGDisplayIsBuiltin(displayID) == 0 else { return nil }
        guard let iokit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
              let createPtr = dlsym(iokit, "IOAVServiceCreateWithService"),
              let writePtr = dlsym(iokit, "IOAVServiceWriteI2C"),
              let readPtr = dlsym(iokit, "IOAVServiceReadI2C")
        else { return nil }
        let create = unsafeBitCast(createPtr, to: CreateFn.self)
        writeFn = unsafeBitCast(writePtr, to: WriteFn.self)
        readFn = unsafeBitCast(readPtr, to: ReadFn.self)
        guard let svc = Self.avService(for: displayID) else { return nil }
        guard let av = create(kCFAllocatorDefault, svc) else { IOObjectRelease(svc); return nil }
        var entryID: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(svc, &entryID) == KERN_SUCCESS, entryID != 0 else {
            IOObjectRelease(svc)
            av.release()
            return nil
        }
        // `avService` hands us an owned reference; keep it (see `boundProxy`) rather than
        // releasing it here, so `isBound` can keep asking IOKit about this exact entry.
        mode = DDCTransferMode(vendor: CGDisplayVendorNumber(displayID), model: CGDisplayModelNumber(displayID))
        boundProxy = svc
        registryEntryID = entryID
        service = av.takeRetainedValue()
    }

    deinit {
        IOObjectRelease(boundProxy)
    }

    /// Reads a VCP feature: (current, max) in the display's native units (brightness/contrast 0...100
    /// on most panels), or nil if the display never answered with a well-formed reply.
    /// See `read(vcp:)` for the framing/validation story.
    public func read(_ feature: Feature) async -> (current: Int, max: Int)? {
        await read(vcp: feature.rawValue)
    }

    /// Raw-VCP variant of `read(_:)` for codes outside the `Feature` enum — panels implement far
    /// more of MCCS than we name (KVM toggles, OSD language, colour temperature…), and the CLI/UI
    /// shouldn't need a source change to reach them.
    ///
    /// Reads a WIDE buffer and scans it for the reply frame instead of demanding it at offset 0:
    /// mildly desynchronized scalers commonly return the valid frame prefixed by a few stale bytes
    /// (observed live on a Samsung S34J55x — `… d8 6c 6f | 6e 88 02 00 12 …`), and an offset-0-only
    /// check reads those panels as "unsupported" forever. A scanned match must echo *our* VCP code
    /// AND carry a valid DDC/CI reply checksum (`0x50 ^ frame bytes` — verified against captured
    /// hardware replies), so stale garbage can't masquerade as a value.
    public func read(vcp code: UInt8) async -> (current: Int, max: Int)? {
        for attempt in 0..<Self.readRetries {
            guard !Task.isCancelled, isBound else { return nil }
            await DDCTransactions.shared.acquire(registryEntryID)
            let value = await readAttempt(code, attempt: attempt)
            await DDCTransactions.shared.finish(registryEntryID)
            if let value { return value }
        }
        return nil
    }

    /// The caller holds the service queue across both packets. Only absolute
    /// brightness and speaker volume are writable, so repetition is idempotent.
    private func send(_ packet: [UInt8], paired: Bool) async -> Bool {
        for index in 0..<(paired ? 2 : 1) {
            if index > 0 {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return false }
            }
            guard !Task.isCancelled, isBound,
                  writeFn(service, Self.i2cChip, Self.i2cSource, packet, UInt32(packet.count)) == 0
            else { return false }
        }
        return true
    }

    /// One bus-exclusive Get-VCP transaction: request → reply delay → wide read → frame scan.
    /// Caller holds the bus lock, so nothing can interleave between the request and its reply.
    private func readAttempt(_ code: UInt8, attempt: Int) async -> (current: Int, max: Int)? {
        let checksum = UInt8(0x6e ^ Int(Self.i2cSource) ^ 0x82 ^ 0x01) ^ code
        let paired = mode.pairRequests
        guard await send([0x82, 0x01, code, checksum], paired: paired) else { return nil }
        // Drain an issued request even if its owner retired during the reply delay.
        let delay = attempt == 0 ? Self.readReplyFirstNanos : Self.readReplyNanos
        await Task { try? await Task.sleep(nanoseconds: delay) }.value
        guard isBound else { return nil }
        var buffer = [UInt8](repeating: 0, count: Self.readWindow)
        let readOK = readFn(service, Self.i2cChip, Self.i2cSource, &buffer, UInt32(Self.readWindow)) == 0
        guard readOK, !Task.isCancelled else { return nil }
        return mode.observe(buffer, code: code, paired: paired)
    }

    /// Bytes fetched per Get-VCP reply read. The frame itself is 11; the extra window is what lets
    /// `scanReply` recover replies that arrive behind stale prefix bytes. Reading beyond the reply
    /// is harmless on I2C (the device pads) — the capabilities path has always read 64 this way.
    private static let readWindow = 48

    /// Finds a well-formed Get-VCP reply for `code` anywhere in `buffer`: source `0x6e`, length
    /// `0x88`, Get-reply opcode `0x02`, result OK, echoed code, and a valid reply checksum
    /// (XOR of `0x50` and the 10 frame bytes must equal the 11th).
    ///
    static func scanReply(in buffer: [UInt8], vcp code: UInt8) -> (current: Int, max: Int)? {
        guard buffer.count >= 11 else { return nil }
        var result: (Int, Int)?
        for offset in 0...(buffer.count - 11) {
            guard buffer[offset] == 0x6e, buffer[offset + 1] == 0x88, buffer[offset + 2] == 0x02,
                  buffer[offset + 3] == 0x00, buffer[offset + 4] == code else { continue }
            let frame = buffer[offset..<(offset + 10)]
            guard frame.reduce(0x50 as UInt8, ^) == buffer[offset + 10] else { continue }
            let maxValue = Int(buffer[offset + 6]) << 8 | Int(buffer[offset + 7])
            let current = Int(buffer[offset + 8]) << 8 | Int(buffer[offset + 9])
            if let result, result != (current, maxValue) { return nil }
            result = (current, maxValue)
        }
        return result
    }

    /// Sets a VCP feature to a value in the display's native units. Returns false if the write failed.
    @discardableResult
    public func write(_ feature: Feature, _ value: Int) async -> Bool {
        await write(vcp: feature.rawValue, value)
    }

    public func write(vcp code: UInt8, _ value: Int) async -> Bool {
        guard isBound, Feature(rawValue: code) != nil, (0...65535).contains(value) else { return false }
        let packet = Self.setVCPPacket(vcp: code, value: value, sourceAddress: UInt8(Self.i2cSource))
        await DDCTransactions.shared.acquire(registryEntryID)
        let ok = await send(packet, paired: mode.pairWrites)
        await DDCTransactions.shared.finish(registryEntryID)
        return ok
    }

    /// The Set-VCP payload sent after the I2C address byte: length `0x84`, opcode `0x03`, VCP code,
    /// value high/low, and the checksum — XOR of the destination address `0x6e`, the source
    /// address, and every payload byte.
    static func setVCPPacket(vcp code: UInt8, value: Int, sourceAddress: UInt8) -> [UInt8] {
        let high = UInt8((value >> 8) & 0xff)
        let low = UInt8(value & 0xff)
        let checksum = 0x6e ^ sourceAddress ^ 0x84 ^ 0x03 ^ code ^ high ^ low
        return [0x84, 0x03, code, high, low, checksum]
    }

    /// Maps a `CGDirectDisplayID` to its external `IOAVService` by **identity**, not order.
    ///
    /// One recursive IORegistry walk collects every external `DCPAVServiceProxy` together with the
    /// `ProductAttributes` (manufacturer / product id / serial) of the display node most recently
    /// seen before it — on Apple Silicon the panel's `AppleCLCD2` node precedes its AV proxy in
    /// service-plane order, so "most recent display attributes" is that proxy's panel. Each
    /// candidate is checked against all online externals to reject ambiguous bindings.
    private static func avService(for displayID: CGDirectDisplayID) -> io_service_t? {
        var iterator = io_iterator_t()
        guard IORegistryCreateIterator(
            kIOMainPortDefault, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iterator
        ) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        var externals: [io_service_t] = []
        var candidates: [DDCServiceMatcher.Candidate?] = []
        // Up to two walks: IOKit invalidates a live iterator when the registry mutates mid-walk
        // (exactly what happens during display hotplug, which is when we run), and an invalidated
        // iterator just stops early — silently truncating the candidate list. Retry once from a
        // reset iterator rather than binding a display to a partial view of the registry.
        for _ in 0..<2 {
            var pendingAttributes: DDCServiceMatcher.Candidate?
            var entry = IOIteratorNext(iterator)
            while entry != 0 {
                if let attributes = productAttributes(entry) {
                    pendingAttributes = attributes
                } else if IOObjectConformsTo(entry, "DCPAVServiceProxy") != 0 {
                    let location = IORegistryEntryCreateCFProperty(
                        entry, "Location" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
                    if location == "External" {
                        externals.append(entry)
                        candidates.append(pendingAttributes)
                        pendingAttributes = nil
                        entry = IOIteratorNext(iterator)
                        continue  // kept — don't release
                    }
                    // A non-external proxy (the built-in's "Embedded") still closes out its
                    // display's subtree. Without this, the built-in's Apple attributes would leak
                    // onto the next attribute-less external and could out-score the real match.
                    pendingAttributes = nil
                }
                IOObjectRelease(entry)
                entry = IOIteratorNext(iterator)
            }
            if IOIteratorIsValid(iterator) != 0 { break }
            for kept in externals { IOObjectRelease(kept) }
            externals.removeAll()
            candidates.removeAll()
            IOIteratorReset(iterator)
        }
        guard !externals.isEmpty else { return nil }

        let ids = externalDisplayIDs()
        let targets = ids.map { id in
            DDCServiceMatcher.Target(vendorNumber: Int(CGDisplayVendorNumber(id)),
                                     productNumber: Int(CGDisplayModelNumber(id)),
                                     serialNumber: Int(CGDisplaySerialNumber(id)))
        }
        guard let display = ids.firstIndex(of: displayID),
              let index = DDCServiceMatcher.match(display, targets: targets, candidates: candidates) else {
            for item in externals { IOObjectRelease(item) }
            return nil
        }
        let chosen = externals[index]
        for candidate in externals where candidate != chosen { IOObjectRelease(candidate) }
        return chosen
    }

    /// The EDID-derived identity a display-service node advertises (`DisplayAttributes` →
    /// `ProductAttributes` on e.g. `AppleCLCD2`), or nil for nodes that aren't displays. Field
    /// names are the IOKit-published ones; every one is optional in the wild.
    private static func productAttributes(_ entry: io_registry_entry_t) -> DDCServiceMatcher.Candidate? {
        guard let raw = IORegistryEntryCreateCFProperty(
            entry, "DisplayAttributes" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
              let attributes = raw as? [String: Any],
              let product = attributes["ProductAttributes"] as? [String: Any]
        else { return nil }
        return DDCServiceMatcher.Candidate(
            legacyManufacturerID: product["LegacyManufacturerID"] as? Int,
            manufacturerID: product["ManufacturerID"] as? String,
            productID: product["ProductID"] as? Int,
            serialNumber: product["SerialNumber"] as? Int)
    }

    private static func externalDisplayIDs() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success, count < 16 else { return [] }
        return ids.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) == 0 }.sorted()
    }
}
#endif
