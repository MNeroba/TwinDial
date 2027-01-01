// Adapted 2026-12-20 from aquitaine/OpenDisplay, GPL-3.0-or-later. See NOTICE.
import AudioToolbox
import CoreAudio
import Foundation

enum AudioOutputTransport: Equatable {
    case hdmi, displayPort, builtIn, headphones, usb, bluetooth, airPlay, other

    init(_ type: UInt32, name: String) {
        switch type {
        case kAudioDeviceTransportTypeHDMI: self = .hdmi
        case kAudioDeviceTransportTypeDisplayPort: self = .displayPort
        case kAudioDeviceTransportTypeAirPlay: self = .airPlay
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: self = .bluetooth
        case kAudioDeviceTransportTypeUSB: self = .usb
        case kAudioDeviceTransportTypeBuiltIn:
            self = name.localizedCaseInsensitiveContains("headphone") ? .headphones : .builtIn
        default: self = .other
        }
    }

    var isDisplay: Bool { self == .hdmi || self == .displayPort }

    var icon: String {
        switch self {
        case .hdmi, .displayPort: "display"
        case .airPlay: "airplayaudio"
        case .bluetooth, .headphones: "headphones"
        case .usb: "cable.connector"
        case .builtIn: "laptopcomputer"
        case .other: "speaker.wave.2"
        }
    }
}

struct AudioOutput: Identifiable, Equatable {
    // HAL object IDs can be reused after a disconnect. Keep both identifiers
    // in the menu so a click from an old menu cannot select a new device.
    struct ID: Hashable {
        let object: AudioDeviceID
        let uid: String
    }
    let id: ID
    let name: String
    let transport: AudioOutputTransport

    func menuName(in devices: [AudioOutput]) -> String {
        guard devices.contains(where: { $0.id != id && $0.name == name }) else { return name }
        return "\(name) · #\(id.object)"
    }

    func displayIndex(in names: [String]) -> Int? {
        transport.isDisplay ? Dial.audioIndex(name, names: names) : nil
    }
}

struct OutputLevel: Equatable {
    let volume: Float
    let muted: Bool?
}

