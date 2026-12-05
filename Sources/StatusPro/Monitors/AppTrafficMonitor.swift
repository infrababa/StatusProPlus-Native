import Foundation
import AppKit

struct AppTrafficEntry: Identifiable {
    var id: String { name }
    let name: String
    let rateIn: Double
    let rateOut: Double
    let totalBytesIn: UInt64
    let totalBytesOut: UInt64
    let icon: NSImage?

    var combinedRate: Double { rateIn + rateOut }
    var totalBytes: UInt64 { totalBytesIn &+ totalBytesOut }
}

struct NettopSampleRow: Sendable {
    let pid: Int32
    let name: String
    let bytesIn: UInt64
    let bytesOut: UInt64
}

@MainActor
final class AppTrafficMonitor: ObservableObject {
    @Published private(set) var liveApps: [AppTrafficEntry] = []
    @Published private(set) var cumulativeSnapshotApps: [AppTrafficEntry] = []

    private var previousByPID: [Int32: (name: String, bytesIn: UInt64, bytesOut: UInt64)] = [:]
    private var previousTime: Date?
    private var sessionByName: [String: (bytesIn: UInt64, bytesOut: UInt64)] = [:]
    private var timer: Timer?
    private var isPolling = false

    var onAppDeltas: ((_ deltas: [(app: String, bytesIn: UInt64, bytesOut: UInt64)]) -> Void)?

    func start() {
        guard timer == nil else { return }
        pollOnce()
        timer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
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
        let rows = Self.runNettopSync()
        processRows(rows, at: Date())
    }

