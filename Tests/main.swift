import AppKit
import Foundation
var count = 0
@MainActor func check(_ value: Bool, _ info: String) {
    precondition(value, info)
    count += 1
}
check(Route.choose(hdr: true, adjustable: true, native: 0.5, ddc: true) == .hdr, "Acer HDR")
check(Route.choose(hdr: false, adjustable: true, native: 1, ddc: true) == .ddc, "SDR uses DDC")
check(Route.choose(hdr: false, adjustable: false, native: nil, ddc: false) == .dim, "Dell fallback")
for value: Float? in [nil, .nan, -0.5, 1.01, .infinity] {
    check(Route.choose(hdr: true, adjustable: true, native: value, ddc: true) == .ddc, "Invalid native level")
}
check(Route.choose(hdr: true, adjustable: false, native: 0, ddc: false) == .dim, "Unavailable")
check(Dial.reading((31,100))?.0 == 0.31, "Monitor volume")
check(Dial.reading((1,0)) == nil && Dial.reading((2,1)) == nil, "Invalid DDC levels")
let names = ["X27U", "DELL E2422HS"]
check(Dial.audioIndex("Acer X27U", names: names) == 0, "Acer")
check(Dial.audioIndex("E2422HS (DisplayPort)", names: names) == 1, "Dell")
check(Dial.audioIndex("MacBook Pro Speakers", names: names) == nil, "Native sound")
check(Dial.audioIndex("X27U", names: ["X27U","X27U"]) == nil, "Ambiguous output")
check(Dial.audioIndex("Other 1080p", names: ["Example 1080p"]) == nil, "Ignore resolutions")
check(Dial.audioIndex("Other 144Hz", names: ["Example 144Hz"]) == nil, "Ignore refresh rate")
check(Dial.audioIndex("Acer X27U", names: ["Acer X27U", "Other X27U"]) == 0, "Prefer exact name")
check(MediaKeyAction.from(nxKeyType: 3) == .brightnessDown, "Brightness down")
check(MediaKeyAction.from(nxKeyType: 7) == .muteToggle, "Mute")
check(MediaKeyAction.from(nxKeyType: 16) == nil, "Play passes through")
check(MediaKeyAction.brightnessUp.signedDelta(fineStep: true) == 1.0/64, "Fine adjustment")
var packet: [UInt8] = [0x6e,0x88,2,0,0x62,0,0,100,0,31]
packet.append(packet.reduce(0x50, ^))
check(ExternalDisplayDDC.scanReply(in: [1,2]+packet, vcp: 0x62)?.current == 31, "Prefixed reply")
check(ExternalDisplayDDC.scanReply(in: packet, vcp: 0x10) == nil, "Wrong feature")
var later = packet
later[9] = 77
later[10] = later.prefix(10).reduce(0x50, ^)
check(ExternalDisplayDDC.scanReply(in: packet + later, vcp: 0x62) == nil, "Conflicting frames require retry")
check(ExternalDisplayDDC.scanReply(in: packet + packet, vcp: 0x62)?.current == 31, "Duplicate frames")
check(ExternalDisplayDDC.setVCPPacket(vcp: 0x10, value: 0x1234, sourceAddress: 0x51)
      == [0x84, 0x03, 0x10, 0x12, 0x34, 0x8e], "Set VCP byte order and checksum")
packet[10] ^= 1
check(ExternalDisplayDDC.scanReply(in: packet, vcp: 0x62) == nil, "Bad checksum")
// Captured E2422HS responses on DisplayPort via Thunderbolt. The stale tail of
// the null response looks like the previous brightness (50), but is not a level.
let nullReply: [UInt8] = [0x6e, 0x80, 0xbe, 0, 0x10, 0, 0, 100, 0, 50, 0xf2]
let lightReply: [UInt8] = [0x6e, 0x88, 2, 0, 0x10, 0, 0, 100, 0, 50, 0xf2]
let silentReply: [UInt8] = [0x6e, 0x88, 2, 0, 0x62, 0, 0, 100, 0, 0, 0xb2]
var mode = DDCTransferMode(vendor: 4268, model: 61753)
check(!mode.pairRequests && !mode.pairWrites, "Ordinary transport at bind")
check(mode.observe(lightReply, code: 0x10, paired: false)?.current == 50 && !mode.pairRequests,
      "Working single requests stay single")