enum AudioOutputInfo {
    typealias Address = AudioObjectPropertyAddress
    static let system = AudioObjectID(kAudioObjectSystemObject)
    static let devices = address(kAudioHardwarePropertyDevices)
    static let defaultOutput = address(kAudioHardwarePropertyDefaultOutputDevice)
    static let mainVolume = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, output: true)
    static let scalar = address(kAudioDevicePropertyVolumeScalar, output: true)
    static let mute = address(kAudioDevicePropertyMute, output: true)

    static func address(_ selector: AudioObjectPropertySelector, output: Bool = false) -> Address {
        Address(mSelector: selector, mScope: output ? kAudioDevicePropertyScopeOutput : kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
    }

    // AudioDeviceID, flags, transport codes and Float32 bit patterns are all 32 bits.
    private static func word(_ id: AudioObjectID, _ property: Address) -> UInt32? {
        var key = property, value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        let result = AudioObjectGetPropertyData(id, &key, 0, nil, &size, &value)
        return result == noErr && size == MemoryLayout<UInt32>.size ? value : nil
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var key = address(selector), value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(id, &key, 0, nil, &size, $0)
        }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func writable(_ id: AudioObjectID, _ property: Address) -> Bool {
        var key = property, result: DarwinBoolean = false
        return AudioObjectIsPropertySettable(id, &key, &result) == noErr && result.boolValue
    }

    private static func write(_ value: UInt32, to id: AudioObjectID, _ property: Address) -> Bool {
        var key = property, data = value
        return writable(id, key) &&
            AudioObjectSetPropertyData(id, &key, 0, nil, UInt32(MemoryLayout.size(ofValue: data)), &data) == noErr
    }

    private static func device(_ id: AudioDeviceID) -> AudioOutput? {
        guard id != kAudioObjectUnknown, let uid = string(id, kAudioDevicePropertyDeviceUID), !uid.isEmpty,
              let name = string(id, kAudioObjectPropertyName), !name.isEmpty else { return nil }
        let transport = AudioOutputTransport(word(id, address(kAudioDevicePropertyTransportType)) ?? 0, name: name)
        return AudioOutput(id: .init(object: id, uid: uid), name: name, transport: transport)
    }

    static func currentDefaultOutput() -> AudioOutput? {
        word(system, defaultOutput).flatMap(device)
    }

    static func eligible(alive: UInt32?, hidden: UInt32?, canBeDefault: UInt32?) -> Bool {
        alive == 1 && hidden != 1 && canBeDefault == 1
    }

    static func available(_ id: AudioDeviceID) -> AudioOutput? {
        guard eligible(alive: word(id, address(kAudioDevicePropertyDeviceIsAlive)),
                       hidden: word(id, address(kAudioDevicePropertyIsHidden)),
                       canBeDefault: word(id, address(kAudioDevicePropertyDeviceCanBeDefaultDevice, output: true)))
        else { return nil }
        return device(id)
    }

    static func outputs() -> [AudioOutput] { deviceList(available) }

    private static func deviceList(_ resolve: (AudioDeviceID) -> AudioOutput?) -> [AudioOutput] {
        var key = devices
        let stride = UInt32(MemoryLayout<AudioDeviceID>.stride)
        // The device list may grow between the two HAL calls.
        for _ in 0..<2 {
            var bytes: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(system, &key, 0, nil, &bytes) == noErr,
                  bytes > 0, bytes % stride == 0 else { return [] }
            var ids = [AudioDeviceID](repeating: 0, count: Int(bytes / stride))
            guard AudioObjectGetPropertyData(system, &key, 0, nil, &bytes, &ids) == noErr else { continue }
            return ids.prefix(Int(bytes / stride)).compactMap(resolve)
        }
        return []
    }

    static func select(_ output: AudioOutput) -> Bool {
        guard available(output.id.object)?.id == output.id else { return false }
        return write(output.id.object, to: system, defaultOutput)
    }

    private static func volumeControl(_ id: AudioDeviceID) -> (Address, Float)? {
        // Virtual main also covers stereo devices without a main scalar and preserves balance.
        for key in [mainVolume, scalar] where writable(id, key) {
            guard let bits = word(id, key) else { continue }
            let value = Float(bitPattern: bits)
            if value.isFinite && (0...1).contains(value) { return (key, value) }
        }
        return nil
    }

    static func level(_ output: AudioOutput) -> OutputLevel? {
        let id = output.id.object
        guard !output.transport.isDisplay, let (_, volume) = volumeControl(id) else { return nil }
        let muted = writable(id, mute) ? word(id, mute).map { $0 != 0 } : nil
        return OutputLevel(volume: volume, muted: muted)
    }

    static func setVolume(_ value: Float, for output: AudioOutput) -> Bool {
        guard !output.transport.isDisplay, value.isFinite, (0...1).contains(value),
              let (key, _) = volumeControl(output.id.object),
              currentDefaultOutput()?.id == output.id else { return false }
        return write(value.bitPattern, to: output.id.object, key)
    }

    static func setMuted(_ muted: Bool, for output: AudioOutput) -> Bool {
        guard !output.transport.isDisplay, currentDefaultOutput()?.id == output.id else { return false }
        return write(muted ? 1 : 0, to: output.id.object, mute)
    }
}

extension AudioOutputInfo {
    static let defaultInput = address(kAudioHardwarePropertyDefaultInputDevice)
    static let micMute = Address(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeInput,
                                 mElement: kAudioObjectPropertyElementMain)
    static func input() -> AudioOutput? { word(system, defaultInput).flatMap(device) }
    static func inputs() -> [AudioOutput] {
        let key = Address(mSelector: kAudioDevicePropertyDeviceCanBeDefaultDevice,
                          mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        return deviceList { id in
            guard eligible(alive: word(id, address(kAudioDevicePropertyDeviceIsAlive)),
                           hidden: word(id, address(kAudioDevicePropertyIsHidden)),
                           canBeDefault: word(id, key)) else { return nil }
            return device(id)
        }
    }
    static func selectInput(_ mic: AudioOutput) -> Bool {
        guard inputs().contains(where: { $0.id == mic.id }) else { return false }
        return write(mic.id.object, to: system, defaultInput)
    }
    static func inputMuted(_ mic: AudioOutput) -> Bool? {
        guard device(mic.id.object)?.id == mic.id, writable(mic.id.object, micMute) else { return nil }
        return word(mic.id.object, micMute).map { $0 != 0 }
    }
    static func muteInput(_ mic: AudioOutput, _ muted: Bool) -> Bool {
        guard input()?.id == mic.id, inputMuted(mic) != nil else { return false }
        return write(muted ? 1 : 0, to: mic.id.object, micMute)
    }
}
