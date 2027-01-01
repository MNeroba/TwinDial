import Foundation
import IOKit.ps

struct ActivitySample: Sendable {
    let time: TimeInterval
    let busy: UInt32
    let idle: UInt32
    let traffic: [String: [UInt32]]

    static func read(network: Bool) -> Self? {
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
                counters[String(cString: item.ifa_name)] = [stats.ifi_ibytes, stats.ifi_obytes]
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
        let ticks = cpu.cpu_ticks
        return Self(time: ProcessInfo.processInfo.systemUptime, busy: ticks.0 &+ ticks.1 &+ ticks.3,
                    idle: ticks.2, traffic: counters)
    }

    func rate(since prior: Self, network: Bool) -> Double {
        guard time > prior.time else { return 0 }
        if network {
            var bytes = 0.0
            for (name, counts) in traffic {
                guard let old = prior.traffic[name] else { continue }
                for (value, last) in zip(counts, old) { bytes += Double(value &- last) }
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
