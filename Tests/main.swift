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
check(MediaKeyAction.from(nxKeyType: 3) == .brightnessDown, "Brightness down")
check(MediaKeyAction.from(nxKeyType: 7) == .muteToggle, "Mute")
check(MediaKeyAction.from(nxKeyType: 16) == nil, "Play passes through")
check(MediaKeyAction.brightnessUp.signedDelta(fineStep: true) == 1.0/64, "Fine adjustment")
var packet: [UInt8] = [0x6e,0x88,2,0,0x62,0,0,100,0,31]
packet.append(packet.reduce(0x50, ^))
check(ExternalDisplayDDC.scanReply(in: [1,2]+packet, vcp: 0x62)?.current == 31, "Prefixed reply")
check(ExternalDisplayDDC.scanReply(in: packet, vcp: 0x10) == nil, "Wrong feature")
packet[10] ^= 1
check(ExternalDisplayDDC.scanReply(in: packet, vcp: 0x62) == nil, "Bad checksum")
let acer = DDCServiceMatcher.Candidate(legacyManufacturerID: 1138, productID: 2838)
let dell = DDCServiceMatcher.Candidate(legacyManufacturerID: 4268, productID: 61753)
let target = DDCServiceMatcher.Target(vendorNumber: 1138, productNumber: 2838, serialNumber: 0)
check(DDCServiceMatcher.bestIndex(of: [dell, acer], against: target, fallbackIndex: 0) == 1, "Reversed order")

check(AwakeInterval.allCases.map { $0.seconds } == [0,300,600,900,1800,3600,7200,18000], "Presets")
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
let awake = KeepAwake(power: power)
check(!awake.active, "Inactive at launch")
awake.toggle()
check(awake.interval == .indefinitely && requests == [0], "Default indefinite")
awake.start(.hour)
check(releases == [1] && requests.last == 3600, "Replace session")
allowRelease = false
awake.start(.five)
check(awake.error != nil && awake.interval == .hour && requests.count == 2, "Avoid duplicate assertions")
allowRelease = true
awake.toggle()
check(!awake.active && awake.error == nil && releases == [1,2], "Stop and clear error")
awake.toggle()
check(awake.interval == .indefinitely, "No remembered timeout")
awake.stop()
let denied = KeepAwake(power: PowerRequest(acquire: { _ in nil }, release: { _ in false }))
denied.toggle()
check(!denied.active && denied.error != nil, "Acquisition failure")
let timer = KeepAwake(power: power, secondsFor: { $0 == .indefinitely ? 0 : 0.02 })
timer.start(.five)
try await Task.sleep(for: .milliseconds(100))
check(!timer.active && releases.last == 4, "Automatic expiry")
timer.start(.ten)
timer.start()
try await Task.sleep(for: .milliseconds(100))
check(timer.active && releases.last == 5, "Cancelled expiry cannot stop replacement")
timer.stop()
check(releases == [1,2,3,4,5,6], "Release once per assertion")
print("Passed: \(count)")