check(mode.observe(nullReply, code: 0x10, paired: false) == nil && mode.pairRequests && !mode.pairWrites,
      "Probe repeated GET after Dell null reply")
check(mode.observe(packet, code: 0x62, paired: true) == nil && !mode.pairWrites,
      "Bad checksum cannot enable paired writes")
check(mode.observe(lightReply, code: 0x62, paired: true) == nil && !mode.pairWrites,
      "Wrong feature cannot enable paired writes")
check(mode.observe(silentReply, code: 0x62, paired: true)?.current == 0 && mode.pairWrites,
      "Confirmed paired response with volume zero")
check(mode.observe(nullReply + lightReply, code: 0x10, paired: true) == nil, "Ignore stale frames after null")
for (vendor, model): (UInt32, UInt32) in [(1138, 2838), (4268, 61754), (1138, 61753)] {
    var otherMode = DDCTransferMode(vendor: vendor, model: model)
    _ = otherMode.observe(nullReply, code: 0x10, paired: false)
    check(!otherMode.pairRequests && !otherMode.pairWrites, "Quirk limited to Dell E2422HS")
}

let acer = DDCServiceMatcher.Candidate(legacyManufacturerID: 1138, productID: 2838)
let dell = DDCServiceMatcher.Candidate(legacyManufacturerID: 4268, productID: 61753)
let target = DDCServiceMatcher.Target(vendorNumber: 1138, productNumber: 2838, serialNumber: 0)
typealias Matcher = DDCServiceMatcher
check(Matcher.match(0, targets: [target], candidates: [dell, acer]) == 1, "Reversed order")
let numbered = Matcher.Candidate(legacyManufacturerID: 1138, productID: 2838, serialNumber: 111)
let numberedTarget = Matcher.Target(vendorNumber: 1138, productNumber: 2838, serialNumber: 111)
check(Matcher.match(0, targets: [target], candidates: [acer, acer]) == nil, "Ambiguous proxies")
check(Matcher.match(0, targets: [target, target], candidates: [acer]) == nil, "Ambiguous displays")
check(Matcher.match(0, targets: [target, numberedTarget], candidates: [numbered]) == nil, "Stronger owner")
check(Matcher.match(1, targets: [target, numberedTarget], candidates: [numbered]) == 0, "Unique owner")
check(Matcher.match(0, targets: [target], candidates: [nil, .init(productID: 2838)]) == nil, "Product alone")
for conflict in [Matcher.Target(vendorNumber: 1138, productNumber: 2838, serialNumber: 222),
                 Matcher.Target(vendorNumber: 4268, productNumber: 2838, serialNumber: 111),
                 Matcher.Target(vendorNumber: 1138, productNumber: 61753, serialNumber: 111)] {
    check(Matcher.match(0, targets: [conflict], candidates: [numbered]) == nil, "Conflicting identity")
}

let transactions = DDCTransactions()
await transactions.acquire(1)
let waiting = Task { await transactions.acquire(1); return ContinuousClock.now }
await transactions.acquire(2)
await transactions.finish(2)
let releasedAt = ContinuousClock.now
await transactions.finish(1)
check(await waiting.value - releasedAt >= .milliseconds(50), "Shared service observes quiet period")
await transactions.finish(1)

