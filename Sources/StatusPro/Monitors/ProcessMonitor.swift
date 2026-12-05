import Foundation
import AppKit
import Darwin
import IOKit

struct ProcessResourceEntry: Identifiable {
    var id: String { name }
    let name: String
    let cpuPercent: Double
    let memoryBytes: UInt64
    let processCount: Int
    let icon: NSImage?
    var gpuPercent: Double = 0
    var diskReadPerSec: Double = 0
    var diskWritePerSec: Double = 0

    var diskTotalPerSec: Double { diskReadPerSec + diskWritePerSec }
}

private struct RawProcessRow: Sendable {
    let pid: Int32
    let cpu: Double
    let rssKB: UInt64
    let name: String
}

private struct GPUTimeSample: Sendable {
    let name: String
    let ns: UInt64
}

private struct DiskIOSample: Sendable {
    let read: UInt64
    let written: UInt64
}

@MainActor
final class ProcessMonitor: ObservableObject {
    @Published private(set) var topByCPU: [ProcessResourceEntry] = []
    @Published private(set) var topByMemory: [ProcessResourceEntry] = []
    @Published private(set) var topByGPU: [ProcessResourceEntry] = []
    @Published private(set) var topByDisk: [ProcessResourceEntry] = []

    private var prevGPU: [Int32: UInt64] = [:]
    private var prevDisk: [Int32: (read: UInt64, written: UInt64)] = [:]
    private var prevTime: Date?
    private var timer: Timer?
    private var isPolling = false

    func start() {
        guard timer == nil else { return }
        pollOnce()
        timer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollOnce()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func pollOnceSyncForSelfTest() {
        let rows = Self.runPSSync()
        let pids = rows.map(\.pid)
        let gpu = Self.readGPUTimesSync()
        let disk = Self.readDiskIOSync(pids: pids)
        applyRows(rows, gpu: gpu, disk: disk, at: Date())
    }

    private func pollOnce() {
        guard !isPolling else { return }
        isPolling = true
        Task.detached(priority: .utility) { [weak self] in
            let rows = Self.runPSSync()
            let pids = rows.map(\.pid)
            let gpu = Self.readGPUTimesSync()
            let disk = Self.readDiskIOSync(pids: pids)
            let now = Date()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isPolling = false
                self.applyRows(rows, gpu: gpu, disk: disk, at: now)
            }
        }
    }

    private func applyRows(
        _ rows: [RawProcessRow],
        gpu: [Int32: GPUTimeSample],
        disk: [Int32: DiskIOSample],
        at now: Date
    ) {
        let hasPrev = prevTime != nil
        let dt = prevTime.map { max(0.5, now.timeIntervalSince($0)) } ?? 3.0

        var grouped: [String: (cpu: Double, memBytes: UInt64, count: Int, samplePid: Int32, gpuPct: Double, diskRead: Double, diskWrite: Double)] = [:]
        var seenPids = Set<Int32>()

        for row in rows {
            seenPids.insert(row.pid)
            var cur = grouped[row.name] ?? (0, 0, 0, row.pid, 0, 0, 0)
            cur.cpu += row.cpu
            cur.memBytes &+= (row.rssKB &* 1024)
            cur.count += 1

            if hasPrev {
                if let gCur = gpu[row.pid], let gOld = prevGPU[row.pid], gCur.ns >= gOld {
                    let deltaNs = Double(gCur.ns - gOld)
                    cur.gpuPct += (deltaNs / (dt * 1_000_000_000.0)) * 100.0
                }
                if let dCur = disk[row.pid], let dOld = prevDisk[row.pid] {
                    let dRead = dCur.read >= dOld.read ? Double(dCur.read - dOld.read) : 0
                    let dWrite = dCur.written >= dOld.written ? Double(dCur.written - dOld.written) : 0
                    cur.diskRead += dRead / dt
                    cur.diskWrite += dWrite / dt
                }
            }

            grouped[row.name] = cur
        }

        // Include any GPU client PID not present in ps rows using IOKit creator name as fallback
        if hasPrev {
            for (pid, gCur) in gpu where !seenPids.contains(pid) {
                guard let gOld = prevGPU[pid], gCur.ns >= gOld else { continue }
                let deltaNs = Double(gCur.ns - gOld)
                let pct = (deltaNs / (dt * 1_000_000_000.0)) * 100.0
                guard pct > 0 else { continue }
                let fallbackName = gCur.name.isEmpty ? "pid \(pid)" : gCur.name
                var cur = grouped[fallbackName] ?? (0, 0, 0, pid, 0, 0, 0)
                cur.gpuPct += pct
                grouped[fallbackName] = cur
            }
        }

        let entries: [ProcessResourceEntry] = grouped.map { name, agg in
            let icon = AppTrafficMonitor.iconForApp(name: name, pid: agg.samplePid)
            return ProcessResourceEntry(
                name: name,
                cpuPercent: agg.cpu,
                memoryBytes: agg.memBytes,
                processCount: agg.count,
                icon: icon,
                gpuPercent: min(100.0, agg.gpuPct),
                diskReadPerSec: agg.diskRead,
                diskWritePerSec: agg.diskWrite
            )
        }

        topByCPU = Array(entries.sorted { $0.cpuPercent > $1.cpuPercent }.prefix(10))
        topByMemory = Array(entries.sorted { $0.memoryBytes > $1.memoryBytes }.prefix(10))
        topByGPU = Array(entries.filter { $0.gpuPercent > 0.05 }.sorted { $0.gpuPercent > $1.gpuPercent }.prefix(10))
        topByDisk = Array(entries.filter { $0.diskTotalPerSec > 0 }.sorted { $0.diskTotalPerSec > $1.diskTotalPerSec }.prefix(10))

        prevGPU = gpu.mapValues(\.ns)
        prevDisk = disk.mapValues { ($0.read, $0.written) }
        prevTime = now
    }

