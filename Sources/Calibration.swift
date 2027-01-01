import Foundation

// Store summaries only. The two inner quartiles leave a noise margin on each side.
struct SignalCalibration: Codable, Equatable {
    let desk: Int
    let away: Int
    let threshold: Int
    let returnThreshold: Int
    // Older calibrations keep the original six-second BLE expiry.
    var signalLifetime: Int? = nil

    var valid: Bool {
        (6...22).contains(signalLifetime ?? 6) &&
        (-126 ... -1).contains(desk) && (-126 ... -1).contains(away) &&
        (-95 ... -45).contains(threshold) && away < threshold &&
        returnThreshold >= threshold + 3 && returnThreshold <= desk
    }

    struct Window: Equatable {
        private var values: [Int] = []
        private var first: Double?
        private var last: Double?
        private(set) var longestGap = 0.0
        var count: Int { values.count }
        mutating func add(_ rssi: Int, at time: Double) {
            guard (-126 ... -1).contains(rssi), time.isFinite,
                  last.map({ time - $0 >= 0.70 }) ?? true else { return }
            if first == nil { first = time }
            if let last { longestGap = max(longestGap, time - last) }
            last = time
            values.append(rssi)
        }
        var usable: Bool { count >= 4 && (last ?? 0) - (first ?? 0) >= 5 }
        func percentile(_ fraction: Double) -> Int {
            guard !values.isEmpty else { return 0 }
            return values.sorted()[Int((Double(count - 1) * fraction).rounded())]
        }
    }

    static func fit(desk: Window, away: Window) -> Self? {
        guard desk.usable, away.usable else { return nil }
        let nearEdge = desk.percentile(0.25), farEdge = away.percentile(0.75)
        let gap = nearEdge - farEdge
        guard gap >= 8 else { return nil }
        let threshold = max(-95, min(-45, farEdge + gap / 3))
        let upper = min(nearEdge - 1, threshold + max(3, min(10, gap / 3)))
        guard threshold >= farEdge + 1 else { return nil }
        // Leave room for jitter and the one-second polling interval.
        let lifetime = Int(min(22, max(6, ceil(max(desk.longestGap, away.longestGap)) + 3)))
        let result = Self(desk: desk.percentile(0.5), away: away.percentile(0.5),
                          threshold: threshold, returnThreshold: upper,
                          signalLifetime: lifetime > 6 ? lifetime : nil)
        return result.valid ? result : nil
    }
}

struct CalibrationRun {
    let away: Bool
    let started: Double
    var begin: Double { started + (away ? 10 : 0) }
    var deadline: Double { begin + 60 }
    func finished(at time: Double) -> Bool {
        time >= deadline || (time >= begin + 10 && window.usable)
    }
    private(set) var window = SignalCalibration.Window()

    mutating func observe(_ signal: Int?, at time: Double) {
        guard let signal, time >= begin, !finished(at: time) else { return }
        window.add(signal, at: time)
    }
}

// Estimate small changes in the room only during confirmed use at the desk.
// Never persist the drift or learn from a user walking away.
struct DeskSignal {
    private var readings: [(Double, Int)] = []
    private(set) var offset = 0

    mutating func observe(_ value: Int, at time: Double, reference: SignalCalibration) {
        guard value >= reference.returnThreshold, abs(value - reference.desk) <= 8,
              time.isFinite, readings.last.map({ time - $0.0 >= 0.7 }) ?? true else { return }
        readings.removeAll { time - $0.0 > 90 }
        readings.append((time, value))
        if readings.count > 9 { readings.removeFirst() }
        guard readings.count >= 7 else { return }
        let sorted = readings.map { $0.1 }.sorted()
        let shift = sorted[sorted.count / 2] - reference.desk
        let minShift = max(-3, -95 - reference.threshold, reference.away + 1 - reference.threshold)
        let maxShift = min(3, -45 - reference.threshold, reference.desk - reference.returnThreshold)
        offset = min(maxShift, max(minShift, shift))
    }
}
