import CoreAudio
import Foundation

// No HAL listeners or writes in this suite. The fake driver records every request.
@main @MainActor
struct AudioTests {
    static var count = 0

    static func check(_ condition: Bool, _ label: String) {
        precondition(condition, label)
        count += 1
    }

    static func main() async throws {
        for (alive, hidden, output, expected) in [(1, 0, 1, true), (0, 0, 1, false),
                                                 (1, 1, 1, false), (1, 0, 0, false)] {
            check(AudioOutputInfo.eligible(alive: UInt32(alive), hidden: UInt32(hidden),
                                           canBeDefault: UInt32(output)) == expected, "Filter HAL device")
        }
        check(!AudioOutputInfo.eligible(alive: 1, hidden: nil, canBeDefault: nil), "Unknown output capability")
        check(AudioOutputTransport(kAudioDeviceTransportTypeAirPlay, name: "TV") == .airPlay, "AirPlay type")
        check(AudioOutputTransport(kAudioDeviceTransportTypeBluetoothLE, name: "Pods") == .bluetooth, "BLE")
        check(AudioOutputTransport(kAudioDeviceTransportTypeBuiltIn, name: "Headphones") == .headphones, "Jack")
        check(AudioOutputTransport(kAudioDeviceTransportTypeUSB, name: "USB") == .usb, "USB")

        func device(_ number: UInt32, _ name: String, _ type: AudioOutputTransport) -> AudioOutput {
            AudioOutput(id: .init(object: number, uid: "device-\(number)"), name: name, transport: type)
        }
        let acer = device(1, "X27U", .displayPort)
        let dell = device(2, "DELL E2422HS", .hdmi)
        let speakers = device(3, "MacBook Pro Speakers", .builtIn)
        let usb = device(4, "USB DAC", .usb)
        let second = device(5, "USB DAC", .usb)
        let remote = device(6, "X27U", .airPlay)
        let fixed = device(7, "Fixed", .other)
        check(usb.menuName(in: [usb]) == usb.name, "Unique input name stays compact")
        check(usb.menuName(in: [usb, second]) != second.menuName(in: [usb, second]), "Distinct microphone labels")
        let names = [acer.name, dell.name]
        check(acer.displayIndex(in: names) == 0 && dell.displayIndex(in: names) == 1, "Both display transports")
        check(remote.displayIndex(in: names) == nil, "AirPlay with a display name never drives DDC")
        check(acer.displayIndex(in: [acer.name, acer.name]) == nil, "Ambiguous monitor")
        check(usb.displayIndex(in: ["USB DAC"]) == nil, "USB uses system keys")

        var available = [acer, dell, speakers, usb, second, fixed]
        var active: AudioOutput? = acer
        var switches: [AudioOutput.ID] = []
        var writes: [(AudioOutput.ID, Float)] = []
        var mutes: [Bool] = []
        var accept = true
        var volume: Float = 0.4
        var muted = false
        let driver = AudioDriver(outputs: { available }, current: { active }, select: { output in
            switches.append(output.id)
            return accept
        }, level: { output in
            if output == fixed { return nil }
            return OutputLevel(volume: volume, muted: output == usb ? nil : muted)
        }, setVolume: { value, output in
            writes.append((output.id, value))
            if accept { volume = value }
            return accept
        }, setMuted: { value, _ in
            mutes.append(value)
            if accept { muted = value }
            return accept
        })
        let audio = AudioOutputs(driver: driver, timeout: .milliseconds(40))
        audio.refresh()
        check(audio.current == acer && audio.level == nil, "No duplicate system slider for display")
        check(audio.label(usb) != audio.label(second), "Disambiguate duplicate names")
        check(audio.canControl(acer) && !audio.canControl(dell), "Only the active monitor can control sound")
        active = dell
        check(!audio.canControl(acer) && audio.current == dell, "Reject drag after an external route change")
        check(audio.canControl(dell) && !audio.canControl(acer), "Follow active monitor without pointer movement")
        active = acer
        audio.refresh()
        audio.setVolume(0.7, for: acer)
        check(writes.isEmpty, "Do not touch monitor volume through HAL")
        audio.select(acer)
        check(switches.isEmpty, "No redundant switch")
        audio.select(second)
        check(audio.pending == second && audio.current == acer, "Wait for HAL confirmation")
        check(!audio.canControl(acer) && !audio.canControl(second), "Block both sliders during a switch")
        audio.select(dell)
        check(switches == [second.id], "Select by ID and serialize requests")
        active = second
        audio.refresh()
        check(audio.pending == nil && audio.current == second && audio.level?.volume == 0.4, "Confirmed switch")
        active = speakers
        audio.setVolume(1, for: second)
        check(audio.current == speakers && writes.isEmpty, "External route change rejects stale slider")
        audio.setVolume(.nan, for: speakers)
        check(writes.isEmpty, "Ignore invalid level")
        audio.setVolume(1.2, for: speakers)
        check(writes.count == 1 && writes[0].0 == speakers.id && volume == 1, "Clamp system level")
        audio.toggleMute(for: speakers)
        check(mutes == [true] && audio.level?.muted == true && volume == 1, "Mute preserves volume")
        audio.toggleMute(for: speakers)
        check(mutes == [true, false] && !muted, "Unmute")
        active = usb
        audio.refresh()
        audio.toggleMute(for: usb)
        check(mutes.count == 2, "No mute control")
        accept = false
        audio.setVolume(0.2, for: usb)
        check(audio.error != nil && audio.level?.volume == 1, "Volume failure rolls back")
        audio.select(dell)
        check(audio.error != nil && audio.pending == nil && audio.current == usb, "Rejected switch")
        accept = true
        audio.select(speakers)
        audio.setVolume(0.1, for: usb)
        check(writes.count == 2, "Ignore slider during switch")
        available.removeAll { $0 == speakers }
        audio.refresh()
        check(audio.error != nil && audio.pending == nil && audio.current == usb, "Pending output removed")
        let replacement = AudioOutput(id: .init(object: speakers.id.object, uid: "new"), name: speakers.name, transport: .usb)
        available.append(replacement)
        audio.select(speakers)
        check(switches.count == 3 && audio.error != nil, "Reused object ID with different UID")
        audio.select(dell)
        // The confirmation task first has to run on the main actor. Wait for its
        // result under CI load, preserving the injected 40 ms timeout.
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while audio.pending != nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        check(audio.pending == nil && audio.current == usb && audio.error != nil, "Unconfirmed switch times out")
        active = fixed
        audio.refresh()
        audio.setVolume(0.5, for: fixed)
        check(audio.level == nil && writes.count == 2, "Fixed-volume destination")
        available.append(remote)
        audio.refresh()
        check(audio.devices.contains(remote), "Connected AirPlay receiver appears")
        audio.select(remote)
        active = remote
        audio.refresh()
        check(audio.current == remote && audio.pending == nil && audio.level != nil, "Confirmed AirPlay route")
        check(!audio.canControl(acer) && audio.canControl(remote), "AirPlay cannot control a same-named monitor")
        check(audio.name == audio.label(remote) && audio.name != audio.label(acer), "Identify duplicate in header")
        audio.setVolume(0.35, for: remote)
        check(writes.last?.0 == remote.id && volume == 0.35, "AirPlay volume goes to the receiver")
        volume = 0.7
        try await Task.sleep(for: .milliseconds(350))
        check(audio.error != nil && audio.level?.volume == 0.7, "Read back rejected volume without a notification")
        audio.toggleMute(for: remote)
        muted = false
        try await Task.sleep(for: .milliseconds(350))
        check(audio.error != nil && audio.level?.muted == false, "Read back rejected mute")
        accept = false
        audio.toggleMute(for: remote)
        check(audio.error != nil && audio.level?.muted == false, "Handle failed mute")
        accept = true
        audio.setVolume(0.2, for: remote)
        active = dell
        audio.refresh()
        try await Task.sleep(for: .milliseconds(350))
        check(audio.error == nil && audio.level == nil && audio.current == dell, "Cancel stale audio readback")
        active = nil
        available = []
        audio.refresh()
        check(audio.devices.isEmpty && audio.current == nil && audio.level == nil, "No outputs")
        audio.stop()
        print("Audio checks passed: \(count)")
    }
}
