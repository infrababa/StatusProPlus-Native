import Foundation
import AppKit

struct ProcessResourceEntry: Identifiable {
    var id: String { name }
    let name: String
    let cpuPercent: Double
    let memoryBytes: UInt64
    let processCount: Int
    let icon: NSImage?
}

private struct RawProcessRow: Sendable {
    let pid: Int32
    let cpu: Double
    let rssKB: UInt64
    let name: String
}

@MainActor
final class ProcessMonitor: ObservableObject {
    @Published private(set) var topByCPU: [ProcessResourceEntry] = []
    @Published private(set) var topByMemory: [ProcessResourceEntry] = []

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
        applyRows(rows)
    }

    private func pollOnce() {
        guard !isPolling else { return }
        isPolling = true
        Task.detached(priority: .utility) { [weak self] in
            let rows = Self.runPSSync()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isPolling = false
                self.applyRows(rows)
            }
        }
    }

    private func applyRows(_ rows: [RawProcessRow]) {
        var grouped: [String: (cpu: Double, memBytes: UInt64, count: Int, samplePid: Int32)] = [:]
        for row in rows {
            var cur = grouped[row.name] ?? (0, 0, 0, row.pid)
            cur.cpu += row.cpu
            cur.memBytes &+= (row.rssKB &* 1024)
            cur.count += 1
            grouped[row.name] = cur
        }

        let entries: [ProcessResourceEntry] = grouped.map { name, agg in
            let icon = AppTrafficMonitor.iconForApp(name: name, pid: agg.samplePid)
            return ProcessResourceEntry(
                name: name,
                cpuPercent: agg.cpu,
                memoryBytes: agg.memBytes,
                processCount: agg.count,
                icon: icon
            )
        }

        topByCPU = Array(entries.sorted { $0.cpuPercent > $1.cpuPercent }.prefix(10))
        topByMemory = Array(entries.sorted { $0.memoryBytes > $1.memoryBytes }.prefix(10))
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
