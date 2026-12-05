import Foundation
import Darwin

struct InterfaceStats: Identifiable, Sendable {
    var id: String { name }
    let name: String
    let bytesIn: UInt64
    let bytesOut: UInt64
    let packetsIn: UInt64
    let packetsOut: UInt64
    var rateIn: Double = 0
    var rateOut: Double = 0
    var ppsIn: Double = 0
    var ppsOut: Double = 0
}

struct NetworkSample: Identifiable, Sendable {
    let id = UUID()
    let timestamp: Date
    let downRate: Double
    let upRate: Double
    let ppsIn: Double
    let ppsOut: Double
}

@MainActor
final class NetworkMonitor: ObservableObject {
    @Published private(set) var downRate: Double = 0
    @Published private(set) var upRate: Double = 0
    @Published private(set) var packetsInRate: Double = 0
    @Published private(set) var packetsOutRate: Double = 0
    @Published private(set) var sessionBytesIn: UInt64 = 0
    @Published private(set) var sessionBytesOut: UInt64 = 0
    @Published private(set) var sessionPacketsIn: UInt64 = 0
    @Published private(set) var sessionPacketsOut: UInt64 = 0
    @Published private(set) var interfaces: [InterfaceStats] = []
    @Published private(set) var history: [NetworkSample] = []
    @Published private(set) var primaryInterface: String = "en0"

    private var previousRaw: [String: InterfaceStats] = [:]
    private var previousTime: Date?
    private var timer: Timer?
    private var routeCheckCounter: Int = 0
    private var cachedDefaultRouteInterface: String?
    private var isFetchingRoute = false
    private let maxHistory = 120

    var onDelta: ((_ bytesIn: UInt64, _ bytesOut: UInt64, _ pktsIn: UInt64, _ pktsOut: UInt64) -> Void)?

    func start() {
        guard timer == nil else { return }
        sample()
        refreshDefaultRouteInterface()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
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
        if cachedDefaultRouteInterface == nil {
            cachedDefaultRouteInterface = Self.fetchDefaultRouteInterfaceSync()
            if let cachedDefaultRouteInterface {
                primaryInterface = cachedDefaultRouteInterface
            }
        }
    }

    func sample() {
        let now = Date()
        let current = Self.readInterfaceCounters()
        let dt: Double
        if let prev = previousTime {
            dt = max(0.1, now.timeIntervalSince(prev))
        } else {
            dt = 1.0
        }

        var totalDeltaIn: UInt64 = 0
        var totalDeltaOut: UInt64 = 0
        var totalDeltaPktsIn: UInt64 = 0
        var totalDeltaPktsOut: UInt64 = 0

        var updatedInterfaces: [InterfaceStats] = []
        var activeInterface: String?
        var maxInterfaceDelta: UInt64 = 0

        for (name, cur) in current {
            var entry = cur
            if let prev = previousRaw[name] {
                let dIn = cur.bytesIn >= prev.bytesIn ? (cur.bytesIn - prev.bytesIn) : 0
                let dOut = cur.bytesOut >= prev.bytesOut ? (cur.bytesOut - prev.bytesOut) : 0
                let dPktsIn = cur.packetsIn >= prev.packetsIn ? (cur.packetsIn - prev.packetsIn) : 0
                let dPktsOut = cur.packetsOut >= prev.packetsOut ? (cur.packetsOut - prev.packetsOut) : 0

                entry.rateIn = Double(dIn) / dt
                entry.rateOut = Double(dOut) / dt
                entry.ppsIn = Double(dPktsIn) / dt
                entry.ppsOut = Double(dPktsOut) / dt

                totalDeltaIn &+= dIn
                totalDeltaOut &+= dOut
                totalDeltaPktsIn &+= dPktsIn
                totalDeltaPktsOut &+= dPktsOut

                let combined = dIn &+ dOut
                if combined > maxInterfaceDelta {
                    maxInterfaceDelta = combined
                    activeInterface = name
                }
            }
            updatedInterfaces.append(entry)
        }

        updatedInterfaces.sort { lhs, rhs in
            let lRate = lhs.rateIn + lhs.rateOut
            let rRate = rhs.rateIn + rhs.rateOut
            if lRate != rRate { return lRate > rRate }
            return lhs.name < rhs.name
        }

        if previousTime != nil {
            downRate = Double(totalDeltaIn) / dt
            upRate = Double(totalDeltaOut) / dt
            packetsInRate = Double(totalDeltaPktsIn) / dt
            packetsOutRate = Double(totalDeltaPktsOut) / dt

            sessionBytesIn &+= totalDeltaIn
            sessionBytesOut &+= totalDeltaOut
            sessionPacketsIn &+= totalDeltaPktsIn
            sessionPacketsOut &+= totalDeltaPktsOut

            history.append(NetworkSample(
                timestamp: now,
                downRate: downRate,
                upRate: upRate,
                ppsIn: packetsInRate,
                ppsOut: packetsOutRate
            ))
            if history.count > maxHistory {
                history.removeFirst(history.count - maxHistory)
            }

            if totalDeltaIn > 0 || totalDeltaOut > 0 || totalDeltaPktsIn > 0 || totalDeltaPktsOut > 0 {
                onDelta?(totalDeltaIn, totalDeltaOut, totalDeltaPktsIn, totalDeltaPktsOut)
            }
        }

        routeCheckCounter += 1
        if routeCheckCounter >= 10 {
            routeCheckCounter = 0
            refreshDefaultRouteInterface()
        }

        if let routeIf = cachedDefaultRouteInterface, current[routeIf] != nil {
            primaryInterface = routeIf
        } else if let activeInterface {
            primaryInterface = activeInterface
        } else if let first = updatedInterfaces.first?.name {
            primaryInterface = first
        }

        interfaces = updatedInterfaces
        previousRaw = current
        previousTime = now
    }