    nonisolated private static func readGPUTimesSync() -> [Int32: GPUTimeSample] {
        guard let matching = IOServiceMatching("IOAccelerator") else { return [:] }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return [:]
        }
        defer { IOObjectRelease(iterator) }

        var result: [Int32: GPUTimeSample] = [:]
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var childIter: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(service, kIOServicePlane, &childIter) == KERN_SUCCESS else {
                continue
            }
            defer { IOObjectRelease(childIter) }

            while case let child = IOIteratorNext(childIter), child != 0 {
                defer { IOObjectRelease(child) }
                var props: Unmanaged<CFMutableDictionary>?
                guard IORegistryEntryCreateCFProperties(child, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                      let dict = props?.takeRetainedValue() as? [String: Any] else {
                    continue
                }

                guard let creator = dict["IOUserClientCreator"] as? String,
                      let parsed = parseUserClientCreator(creator) else {
                    continue
                }

                var sumNs: UInt64 = 0
                if let appUsage = dict["AppUsage"] as? [[String: Any]] {
                    for entry in appUsage {
                        if let num = entry["accumulatedGPUTime"] as? NSNumber {
                            sumNs &+= num.uint64Value
                        }
                    }
                }

                if let existing = result[parsed.pid] {
                    result[parsed.pid] = GPUTimeSample(
                        name: existing.name.isEmpty ? parsed.name : existing.name,
                        ns: existing.ns &+ sumNs
                    )
                } else {
                    result[parsed.pid] = GPUTimeSample(name: parsed.name, ns: sumNs)
                }
            }
        }
        return result
    }

    nonisolated private static func parseUserClientCreator(_ creator: String) -> (pid: Int32, name: String)? {
        // Expected format: "pid 613, WindowServer"
        guard creator.hasPrefix("pid ") else { return nil }
        let rest = creator.dropFirst(4)
        guard let commaIdx = rest.firstIndex(of: ",") else { return nil }
        let pidStr = rest[..<commaIdx].trimmingCharacters(in: .whitespaces)
        guard let pid = Int32(pidStr) else { return nil }
        let name = rest[rest.index(after: commaIdx)...].trimmingCharacters(in: .whitespaces)
        return (pid, name)
    }

    nonisolated private static func readDiskIOSync(pids: [Int32]) -> [Int32: DiskIOSample] {
        var result: [Int32: DiskIOSample] = [:]
        result.reserveCapacity(pids.count)
        for pid in pids {
            var info = rusage_info_v2()
            let rc = withUnsafeMutablePointer(to: &info) { ptr in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
                }
            }
            if rc == 0 {
                result[pid] = DiskIOSample(read: info.ri_diskio_bytesread, written: info.ri_diskio_byteswritten)
            }
        }
        return result
    }

    nonisolated private static func runPSSync() -> [RawProcessRow] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-Aceo", "pid=,pcpu=,rss=,comm="]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return []
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard let output = String(data: data, encoding: .utf8) else { return [] }

        var rows: [RawProcessRow] = []
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            // Split on whitespace with max 3 splits so comm keeps spaces
            let parts = splitMaxThreeWhitespace(trimmed)
            guard parts.count == 4 else { continue }
            guard let pid = Int32(parts[0]),
                  let cpu = Double(parts[1]),
                  let rss = UInt64(parts[2]) else { continue }

            let comm = (parts[3] as NSString).lastPathComponent
            if !comm.isEmpty {
                rows.append(RawProcessRow(pid: pid, cpu: cpu, rssKB: rss, name: comm))
            }
        }
        return rows
    }

    nonisolated private static func splitMaxThreeWhitespace(_ str: String) -> [String] {
        var result: [String] = []
        var idx = str.startIndex
        while result.count < 3 && idx < str.endIndex {
            while idx < str.endIndex && str[idx].isWhitespace {
                idx = str.index(after: idx)
            }
            guard idx < str.endIndex else { break }
            var end = idx
            while end < str.endIndex && !str[end].isWhitespace {
                end = str.index(after: end)
            }
            result.append(String(str[idx..<end]))
            idx = end
        }
        while idx < str.endIndex && str[idx].isWhitespace {
            idx = str.index(after: idx)
        }
        if idx < str.endIndex {
            result.append(String(str[idx...]))
        }
        return result
    }
}