check(AwakeInterval.allCases.map { $0.seconds } == [0,300,600,900,1800,3600,7200,18000,28800], "Presets")
var requests = [TimeInterval]()
var releases = [UInt32]()
var allowRelease = true
let power = PowerRequest(acquire: { seconds in
    requests.append(seconds)
    return UInt32(requests.count)
}, release: { id in
    guard allowRelease else { return false }
    releases.append(id)
    return true
})
// Route loginwindow notifications locally so tests never broadcast a lock to other apps.
final class LocalLockCenter: DistributedNotificationCenter, @unchecked Sendable {
    let events = NotificationCenter()

    override func addObserver(_ observer: Any, selector: Selector, name: Notification.Name?,
                              object: String?, suspensionBehavior: SuspensionBehavior) {
        precondition(suspensionBehavior == .deliverImmediately)
        events.addObserver(observer, selector: selector, name: name, object: object)
    }

    override func removeObserver(_ observer: Any) { events.removeObserver(observer) }
}
let lockCenter = LocalLockCenter()
let awake = KeepAwake(power: power, lockCenter: lockCenter)
check(!awake.active, "Inactive at launch")
awake.toggle()
check(awake.interval == .indefinitely && requests == [0], "Default indefinite")
awake.start(.hour)
check(releases == [1] && requests.last == 3600, "Replace session")
allowRelease = false
awake.start(.five)
check(awake.error != nil && awake.interval == .hour && requests.count == 3, "Preserve session if both releases fail")
allowRelease = true
awake.toggle()
check(!awake.active && awake.error == nil && releases == [1,3,2], "Stop and clear error")
awake.toggle()
check(awake.interval == .indefinitely, "No remembered timeout")
awake.stop()
let denied = KeepAwake(power: PowerRequest(acquire: { _ in nil }, release: { _ in false }))
denied.toggle()
check(!denied.active && denied.error != nil, "Acquisition failure")
var acquired = false
var stopped = false
let replacement = KeepAwake(power: PowerRequest(acquire: { _ in
    if acquired { return nil }
    acquired = true
    return 42
}, release: { _ in stopped = true; return true }))
replacement.start(.hour)
replacement.start(.ten)
check(replacement.active && replacement.interval == .hour && !stopped && replacement.error != nil,
      "Failed acquisition preserves active session")
replacement.toggleMode()
check(replacement.mode == .display && replacement.preference == .display && replacement.active,
      "Failed mode switch retains the active session and the manual preference")
replacement.stop()
check(stopped && !replacement.active, "Original session remains releasable")
let timer = KeepAwake(power: power, secondsFor: { $0 == .indefinitely ? 0 : 0.02 })
timer.start(.five)
try await Task.sleep(for: .milliseconds(100))
check(!timer.active && releases.last == 5, "Automatic expiry")
timer.start(.ten)
timer.start()
try await Task.sleep(for: .milliseconds(100))
check(timer.active && releases.last == 6, "Cancelled expiry cannot stop replacement")
timer.stop()
check(releases == [1,3,2,4,5,6,7], "Release once per assertion")
let workspace = NSWorkspace.shared
let locked = Notification.Name("com.apple.screenIsLocked")
let unlocked = Notification.Name("com.apple.screenIsUnlocked")
for duration in [AwakeInterval.indefinitely, .hour] {
    awake.start(duration)
    let beforeSleep = releases.count
    workspace.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: workspace)
    check(!awake.active && awake.interval == nil && releases.count == beforeSleep + 1,
          "System sleep ends Keep Awake and releases its assertion")
    workspace.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: workspace)
    check(!awake.active, "Wake does not restart Keep Awake")

    awake.start(duration)
    let beforeLock = releases.count
    lockCenter.events.post(name: locked, object: "501")
    check(!awake.active && awake.interval == nil && releases.count == beforeLock + 1,
          "Keyboard lock without system sleep clears Keep Awake and its menu bar cup")
    lockCenter.events.post(name: unlocked, object: "501")
    check(!awake.active && releases.count == beforeLock + 1,
          "Unlock neither restarts the session nor releases it twice")
}
awake.start()
lockCenter.events.post(name: unlocked, object: nil)
check(!awake.active && awake.interval == nil, "Unlock ends a session if the lock notification was missed")
awake.start(.hour)
allowRelease = false
lockCenter.events.post(name: locked, object: nil)
check(awake.active && awake.error != nil, "A failed release on lock keeps the assertion visible")
allowRelease = true
lockCenter.events.post(name: unlocked, object: nil)
check(!awake.active && awake.error == nil, "Unlock retries a failed release")
awake.allowLocked = true
awake.start(.hour, mode: .system)
lockCenter.events.post(name: locked, object: nil)
check(awake.active && awake.locked, "Opt-in locked Mac-only session")
lockCenter.events.post(name: unlocked, object: nil)
awake.start(.hour, mode: .display)
lockCenter.events.post(name: locked, object: nil)
check(!awake.active, "Display sessions always end on lock")
lockCenter.events.post(name: unlocked, object: nil)
awake.start(until: Date().addingTimeInterval(100))
check(awake.timed && requests.last! > 90 && requests.last! <= 100, "Absolute deadline")
awake.stop()
check(awake.selectedMode == .display, "Manual sessions default to Mac + displays")
check(AwakeMode.display.icon != AwakeMode.system.icon, "Separate mode symbols")
let beforeModeChange = requests.count
awake.toggleMode()
check(!awake.active && awake.selectedMode == .system && requests.count == beforeModeChange,
      "Changing the mode while off does not start a session")
