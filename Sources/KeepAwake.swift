import AppKit
import IOKit.pwr_mgt
import SwiftUI

enum AwakeInterval: Int, CaseIterable {
    case indefinitely = 0, five = 5, ten = 10, fifteen = 15, thirty = 30
    case hour = 60, twoHours = 120, fiveHours = 300

    var seconds: TimeInterval { TimeInterval(rawValue * 60) }
    var title: String {
        switch self {
        case .indefinitely: "Indefinitely"
        case .hour: "1 hour"
        case .twoHours, .fiveHours: "\(rawValue / 60) hours"
        default: "\(rawValue) minutes"
        }
    }
}

struct PowerRequest {
    let acquire: (TimeInterval) -> IOPMAssertionID?
    let release: (IOPMAssertionID) -> Bool

    @MainActor static let system = PowerRequest(acquire: { seconds in
        var id = IOPMAssertionID(0)
        // The default timeout action turns the assertion off even if the UI is suspended.
        // We still own the ID and release it explicitly when the session ends.
        let result = IOPMAssertionCreateWithDescription(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            "TwinDial Keep Awake" as CFString, nil, nil, nil, seconds, nil, &id
        )
        return result == kIOReturnSuccess ? id : nil
    }, release: { IOPMAssertionRelease($0) == kIOReturnSuccess })
}

@MainActor
final class KeepAwake: NSObject, ObservableObject {
    @Published private(set) var interval: AwakeInterval?
    @Published private(set) var error: String?
    private let power: PowerRequest
    private let lockCenter: DistributedNotificationCenter
    private var assertion: IOPMAssertionID?
    private var pendingRelease: IOPMAssertionID?
    private var expiry: Task<Void, Never>?
    private var deadline: ContinuousClock.Instant?
    var active: Bool { assertion != nil }

    private let secondsFor: (AwakeInterval) -> TimeInterval

    init(power: PowerRequest = .system, lockCenter: DistributedNotificationCenter = .default(),
         secondsFor: @escaping (AwakeInterval) -> TimeInterval = { $0.seconds }) {
        self.secondsFor = secondsFor
        self.power = power
        self.lockCenter = lockCenter
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(stop),
            name: NSApplication.willTerminateNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(stop),
            name: NSWorkspace.willSleepNotification, object: nil)
        // A keyboard lock can leave the Mac awake. Receive loginwindow events even
        // when the menu bar app is inactive. Unlock covers a missed lock or failed release.
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            lockCenter.addObserver(self, selector: #selector(stop), name: Notification.Name(name),
                                   object: nil, suspensionBehavior: .deliverImmediately)
        }
    }

    deinit { lockCenter.removeObserver(self) }

    func toggle() {
        if active { stop() } else { start() }
    }

    func start(_ duration: AwakeInterval = .indefinitely) {
        guard releasePending() else { return }
        let timeout = secondsFor(duration)
        guard let id = power.acquire(timeout) else {
            error = "macOS could not start Keep Awake."
            return
        }
        // Preserve the original deadline and assertion until replacement succeeds.
        if let old = assertion, !power.release(old) {
            if !power.release(id) { pendingRelease = id }
            error = "Could not replace Keep Awake. Retry or quit TwinDial."
            return
        }
        expiry?.cancel()
        expiry = nil
        deadline = nil
        error = nil
        assertion = id
        interval = duration
        guard duration != .indefinitely else { return }
        let end = ContinuousClock.now.advanced(by: .seconds(timeout))
        deadline = end
        expiry = Task { [weak self] in
            do { try await Task.sleep(until: end, clock: .continuous) }
            catch { return }
            guard !Task.isCancelled, self?.deadline == end else { return }
            self?.stop()
        }
    }

    private func releasePending() -> Bool {
        guard let id = pendingRelease else { return true }
        guard power.release(id) else {
            error = "Could not release Keep Awake. Retry or quit TwinDial."
            return false
        }
        pendingRelease = nil
        return true
    }

    @objc func stop() {
        guard releasePending(), let id = assertion else { return }
        guard power.release(id) else {
            error = "Could not release Keep Awake. Retry or quit TwinDial."
            return
        }
        expiry?.cancel()
        expiry = nil
        deadline = nil
        assertion = nil
        interval = nil
        error = nil
    }

    var remaining: String {
        guard let deadline else { return "Indefinitely" }
        let time = ContinuousClock.now.duration(to: deadline).components
        let seconds = max(0, Int(time.seconds) + (time.attoseconds > 0 ? 1 : 0))
        return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
}

struct AwakeRow: View {
    @ObservedObject var awake: KeepAwake

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Button(action: awake.toggle) {
                    Label("Keep Awake", systemImage: awake.active ? "cup.and.saucer.fill" : "cup.and.saucer")
                        .foregroundStyle(awake.active ? Color.orange : Color.primary)
                }
                .buttonStyle(.plain)
                .help(awake.active ? "Stop keeping the Mac awake" : "Keep the Mac and displays awake indefinitely")
                Spacer()
                Menu {
                    ForEach(AwakeInterval.allCases, id: \.rawValue) { duration in
                        Button(duration.title) { awake.start(duration) }
                    }
                    if awake.active {
                        Divider()
                        Button("Stop", action: awake.stop)
                    }
                } label: {
                    if let interval = awake.interval, interval != .indefinitely {
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            Text(awake.remaining).monospacedDigit()
                        }
                    } else {
                        Text(awake.active ? "Indefinitely" : "Timer")
                    }
                }
                .fixedSize()
                Toggle("Keep Awake", isOn: Binding(get: { awake.active }, set: { enabled in
                    if enabled != awake.active { awake.toggle() }
                })).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            if let error = awake.error { Text(error).font(.caption).foregroundStyle(.orange) }
        }
    }
}