    private func refreshDefaultRouteInterface() {
        guard !isFetchingRoute else { return }
        isFetchingRoute = true
        Task.detached(priority: .utility) { [weak self] in
            let iface = Self.fetchDefaultRouteInterfaceSync()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isFetchingRoute = false
                if let iface {
                    self.cachedDefaultRouteInterface = iface
                }
            }
        }
    }

    nonisolated private static func fetchDefaultRouteInterfaceSync() -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/sbin/route")
        proc.arguments = ["-n", "get", "default"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard let output = String(data: data, encoding: .utf8) else { return nil }
        for line in output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("interface:") {
                let value = trimmed.dropFirst("interface:".count).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty {
                    return value
                }
            }
        }
        return nil
    }

    nonisolated private static func shouldSkipInterface(_ name: String) -> Bool {
        let prefixes = ["lo", "utun", "awdl", "llw", "bridge", "anpi", "gif", "stf", "ap"]
        return prefixes.contains { name.hasPrefix($0) }
    }

    nonisolated private static func readInterfaceCounters() -> [String: InterfaceStats] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len: size_t = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &len, nil, 0) == 0, len > 0 else {
            return [:]
        }

        var buffer = [UInt8](repeating: 0, count: len)
        let rc = buffer.withUnsafeMutableBytes { ptr -> Int32 in
            sysctl(&mib, UInt32(mib.count), ptr.baseAddress, &len, nil, 0)
        }
        guard rc == 0 else { return [:] }

        var results: [String: InterfaceStats] = [:]
        buffer.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= len {
                let hdrPtr = base.advanced(by: offset).assumingMemoryBound(to: if_msghdr.self)
                let msgLen = Int(hdrPtr.pointee.ifm_msglen)
                if msgLen <= 0 || offset + msgLen > len {
                    break
                }
                if Int32(hdrPtr.pointee.ifm_type) == RTM_IFINFO2,
                   offset + MemoryLayout<if_msghdr2>.size <= len {
                    let msg2 = base.advanced(by: offset).assumingMemoryBound(to: if_msghdr2.self).pointee
                    var nameBuf = [CChar](repeating: 0, count: Int(IF_NAMESIZE) + 1)
                    if if_indextoname(UInt32(msg2.ifm_index), &nameBuf) != nil {
                        let name = String(cString: nameBuf)
                        if !name.isEmpty && !shouldSkipInterface(name) {
                            let data = msg2.ifm_data
                            results[name] = InterfaceStats(
                                name: name,
                                bytesIn: data.ifi_ibytes,
                                bytesOut: data.ifi_obytes,
                                packetsIn: data.ifi_ipackets,
                                packetsOut: data.ifi_opackets
                            )
                        }
                    }
                }
                offset += msgLen
            }
        }
        return results
    }
}
