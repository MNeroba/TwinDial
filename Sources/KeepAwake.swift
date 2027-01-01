import AppKit
import IOKit.pwr_mgt
import SwiftUI
import IOKit.ps

enum AwakeMode: String, Codable, CaseIterable {
    case display = "Mac + displays"
    case system = "Mac only"

    var icon: String { self == .display ? "display.2" : "laptopcomputer" }
    var alternate: AwakeMode { self == .display ? .system : .display }
}

enum SessionLimit: Equatable {
    case none, power, process(Int32, String), downloads(URL)
    case folders([URL])
    case taskCPU(Int32, String, Int, Int)
    case activity(network: Bool, threshold: Int, grace: Int)

    var title: String {
        switch self {
        case .none: return ""
        case .power: return L("On AC power")
        case .process(_, let name): return name
        case .downloads, .folders: return L("Downloads")
        case .taskCPU(_, let name, _, _): return "CPU · " + name
        case .activity(let network, _, _): return network ? L("Network") : "CPU"
        }
    }

    static var pluggedIn: Bool {
        guard let state = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(state)?.takeUnretainedValue() else { return false }
        return source as String == "AC Power"
    }

    func valid() -> Bool {
        switch self {
        case .none: return true
        case .power: return Self.pluggedIn
        case .process(let pid, _), .taskCPU(let pid, _, _, _): return pid > 0 && (kill(pid, 0) == 0 || errno == EPERM)
        case .activity: return true
        case .folders(let urls): return urls.contains { SessionLimit.downloads($0).valid() }
        case .downloads(let url):
            let files = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
            return files?.contains { ["download", "crdownload", "part"].contains($0.pathExtension.lowercased()) } == true
        }
    }
}

enum AwakeInterval: Int, CaseIterable, Codable {
    case indefinitely = 0, five = 5, ten = 10, fifteen = 15, thirty = 30
    case hour = 60, twoHours = 120, fiveHours = 300, eightHours = 480

    var seconds: TimeInterval { TimeInterval(rawValue * 60) }
    var title: String {
        switch self {
        case .indefinitely: L("Indefinitely")
        case .hour, .twoHours, .fiveHours, .eightHours: "\(rawValue / 60) " + L("hr")
        default: "\(rawValue) " + L("min")
        }
    }
}

struct PowerRequest {
    let acquire: (TimeInterval) -> IOPMAssertionID?
    let release: (IOPMAssertionID) -> Bool

    @MainActor static func live(_ mode: AwakeMode) -> PowerRequest {
        PowerRequest(acquire: { seconds in
        var id = IOPMAssertionID(0)
        // The default timeout action turns the assertion off even if the UI is suspended.
        // We still own the ID and release it explicitly when the session ends.
        let result = IOPMAssertionCreateWithDescription(
            (mode == .system ? kIOPMAssertionTypePreventUserIdleSystemSleep : kIOPMAssertionTypePreventUserIdleDisplaySleep) as CFString,
            "TwinDial Keep Awake" as CFString, nil, nil, nil, seconds, nil, &id
        )
        return result == kIOReturnSuccess ? id : nil
    }, release: { IOPMAssertionRelease($0) == kIOReturnSuccess })
    }
}

@MainActor
final class KeepAwake: NSObject, ObservableObject {
    @Published private(set) var interval: AwakeInterval?
    @Published private(set) var error: String?
    @Published private(set) var preference: AwakeMode = .display
    @Published private(set) var mode: AwakeMode = .display
    @Published private(set) var limit: SessionLimit = .none
    @Published private(set) var locked = false
    var allowLocked = false
    var batteryFloor = 0
    var completion: (String) -> Void = { _ in }
    var downloadFolders: [URL] = []
    var cpuThreshold = 20
    var networkThreshold = 100
    var idleSeconds = 60
    var networkInterface = ""
    var adaptiveActivity = false
    var chooseInterface = false
    private(set) var revision = 0
    @Published private(set) var detail = ""
    private var lastBusy = 0.0
    private var downloadProbe = DownloadProbe()
    private var checking: Task<Void, Never>?

    func startDownloads(_ folders: [URL]) {
        checking?.cancel()
        let grace = Double(idleSeconds)
        checking = Task {
            let result = await Task.detached {
                var probe = DownloadProbe()
                return probe.check(folders, now: ProcessInfo.processInfo.systemUptime, grace: grace)
            }.value
            guard !Task.isCancelled else { return }
            if result == .busy { start(limit: .folders(folders)) }
            else { error = result == .idle ? L("No matching process, download or AC power.") : L("Folder unavailable") }
        }
    }