awake.start(.hour)
check(awake.mode == .system && awake.timed, "Enable the selected mode")
let deadline = awake.endDate!
awake.toggleMode()
check(awake.mode == .display && awake.interval == .hour &&
      abs(awake.endDate!.timeIntervalSince(deadline)) < 0.5, "Toggling mode preserves the deadline")
awake.start(limit: .process(getpid(), "test"))
awake.toggleMode()
check(awake.mode == .system && awake.limit == .process(getpid(), "test"), "Preserve end condition")
awake.stop()
awake.start(.five)
let beforeExtend = awake.endDate!
awake.extend(15)
check(abs(awake.endDate!.timeIntervalSince(beforeExtend) - 900) < 1, "Extend existing deadline")
awake.stop()
let baseline = ActivitySample(time: 1, busy: 20, idle: 5, traffic: ["en0": [32, 12]])
let sample = ActivitySample(time: 3, busy: 25, idle: 20, traffic: ["en0": [1056, 1036]])
check(sample.rate(since: baseline, network: false) == 25, "CPU percent")
check(sample.rate(since: baseline, network: true) == 1, "Network KiB/s")
check(ActivitySample.read(network: true) != nil && ActivitySample.read(network: false) != nil, "System counters")
let fresh = KeepAwake(power: power)
check(fresh.selectedMode == .display && !fresh.active, "Launch starts in display mode without starting a session")
fresh.start(.hour, mode: .system)
check(fresh.selectedMode == .system && fresh.preference == .display, "Profile overrides only its session")
fresh.stop()
check(fresh.selectedMode == .display, "Return to manual mode after profile")


let downloadTest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: downloadTest, withIntermediateDirectories: false)
defer { try? FileManager.default.removeItem(at: downloadTest) }
let partialDownload = downloadTest.appendingPathComponent("TwinDial.part")
try Data([1]).write(to: partialDownload)
var downloads = DownloadProbe()
check(downloads.check([downloadTest], now: 0, grace: 60) == .busy, "Initial partial download")
try Data([1, 2]).write(to: partialDownload)
check(downloads.check([downloadTest], now: 50, grace: 60) == .busy, "Progress extends idle budget")
check(downloads.check([downloadTest], now: 115, grace: 60) == .idle, "Stale download")
check(downloads.check([downloadTest.appendingPathComponent("missing")], now: 120, grace: 60) == .unavailable, "Folder missing")
check(TaskCPU.read(getpid()) != nil, "Task CPU sample")
print("Download progress and PID activity checks passed")
print("Passed: \(count)")
