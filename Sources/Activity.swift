import Foundation
import IOKit.ps

struct ActivitySample: Sendable {
    let time: TimeInterval
    let busy: UInt32
    let idle: UInt32
    let traffic: [String: [UInt32]]

    static func read(network: Bool, interface: String = "") -> Self? {
        var counters = [String: [UInt32]]()
        var cpu = host_cpu_load_info_data_t()
        if network {
            var head: UnsafeMutablePointer<ifaddrs>?
            guard getifaddrs(&head) == 0 else { return nil }
            defer { freeifaddrs(head) }
            var cursor = head
            while let address = cursor {
                let item = address.pointee
                cursor = item.ifa_next
                guard item.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
                      item.ifa_flags & UInt32(IFF_LOOPBACK) == 0,
                      item.ifa_flags & UInt32(IFF_UP) != 0,
                      let raw = item.ifa_data else { continue }
                let stats = raw.assumingMemoryBound(to: if_data.self).pointee
                let name = String(cString: item.ifa_name)
                if !interface.isEmpty && name != interface { continue }
                counters[name] = [stats.ifi_ibytes, stats.ifi_obytes]
            }
        } else {
            var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
            let capacity = Int(count)
            let host = mach_host_self()
            defer { _ = mach_port_deallocate(mach_task_self_, host) }
            let status = withUnsafeMutablePointer(to: &cpu) { ptr in
                ptr.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                    host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
                }
            }
            guard status == KERN_SUCCESS else { return nil }
        }
        if network && counters.isEmpty { return nil }
        let ticks = cpu.cpu_ticks
        return Self(time: ProcessInfo.processInfo.systemUptime, busy: ticks.0 &+ ticks.1 &+ ticks.3,
                    idle: ticks.2, traffic: counters)
    }

    func rate(since prior: Self, network: Bool, busiestOnly: Bool = false) -> Double {
        guard time > prior.time else { return 0 }
        if network {
            var bytes = 0.0
            for (name, counts) in traffic {
                guard let old = prior.traffic[name] else { continue }
                let delta = zip(counts, old).reduce(0.0) { $0 + Double($1.0 &- $1.1) }
                bytes = busiestOnly ? max(bytes, delta) : bytes + delta
            }
            return bytes / (time - prior.time) / 1024
        }
        let work = Double(busy &- prior.busy)
        return 100 * work / max(1, work + Double(idle &- prior.idle))
    }

    static var charge: Int? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for item in list {
            guard let source = IOPSGetPowerSourceDescription(info, item)?.takeUnretainedValue() as? [String: Any],
                  source["Type"] as? String == "InternalBattery",
                  let now = source["Current Capacity"] as? Int,
                  let full = source["Max Capacity"] as? Int, full > 0 else { continue }
            return max(0, min(100, 100 * now / full))
        }
        return nil
    }
}

// A short rolling sample follows sustained work without learning single spikes.
// Keep the original thresholds during warm-up and cap the adjustment.
struct ActivityThreshold {
    private var readings: [Double] = []

    mutating func threshold(for rate: Double, network: Bool) -> Double {
        let initial: Double = network ? 100 : 20
        guard rate.isFinite && rate >= 0 else { return initial }
        readings.append(rate)
        if readings.count > 12 { readings.removeFirst() }
        guard readings.count >= 4 else { return initial }
        let typicalHigh = readings.sorted()[(readings.count - 1) * 3 / 4]
        return min(network ? 512 : 40, max(network ? 50 : 10, typicalHigh * 0.4))
    }
}

struct DownloadProbe: Sendable {
    enum Result { case busy, idle, unavailable }
    private var files = [String: String]()
    private var progress = 0.0

    mutating func check(_ urls: [URL], now: Double, grace: Double) -> Result {
        var next = [String: String]()
        var failed = false
        for url in urls {
            do {
                let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
                for file in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys))
                    where ["download","crdownload","part"].contains(file.pathExtension.lowercased()) {
                    let info = try file.resourceValues(forKeys: keys)
                    next[file.path] = "\(info.fileSize ?? 0):\(info.contentModificationDate?.timeIntervalSince1970 ?? 0)"
                }
            } catch { failed = true }
        }
        if next != files { progress = now; files = next }
        if !next.isEmpty && now - progress < grace { return .busy }
        return failed ? .unavailable : .idle
    }
}

// proc_pidinfo reports cumulative task CPU time. One saturated core is 100%.
struct TaskCPU: Sendable {
    let ticks: UInt64
    let time: Double

    static func read(_ pid: Int32) -> Self? {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { return nil }
        return Self(ticks: info.pti_total_user &+ info.pti_total_system, time: ProcessInfo.processInfo.systemUptime)
    }
    func percent(since previous: Self) -> Double? {
        guard ticks >= previous.ticks, time > previous.time else { return nil }
        var scale = mach_timebase_info_data_t()
        guard mach_timebase_info(&scale) == KERN_SUCCESS, scale.denom > 0 else { return nil }
        return Double(ticks - previous.ticks) * Double(scale.numer) / Double(scale.denom) / (time - previous.time) / 1e7
    }
}
