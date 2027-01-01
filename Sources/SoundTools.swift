import AppKit
import AVFoundation
import UserNotifications
import CoreAudio

extension AudioOutputInfo {
    private static let gain = Address(mSelector: kAudioDevicePropertyVolumeScalar,
        mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)

    static func inputLevel(_ mic: AudioOutput) -> Float? {
        var key = gain, canWrite = DarwinBoolean(false)
        var value: Float = 0, size = UInt32(MemoryLayout<Float>.size)
        let id = mic.id.object
        guard input()?.id == mic.id, AudioObjectIsPropertySettable(id, &key, &canWrite) == noErr,
              canWrite.boolValue, AudioObjectGetPropertyData(id, &key, 0, nil, &size, &value) == noErr,
              value.isFinite, (0...1).contains(value) else { return nil }
        return value
    }

    static func setInputLevel(_ value: Float, for mic: AudioOutput) -> Bool {
        guard value.isFinite, (0...1).contains(value), inputLevel(mic) != nil else { return false }
        var key = gain, target = value
        return AudioObjectSetPropertyData(mic.id.object, &key, 0, nil, UInt32(MemoryLayout<Float>.size), &target) == noErr
    }
}

@MainActor
final class MicMeter: ObservableObject {
    @Published private(set) var listening = false
    @Published private(set) var level = 0.0
    @Published private(set) var error = ""
    private var engine: AVAudioEngine?
    private var revision = 0

    func stop() {
        revision &+= 1
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        listening = false
        level = 0
        error = ""
    }

    func toggle() {
        if listening { stop(); return }
        let token = revision
        listening = true
        error = ""
        Task {
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            guard revision == token else { return }
            guard allowed else { listening = false; error = L("Allow microphone access in Privacy & Security."); return }
            let source = AVAudioEngine()
            let node = source.inputNode
            let format = node.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                listening = false
                error = L("Microphone unavailable")
                return
            }
            engine = source
            Self.attach(node) { [weak self] value in
                Task { @MainActor in
                    guard let self, self.revision == token else { return }
                    self.level = max(value, self.level * 0.76)
                }
            }
            do { try source.start() } catch {
                stop()
                self.error = L("Microphone unavailable")
            }
        }
    }

    // Audio buffers never leave the capture callback. Only the normalized RMS level is sent to the UI.
    nonisolated private static func attach(_ node: AVAudioInputNode, update: @escaping @Sendable (Double) -> Void) {
        node.installTap(onBus: 0, bufferSize: 2048, format: nil) { buffer, _ in
            guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            var sum: Float = 0
            for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
            let db = 10 * log10(max(1e-6, Double(sum) / Double(buffer.frameLength)))
            update(min(1, max(0, (db + 60) / 60)))
        }
    }
}

@MainActor
enum Notices {
    static func authorize() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func send(_ text: String) {
        let content = UNMutableNotificationContent()
        content.title = "TwinDial"
        content.body = text
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }
}