    private func pollOnce() {
        guard !isPolling else { return }
        isPolling = true
        Task.detached(priority: .utility) { [weak self] in
            let rows = Self.runNettopSync()
            let now = Date()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isPolling = false
                self.processRows(rows, at: now)
            }
        }
    }

    private func processRows(_ rows: [NettopSampleRow], at now: Date) {
        let dt: Double
        if let prev = previousTime {
            dt = max(0.5, now.timeIntervalSince(prev))
        } else {
            dt = 5.0
        }

        var nextByPID: [Int32: (name: String, bytesIn: UInt64, bytesOut: UInt64)] = [:]
        var rateByName: [String: (inBytes: UInt64, outBytes: UInt64, samplePid: Int32)] = [:]
        var snapshotTotalsByName: [String: (inBytes: UInt64, outBytes: UInt64, samplePid: Int32)] = [:]
        var deltasToRecord: [(app: String, bytesIn: UInt64, bytesOut: UInt64)] = []

        for row in rows {
            nextByPID[row.pid] = (row.name, row.bytesIn, row.bytesOut)

            var snap = snapshotTotalsByName[row.name] ?? (0, 0, row.pid)
            snap.inBytes &+= row.bytesIn
            snap.outBytes &+= row.bytesOut
            snapshotTotalsByName[row.name] = snap

            // A new PID's first sighting counts as baseline only, not usage.
            if let prev = previousByPID[row.pid], prev.name == row.name {
                let dIn = row.bytesIn >= prev.bytesIn ? (row.bytesIn - prev.bytesIn) : 0
                let dOut = row.bytesOut >= prev.bytesOut ? (row.bytesOut - prev.bytesOut) : 0

                if dIn > 0 || dOut > 0 {
                    var agg = rateByName[row.name] ?? (0, 0, row.pid)
                    agg.inBytes &+= dIn
                    agg.outBytes &+= dOut
                    rateByName[row.name] = agg

                    var sess = sessionByName[row.name] ?? (0, 0)
                    sess.bytesIn &+= dIn
                    sess.bytesOut &+= dOut
                    sessionByName[row.name] = sess

                    deltasToRecord.append((row.name, dIn, dOut))
                } else if rateByName[row.name] == nil {
                    rateByName[row.name] = (0, 0, row.pid)
                }
            } else if rateByName[row.name] == nil {
                rateByName[row.name] = (0, 0, row.pid)
            }
        }

        if !deltasToRecord.isEmpty {
            // Merge same-name deltas before passing to store
            var merged: [String: (bytesIn: UInt64, bytesOut: UInt64)] = [:]
            for d in deltasToRecord {
                var cur = merged[d.app] ?? (0, 0)
                cur.bytesIn &+= d.bytesIn
                cur.bytesOut &+= d.bytesOut
                merged[d.app] = cur
            }
            onAppDeltas?(merged.map { ($0.key, $0.value.bytesIn, $0.value.bytesOut) })
        }

        // Build icon cache for visible PIDs
        var liveEntries: [AppTrafficEntry] = []
        for (name, agg) in rateByName {
            let sess = sessionByName[name] ?? (0, 0)
            let rateIn = Double(agg.inBytes) / dt
            let rateOut = Double(agg.outBytes) / dt
            if rateIn > 0 || rateOut > 0 || sess.bytesIn > 0 || sess.bytesOut > 0 {
                let icon = Self.iconForApp(name: name, pid: agg.samplePid)
                liveEntries.append(AppTrafficEntry(
                    name: name,
                    rateIn: rateIn,
                    rateOut: rateOut,
                    totalBytesIn: sess.bytesIn,
                    totalBytesOut: sess.bytesOut,
                    icon: icon
                ))
            }
        }
        liveEntries.sort {
            if $0.combinedRate != $1.combinedRate {
                return $0.combinedRate > $1.combinedRate
            }
            return $0.totalBytes > $1.totalBytes
        }

        var snapEntries: [AppTrafficEntry] = []
        for (name, agg) in snapshotTotalsByName where agg.inBytes > 0 || agg.outBytes > 0 {
            let icon = Self.iconForApp(name: name, pid: agg.samplePid)
            snapEntries.append(AppTrafficEntry(
                name: name,
                rateIn: 0,
                rateOut: 0,
                totalBytesIn: agg.inBytes,
                totalBytesOut: agg.outBytes,
                icon: icon
            ))
        }
        snapEntries.sort { $0.totalBytes > $1.totalBytes }

        liveApps = liveEntries
        cumulativeSnapshotApps = snapEntries
        previousByPID = nextByPID
        previousTime = now
    }

    static func iconForApp(name: String, pid: Int32? = nil) -> NSImage? {
        if let pid, let app = NSRunningApplication(processIdentifier: pid), let icon = app.icon {
            return icon
        }
        if let match = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == name }),
           let icon = match.icon {
            return icon
        }
        return nil
    }

    nonisolated private static func runNettopSync() -> [NettopSampleRow] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        proc.arguments = ["-P", "-L", "1", "-x", "-J", "bytes_in,bytes_out"]

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        let exitSemaphore = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in
            exitSemaphore.signal()
        }

        do {
            try proc.run()
        } catch {
            return []
        }

        // Read stdout on background thread while guarding with 4s timeout
        var outputData = Data()
        let readGroup = DispatchGroup()
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            outputData = pipe.fileHandleForReading.readDataToEndOfFile()
            readGroup.leave()
        }

        let waitResult = exitSemaphore.wait(timeout: .now() + 4.0)
        if waitResult == .timedOut {
            proc.terminate()
            _ = exitSemaphore.wait(timeout: .now() + 0.5)
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
            }
            return []
        }

        _ = readGroup.wait(timeout: .now() + 1.0)
        guard let output = String(data: outputData, encoding: .utf8) else { return [] }
        return parseNettopCSV(output)
    }

    nonisolated static func parseNettopCSV(_ output: String) -> [NettopSampleRow] {
        var results: [NettopSampleRow] = []
        let lines = output.split(whereSeparator: \.isNewline)
        for (index, rawLine) in lines.enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if index == 0 && line.hasPrefix(",") { continue }
            if line.contains("bytes_in") && line.contains("bytes_out") { continue }

            let cols = line.split(separator: ",", omittingEmptySubsequences: false)
            guard cols.count >= 3 else { continue }

            let procField = String(cols[0]).trimmingCharacters(in: .whitespaces)
            guard let dotIdx = procField.lastIndex(of: ".") else { continue }
            let name = String(procField[..<dotIdx])
            let pidStr = String(procField[procField.index(after: dotIdx)...])
            guard !name.isEmpty, let pid = Int32(pidStr) else { continue }

            let bytesIn = UInt64(cols[1].trimmingCharacters(in: .whitespaces)) ?? 0
            let bytesOut = UInt64(cols[2].trimmingCharacters(in: .whitespaces)) ?? 0

            results.append(NettopSampleRow(pid: pid, name: name, bytesIn: bytesIn, bytesOut: bytesOut))
        }
        return results
    }
}
