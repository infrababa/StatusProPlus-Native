import Foundation
import Darwin
import IOKit

struct SystemSample: Identifiable, Sendable {
    let id = UUID()
    let timestamp: Date
    let cpuPercent: Double
    let ramPercent: Double
    let gpuPercent: Double?
}

@MainActor
final class SystemMonitor: ObservableObject {
    @Published private(set) var cpuTotal: Double = 0
    @Published private(set) var cpuPerCore: [Double] = []
    @Published private(set) var ramUsedBytes: UInt64 = 0
    @Published private(set) var ramTotalBytes: UInt64 = ProcessInfo.processInfo.physicalMemory
    @Published private(set) var ramActiveBytes: UInt64 = 0
    @Published private(set) var ramWiredBytes: UInt64 = 0
    @Published private(set) var ramCompressedBytes: UInt64 = 0
    @Published private(set) var swapUsedBytes: UInt64 = 0
    @Published private(set) var swapTotalBytes: UInt64 = 0
    @Published private(set) var gpuPercent: Double? = nil
    @Published private(set) var diskVolumeName: String = "Macintosh HD"
    @Published private(set) var diskTotalBytes: UInt64 = 0
    @Published private(set) var diskUsedBytes: UInt64 = 0
    @Published private(set) var history: [SystemSample] = []

    var ramPercent: Double {
        guard ramTotalBytes > 0 else { return 0 }
        return (Double(ramUsedBytes) / Double(ramTotalBytes)) * 100.0
    }

    var diskPercent: Double {
        guard diskTotalBytes > 0 else { return 0 }
        return (Double(diskUsedBytes) / Double(diskTotalBytes)) * 100.0
    }

    private var prevCpuTicks: [[UInt32]]?
    private var timer: Timer?
    private let maxHistory = 120

    func start() {
        guard timer == nil else { return }
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.sample()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func sampleOnceSync() {
        sample()
    }

    func sample() {
        let now = Date()

        // 1. CPU
        if let ticks = Self.readCPUTicks() {
            if let prev = prevCpuTicks, prev.count == ticks.count {
                var coreUsages: [Double] = []
                var sumUsed: Double = 0
                var sumTotal: Double = 0

                for i in 0..<ticks.count {
                    let cur = ticks[i]
                    let old = prev[i]
                    let dUser = Double(cur[0] &- old[0])
                    let dSys = Double(cur[1] &- old[1])
                    let dIdle = Double(cur[2] &- old[2])
                    let dNice = Double(cur[3] &- old[3])
                    let total = dUser + dSys + dIdle + dNice
                    let used = dUser + dSys + dNice
                    sumUsed += used
                    sumTotal += total
                    let pct = total > 0 ? min(100, max(0, (used / total) * 100.0)) : 0
                    coreUsages.append(pct)
                }

                cpuPerCore = coreUsages
                cpuTotal = sumTotal > 0 ? min(100, max(0, (sumUsed / sumTotal) * 100.0)) : 0
            } else {
                cpuPerCore = Array(repeating: 0, count: ticks.count)
            }
            prevCpuTicks = ticks
        }

        // 2. RAM & Swap
        let mem = Self.readMemoryStats()
        ramUsedBytes = mem.used
        ramActiveBytes = mem.active
        ramWiredBytes = mem.wired
        ramCompressedBytes = mem.compressed
        ramTotalBytes = ProcessInfo.processInfo.physicalMemory

        let swap = Self.readSwapUsage()
        swapUsedBytes = swap.used
        swapTotalBytes = swap.total

        // 3. GPU
        gpuPercent = Self.readGPUUtilization()

        // 4. Storage
        if let disk = Self.readDiskCapacity() {
            diskVolumeName = disk.name
            diskTotalBytes = disk.total
            diskUsedBytes = disk.used
        }

        history.append(SystemSample(
            timestamp: now,
            cpuPercent: cpuTotal,
            ramPercent: ramPercent,
            gpuPercent: gpuPercent
        ))
        if history.count > maxHistory {
            history.removeFirst(history.count - maxHistory)
        }
    }

    nonisolated private static func readCPUTicks() -> [[UInt32]]? {
        var cpuCount: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCpuInfo: mach_msg_type_number_t = 0

        let kr = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &cpuCount,
            &cpuInfo,
            &numCpuInfo
        )
        guard kr == KERN_SUCCESS, let info = cpuInfo else {
            return nil
        }

        defer {
            let size = vm_size_t(numCpuInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }

        var result: [[UInt32]] = []
        result.reserveCapacity(Int(cpuCount))
        let stateCount = Int(CPU_STATE_MAX)
        for i in 0..<Int(cpuCount) {
            let base = i * stateCount
            let user = UInt32(bitPattern: info[base + Int(CPU_STATE_USER)])
            let system = UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)])
            let idle = UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)])
            let nice = UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])
            result.append([user, system, idle, nice])
        }
        return result
    }

    nonisolated private static func readMemoryStats() -> (used: UInt64, active: UInt64, wired: UInt64, compressed: UInt64) {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else {
            return (0, 0, 0, 0)
        }
        let pageSize = UInt64(vm_kernel_page_size)
        let active = UInt64(stats.active_count) * pageSize
        let wired = UInt64(stats.wire_count) * pageSize
        let compressed = UInt64(stats.compressor_page_count) * pageSize
        let used = active + wired + compressed
        return (used, active, wired, compressed)
    }

    nonisolated private static func readSwapUsage() -> (used: UInt64, total: UInt64) {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        let rc = sysctlbyname("vm.swapusage", &swap, &size, nil, 0)
        guard rc == 0 else { return (0, 0) }
        return (UInt64(swap.xsu_used), UInt64(swap.xsu_total))
    }

    nonisolated private static func readGPUUtilization() -> Double? {
        guard let matching = IOServiceMatching("IOAccelerator") else { return nil }
        var iterator: io_iterator_t = 0
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard kr == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        var maxUtil: Double?
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var props: Unmanaged<CFMutableDictionary>?
            let res = IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0)
            guard res == KERN_SUCCESS, let dict = props?.takeRetainedValue() as? [String: Any] else {
                continue
            }
            if let perfStats = dict["PerformanceStatistics"] as? [String: Any] {
                if let util = perfStats["Device Utilization %"] as? NSNumber {
                    let val = util.doubleValue
                    if let cur = maxUtil {
                        maxUtil = max(cur, val)
                    } else {
                        maxUtil = val
                    }
                }
            }
        }
        return maxUtil
    }

    nonisolated private static func readDiskCapacity() -> (name: String, total: UInt64, used: UInt64)? {
        let root = URL(fileURLWithPath: "/")
        let keys: Set<URLResourceKey> = [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey
        ]
        guard let values = try? root.resourceValues(forKeys: keys),
              let totalInt = values.volumeTotalCapacity,
              totalInt > 0 else {
            return nil
        }
        let total = UInt64(totalInt)
        let availInt64 = max(0, values.volumeAvailableCapacityForImportantUsage ?? 0)
        let avail = UInt64(availInt64)
        let used = total >= avail ? (total - avail) : 0
        let name = values.volumeName ?? "Macintosh HD"
        return (name, total, used)
    }
}