    private var lowBattery: Bool {
        batteryFloor > 0 && !SessionLimit.pluggedIn && (ActivitySample.charge ?? 101) <= batteryFloor
    }

    func checkBattery() {
        if active && lowBattery { finish(L("Battery limit reached")) }
    }

    private func finish(_ reason: String) {
        guard active else { return }
        stop()
        if !active { completion(reason) }
    }

    func extend(_ minutes: Int) {
        guard let endDate, let interval, minutes > 0 else { return }
        start(interval, mode: mode, limit: limit, until: endDate.addingTimeInterval(Double(minutes) * 60))
    }

    private var monitor: Task<Void, Never>?
    private let driver: PowerRequest?
    private var power: PowerRequest { driver ?? .live(mode) }
    private let lockCenter: DistributedNotificationCenter
    private var assertion: IOPMAssertionID?
    private var pendingRelease: IOPMAssertionID?
    private var expiry: Task<Void, Never>?
    private var deadline: ContinuousClock.Instant?
    var active: Bool { assertion != nil }

    private let secondsFor: (AwakeInterval) -> TimeInterval

    init(power: PowerRequest? = nil, lockCenter: DistributedNotificationCenter = .default(),
         secondsFor: @escaping (AwakeInterval) -> TimeInterval = { $0.seconds }) {
        self.secondsFor = secondsFor
        self.driver = power
        self.lockCenter = lockCenter
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(stop),
            name: NSApplication.willTerminateNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(stop),
            name: NSWorkspace.willSleepNotification, object: nil)
        // A keyboard lock can leave the Mac awake. Receive loginwindow events even
        // when the menu bar app is inactive. Unlock covers a missed lock or failed release.
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            lockCenter.addObserver(self, selector: #selector(screenChanged(_:)), name: Notification.Name(name),
                                   object: nil, suspensionBehavior: .deliverImmediately)
        }
    }

    deinit { lockCenter.removeObserver(self) }

    @objc private func screenChanged(_ event: Notification) {
        locked = event.name.rawValue == "com.apple.screenIsLocked"
        if mode != .system || !allowLocked { stop() }
    }

    var selectedMode: AwakeMode { active ? mode : preference }

    func toggleMode() {
        let next = selectedMode.alternate
        if let interval {
            // Change the assertion without resetting the countdown or its end condition.
            start(interval, mode: next, limit: limit, until: endDate)
            guard mode == next else { return }
        }
        preference = next
    }

    func toggle() {
        if active { stop() } else { start() }
    }

    func start(_ duration: AwakeInterval = .indefinitely, mode requested: AwakeMode? = nil,
               limit condition: SessionLimit = .none, until: Date? = nil) {
        let next = requested ?? selectedMode
        guard !locked || (next == .system && allowLocked) else { return }
        guard !lowBattery else {
            checkBattery()
            error = L("Battery limit reached")
            return
        }
        checking?.cancel()
        let folders: [URL]
        switch condition {
        case .folders(let urls): folders = urls
        case .downloads(let url): folders = [url]
        default: folders = []
        }
        guard !folders.isEmpty || condition.valid() else {
            error = L("No matching process, download or AC power.")
            return
        }
        guard releasePending() else { return }
        let timeout = until.map { max(1, $0.timeIntervalSinceNow) } ?? secondsFor(duration)
        guard let id = (driver ?? .live(next)).acquire(timeout) else {
            error = L("macOS could not start Keep Awake.")
            return
        }
        // Preserve the original deadline and assertion until replacement succeeds.
        if let old = assertion, !power.release(old) {
            if !power.release(id) { pendingRelease = id }
            error = L("Could not replace Keep Awake. Retry or quit TwinDial.")
            return
        }
        expiry?.cancel()
        expiry = nil
        deadline = nil
        error = nil
        if condition != limit || !active {
            lastBusy = ProcessInfo.processInfo.systemUptime
            detail = ""
            downloadProbe = DownloadProbe()
        }
        revision += 1
        assertion = id
        mode = next
        limit = condition
        interval = duration
        monitor?.cancel()
        if condition != .none {
            monitor = Task { [weak self] in
                var sample: ActivitySample?
                var previousCPU: TaskCPU?
                var detector = ActivityThreshold()
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                    if case .activity(let network, let threshold, let grace) = condition {
                        guard let self else { return }
                        let now = ProcessInfo.processInfo.systemUptime
                        guard let current = ActivitySample.read(network: network, interface: network ? self.networkInterface : "") else {
                            self.lastBusy = now
                            self.detail = L("Measurement unavailable")
                            sample = nil
                            continue
                        }
                        if let old = sample {
                            let rate = current.rate(since: old, network: network, busiestOnly: self.chooseInterface)
                            let limit = self.adaptiveActivity ? detector.threshold(for: rate, network: network) : Double(threshold)
                            if rate >= limit { self.lastBusy = current.time }
                            let left = max(0, grace - Int(now - self.lastBusy))
                            self.detail = String(format: "%.1f", rate) + (network ? " KiB/s" : "% CPU") +
                                " · " + L("Idle time") + " \(left) s"
                        }
                        sample = current
                        if now - self.lastBusy >= Double(grace) { self.finish(L("Activity ended")); return }
                    } else if case .taskCPU(let pid, _, let threshold, let grace) = condition {
                        guard let self else { return }
                        guard condition.valid() else { self.finish(L("Session ended")); return }
                        guard let current = TaskCPU.read(pid) else {
                            self.lastBusy = ProcessInfo.processInfo.systemUptime
                            previousCPU = nil
                            self.detail = L("Measurement unavailable")
                            continue
                        }
                        if let previousCPU, let rate = current.percent(since: previousCPU) {
                            let limit = self.adaptiveActivity ? detector.threshold(for: rate, network: false) : Double(threshold)
                            if rate >= limit { self.lastBusy = current.time }
                            let left = max(0, grace - Int(current.time - self.lastBusy))
                            self.detail = String(format: "%.1f%% CPU", rate) + " · " + L("Idle time") + " \(left) s"
                            if left == 0 { self.finish(L("Activity ended")); return }
                        }
                        previousCPU = current
                    } else if !folders.isEmpty {
                        guard let self else { return }
                        let old = self.downloadProbe, grace = Double(self.idleSeconds)
                        let (probe, result) = await Task.detached {
                            var probe = old
                            let result = probe.check(folders, now: ProcessInfo.processInfo.systemUptime, grace: grace)
                            return (probe, result)
                        }.value
                        guard !Task.isCancelled else { return }
                        self.downloadProbe = probe
                        self.detail = result == .unavailable ? L("Folder unavailable") : L("Downloads")
                        if result == .idle { self.finish(L("Session ended")); return }
                    } else {
                        let valid = await Task.detached { condition.valid() }.value
                        guard !Task.isCancelled else { return }
                        if !valid { self?.finish(L("Session ended")); return }
                    }
                }
            }
        }
        guard timeout > 0 else { return }
        let end = ContinuousClock.now.advanced(by: .seconds(timeout))
        deadline = end
        expiry = Task { [weak self] in
            do { try await Task.sleep(until: end, clock: .continuous) }
            catch { return }
            guard !Task.isCancelled, self?.deadline == end else { return }
            self?.finish(L("Timer finished"))
        }
    }

    private func releasePending() -> Bool {
        guard let id = pendingRelease else { return true }
        guard power.release(id) else {
            error = L("Could not release Keep Awake. Retry or quit TwinDial.")
            return false
        }
        pendingRelease = nil
        return true
    }

    @objc func stop() {
        checking?.cancel()
        guard releasePending(), let id = assertion else { return }
        guard power.release(id) else {
            error = L("Could not release Keep Awake. Retry or quit TwinDial.")
            return
        }
        expiry?.cancel()
        expiry = nil
        deadline = nil
        revision += 1
        detail = ""
        assertion = nil
        monitor?.cancel()
        monitor = nil
        limit = .none
        interval = nil
        error = nil
    }

    var endDate: Date? {
        guard let deadline else { return nil }
        let t = ContinuousClock.now.duration(to: deadline).components
        return Date().addingTimeInterval(Double(t.seconds) + Double(t.attoseconds) / 1e18)
    }
    var timed: Bool { deadline != nil }
    var remaining: String {
        guard let deadline else { return L("Indefinitely") }
        let time = ContinuousClock.now.duration(to: deadline).components
        let seconds = max(0, Int(time.seconds) + (time.attoseconds > 0 ? 1 : 0))
        return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
}

