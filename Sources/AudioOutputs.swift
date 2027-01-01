import Combine
import CoreAudio
import Foundation

/// Tests can change routes or remove devices without touching the Mac's audio.
struct AudioDriver {
    var outputs: () -> [AudioOutput] = AudioOutputInfo.outputs
    var current: () -> AudioOutput? = AudioOutputInfo.currentDefaultOutput
    var select: (AudioOutput) -> Bool = AudioOutputInfo.select
    var level: (AudioOutput) -> OutputLevel? = AudioOutputInfo.level
    var setVolume: (Float, AudioOutput) -> Bool = AudioOutputInfo.setVolume
    var setMuted: (Bool, AudioOutput) -> Bool = AudioOutputInfo.setMuted
}

@MainActor
final class AudioOutputs: ObservableObject {
    @Published private(set) var devices: [AudioOutput] = []
    @Published private(set) var current: AudioOutput?
    @Published private(set) var level: OutputLevel?
    @Published private(set) var pending: AudioOutput?
    @Published private(set) var error: String?
    private let driver: AudioDriver
    private var confirmation: Task<Void, Never>?
    private var readback: Task<Void, Never>?
    private let timeout: Duration
    private var listening = false
    private var subscriptions: [Subscription] = []

    init(driver: AudioDriver = AudioDriver(), timeout: Duration = .seconds(3)) {
        self.driver = driver
        self.timeout = timeout
    }

    var name: String { current.map(label) ?? L("Choose audio output") }

    func label(_ output: AudioOutput) -> String {
        guard devices.filter({ $0.name == output.name }).count > 1 else { return output.name }
        return "\(output.name) · #\(output.id.object)"
    }

    func start() {
        listening = true
        refresh()
    }

    func stop() {
        listening = false
        confirmation?.cancel()
        readback?.cancel()
        pending = nil
        for item in subscriptions { item.remove() }
        subscriptions.removeAll()
    }

    func refresh() {
        let list = driver.outputs()
        let active = driver.current()
        if current != active {
            readback?.cancel()
            // A reconnected device can have the previous object's number but a different UID.
            subscriptions.removeAll { item in
                guard item.object != AudioOutputInfo.system else { return false }
                item.remove()
                return true
            }
            current = active
            error = nil
        }
        if devices != list { devices = list }
        if let pending {
            if active?.id == pending.id {
                finishSelection()
            } else if !list.contains(where: { $0.id == pending.id }) {
                finishSelection(L("The output disconnected. Choose another device."))
            }
        }
        updateLevel()
        if listening { observeChanges() }
    }

    func select(_ output: AudioOutput) {
        guard pending == nil else { return }
        refresh()
        guard devices.contains(where: { $0.id == output.id }) else {
            error = L("This output is no longer available.")
            return
        }
        error = nil
        guard current?.id != output.id else { return }
        readback?.cancel()
        pending = output
        guard driver.select(output) else {
            refresh()
            finishSelection(L("Could not switch output. Check Sound Settings."))
            return
        }
        // HAL accepts the request before the route necessarily becomes active.
        refresh()
        guard pending != nil else { return }
        confirmation = Task { [weak self, timeout] in
            do { try await Task.sleep(for: timeout) } catch { return }
            guard let self, self.pending?.id == output.id else { return }
            self.refresh()
            if self.pending != nil { self.finishSelection(L("macOS did not confirm the output change.")) }
        }
    }

    private func finishSelection(_ message: String? = nil) {
        confirmation?.cancel()
        confirmation = nil
        pending = nil
        error = message
    }

    private func updateLevel() {
        let next = current.flatMap { $0.transport.isDisplay ? nil : driver.level($0) }
        if level != next { level = next }
    }

    // A drag started before a route change must never control the previous output.
    func canControl(_ output: AudioOutput) -> Bool {
        guard pending == nil, current?.id == output.id else { return false }
        guard driver.current()?.id == output.id else { refresh(); return false }
        return true
    }

    func setVolume(_ value: Float, for output: AudioOutput, feedback: ((Float?) -> Void)? = nil) {
        guard value.isFinite, !output.transport.isDisplay, canControl(output), let level else { return }
        readback?.cancel()
        let target = Dial.clamp(value)
        guard driver.setVolume(target, output) else {
            refresh()
            feedback?(nil)
            error = L("Could not change output volume.")
            return
        }
        self.level = OutputLevel(volume: target, muted: level.muted)
        error = nil
        feedback?(target)
        verifyLevel(for: output, feedback: feedback, message: L("The device returned a different volume.")) {
            abs($0.volume - target) <= 0.035
        }
    }

    func toggleMute(for output: AudioOutput, feedback: ((Float?) -> Void)? = nil) {
        guard !output.transport.isDisplay, canControl(output), let muted = driver.level(output)?.muted else { return }
        readback?.cancel()
        guard driver.setMuted(!muted, output) else {
            refresh()
            feedback?(nil)
            error = L("Could not change output mute.")
            return
        }
        error = nil
        updateLevel()
        feedback?(level?.volume)
        verifyLevel(for: output, feedback: feedback, message: L("The device did not confirm mute.")) { $0.muted == !muted }
    }

    // Some devices acknowledge a write before applying it, or send no notification.
    private func verifyLevel(for output: AudioOutput, feedback: ((Float?) -> Void)?,
                             message: String, matches: @escaping (OutputLevel) -> Bool) {
        readback = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            guard let self, self.current?.id == output.id else { return }
            self.refresh()
            guard self.current?.id == output.id else { return }
            if let actual = self.level, matches(actual) {
                feedback?(actual.volume)
            } else {
                feedback?(nil)
                self.error = message
            }
        }
    }

    private struct Subscription {
        let object: AudioObjectID
        let key: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock

        func remove() {
            var address = key
            AudioObjectRemovePropertyListenerBlock(object, &address, .main, block)
        }
    }

    private func observeChanges() {
        let system = AudioOutputInfo.system
        observe(system, AudioOutputInfo.devices)
        observe(system, AudioOutputInfo.defaultOutput)
        guard let current else { return }
        let id = current.id.object
        observe(id, AudioOutputInfo.address(kAudioObjectPropertyName))
        observe(id, AudioOutputInfo.address(kAudioDevicePropertyDataSource, output: true))
        if !current.transport.isDisplay {
            for key in [AudioOutputInfo.mainVolume, AudioOutputInfo.scalar, AudioOutputInfo.mute] {
                observe(id, key, levelOnly: true)
            }
        }
    }

    private func observe(_ id: AudioObjectID, _ key: AudioObjectPropertyAddress, levelOnly: Bool = false) {
        guard !subscriptions.contains(where: { $0.object == id && $0.key.mSelector == key.mSelector }) else { return }
        var address = key
        guard AudioObjectHasProperty(id, &address) else { return }
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.listening else { return }
                if levelOnly {
                    if self.current?.id.object == id { self.updateLevel() }
                } else {
                    self.refresh()
                }
            }
        }
        if AudioObjectAddPropertyListenerBlock(id, &address, .main, listener) == noErr {
            subscriptions.append(Subscription(object: id, key: key, block: listener))
        }
    }
}
