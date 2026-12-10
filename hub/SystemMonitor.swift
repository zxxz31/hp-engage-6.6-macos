import Foundation
import Darwin

enum MemoryPressureLevel: Int {
    case normal = 1     // Green in Activity Monitor
    case warning = 2    // Amber/Orange in Activity Monitor
    case critical = 4   // Red in Activity Monitor
}

final class SystemMonitor: ObservableObject {
    @Published var cpuUsage: Double = 0.0
    @Published var memUsedGB: Double = 0.0
    @Published var memTotalGB: Double = 16.0
    @Published var memPercent: Double = 0.0
    @Published var memPressure: MemoryPressureLevel = .normal
    @Published var netDownBytesPerSec: Double = 0.0
    @Published var netUpBytesPerSec: Double = 0.0

    private var timer: Timer?
    private var prevCPU = host_cpu_load_info_data_t()
    private var hasPrevCPU = false
    private var prevInBytes: UInt64 = 0
    private var prevOutBytes: UInt64 = 0
    private var prevNetTime: CFAbsoluteTime = 0

    init() {
        memTotalGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0
        refresh()
    }

    func start() {
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        updateCPU()
        updateMemory()
        updateMemoryPressure()
        updateNetwork()
    }

    private func updateCPU() {
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        var info = host_cpu_load_info_data_t()
        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return }

        if hasPrevCPU {
            let user = Double(info.cpu_ticks.0 &- prevCPU.cpu_ticks.0)
            let sys  = Double(info.cpu_ticks.1 &- prevCPU.cpu_ticks.1)
            let idle = Double(info.cpu_ticks.2 &- prevCPU.cpu_ticks.2)
            let nice = Double(info.cpu_ticks.3 &- prevCPU.cpu_ticks.3)
            let total = user + sys + idle + nice
            if total > 0 {
                cpuUsage = min(max((user + sys + nice) / total, 0.0), 1.0)
            }
        }
        prevCPU = info
        hasPrevCPU = true
    }

    private func updateMemory() {
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        var vmStat = vm_statistics64_data_t()
        let kr = withUnsafeMutablePointer(to: &vmStat) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return }

        let pageSize = Double(vm_kernel_page_size)
        // Matches macOS Activity Monitor "Memory Used" = App Memory (internal - purgeable) + Wired + Compressed
        let internalPages = Double(vmStat.internal_page_count)
        let purgeable = Double(vmStat.purgeable_count)
        let wired = Double(vmStat.wire_count)
        let compressed = Double(vmStat.compressor_page_count)
        let usedBytes = (max(0, internalPages - purgeable) + wired + compressed) * pageSize
        let usedGB = usedBytes / 1_073_741_824.0
        memUsedGB = usedGB
        memPercent = memTotalGB > 0 ? min(max(usedGB / memTotalGB, 0.0), 1.0) : 0.0
    }

    private func updateMemoryPressure() {
        var level: Int32 = 1
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 {
            if level >= 4 {
                memPressure = .critical
            } else if level >= 2 {
                memPressure = .warning
            } else {
                memPressure = .normal
            }
        } else {
            // Fallback if sysctl unavailable
            if memPercent >= 0.90 {
                memPressure = .critical
            } else if memPercent >= 0.78 {
                memPressure = .warning
            } else {
                memPressure = .normal
            }
        }
    }

    private func updateNetwork() {
        var ifaddr: UnsafeMutablePointer<ifaddrs>? = nil
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return }
        defer { freeifaddrs(ifaddr) }

        var totalIn: UInt64 = 0
        var totalOut: UInt64 = 0
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let addr = cursor {
            let flags = Int32(addr.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp && !isLoopback, let sa = addr.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_LINK),
               let data = addr.pointee.ifa_data {
                let ifData = data.assumingMemoryBound(to: if_data.self).pointee
                totalIn &+= UInt64(ifData.ifi_ibytes)
                totalOut &+= UInt64(ifData.ifi_obytes)
            }
            cursor = addr.pointee.ifa_next
        }

        let now = CFAbsoluteTimeGetCurrent()
        if prevNetTime > 0 && now > prevNetTime {
            let dt = now - prevNetTime
            let dIn = totalIn >= prevInBytes ? Double(totalIn - prevInBytes) : 0
            let dOut = totalOut >= prevOutBytes ? Double(totalOut - prevOutBytes) : 0
            netDownBytesPerSec = dIn / dt
            netUpBytesPerSec = dOut / dt
        }
        prevInBytes = totalIn
        prevOutBytes = totalOut
        prevNetTime = now
    }

    static func formatCompactSpeed(_ bytesPerSec: Double) -> String {
        if bytesPerSec >= 1_048_576 {
            return String(format: "%.1fM", bytesPerSec / 1_048_576.0)
        } else if bytesPerSec >= 1024 {
            return String(format: "%.0fK", bytesPerSec / 1024.0)
        } else {
            return String(format: "%.0fB", bytesPerSec)
        }
    }
}