struct AwakeRow: View {
    @ObservedObject var awake: KeepAwake
    @State private var date = Date().addingTimeInterval(3600)
    @State private var showTime = false
    @State private var pid = ""
    @State private var showPID = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button(action: awake.toggle) {
                    Label(L("Keep Awake"), systemImage: awake.active ? "cup.and.saucer.fill" : "cup.and.saucer")
                        .foregroundStyle(awake.active ? Color.orange : Color.primary)
                }.buttonStyle(.plain).fixedSize()
                Spacer(minLength: 0)
                let mode = awake.selectedMode
                Button(action: awake.toggleMode) {
                    Image(systemName: mode.icon)
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 28, height: 24).contentShape(Rectangle())
                        .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help(L(mode.rawValue) + " → " + L(mode.alternate.rawValue))
                .accessibilityLabel(L("Mode"))
                .accessibilityValue(L(mode.rawValue))
                .accessibilityHint(L(mode.alternate.rawValue))
                Menu {
                    if awake.timed {
                        ForEach([15, 30, 60], id: \.self) { minutes in
                            Button("+\(minutes) " + L("min")) { awake.extend(minutes) }
                        }
                        Divider()
                    }
                    ForEach(AwakeInterval.allCases, id: \.rawValue) { duration in
                        Button(duration.title) { awake.start(duration) }
                    }
                    Divider()
                    Button(L("Until time…")) { date = Date().addingTimeInterval(3600); showTime = true }
                    Menu(L("Until app quits")) {
                        ForEach(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular },
                                id: \.processIdentifier) { app in
                            let name = app.localizedName ?? String(app.processIdentifier)
                            Button(name) { awake.start(limit: .process(app.processIdentifier, name)) }
                        }
                    }
                    Button(L("Until process exits…")) { pid = ""; showPID = true }
                    Button(L("On AC power")) { awake.start(limit: .power) }
                    Button(L("While downloading")) {
                        awake.startDownloads([URL.downloadsDirectory] + awake.downloadFolders)
                    }
                    Button(awake.adaptiveActivity ? L("While network is active") : L("Network") + " ≥ \(awake.networkThreshold) KiB/s") {
                        awake.start(limit: .activity(network: true, threshold: awake.networkThreshold, grace: awake.idleSeconds))
                    }
                    Button(awake.adaptiveActivity ? L("While CPU is busy") : "CPU ≥ \(awake.cpuThreshold)%") {
                        awake.start(limit: .activity(network: false, threshold: awake.cpuThreshold, grace: awake.idleSeconds))
                    }
                    Menu(L("CPU by app")) {
                        ForEach(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular },
                                id: \.processIdentifier) { app in
                            let name = app.localizedName ?? String(app.processIdentifier)
                            Button(name) {
                                awake.start(limit: .taskCPU(app.processIdentifier, name, awake.cpuThreshold, awake.idleSeconds))
                            }
                        }
                    }
                    if awake.active { Divider(); Button(L("Stop"), action: awake.stop) }
                } label: {
                    if awake.timed {
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            Text(awake.remaining).monospacedDigit()
                        }
                    } else {
                        Text(awake.active ? (awake.limit == .none ? L("Indefinitely") : awake.limit.title) : L("Timer"))
                            .lineLimit(1)
                    }
                }.frame(minWidth: 85, maxWidth: 140)
                Toggle(L("Keep Awake"), isOn: Binding(get: { awake.active }, set: { enabled in
                    if enabled != awake.active { awake.toggle() }
                })).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            if !awake.detail.isEmpty { Text(awake.detail).font(.caption).foregroundStyle(.secondary) }
            if let error = awake.error { Text(error).font(.caption).foregroundStyle(.orange) }
        }
        .popover(isPresented: $showTime) {
            HStack {
                DatePicker(L("Until"), selection: $date, in: Date()...)
                Button(L("Start")) { showTime = false; awake.start(until: date) }.disabled(date <= Date())
            }.padding()
        }
        .popover(isPresented: $showPID) {
            HStack {
                TextField("PID", text: $pid).frame(width: 92)
                Button(L("Start")) {
                    showPID = false
                    if let id = Int32(pid) { awake.start(limit: .process(id, "PID " + pid)) }
                }.disabled((Int32(pid) ?? 0) <= 0)
            }.padding()
        }
    }
}
