import Foundation

enum Format {
    private static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .binary
        f.allowedUnits = [.useBytes, .useKB, .useMB, .useGB, .useTB]
        f.includesUnit = true
        f.isAdaptive = true
        return f
    }()

    static func bytes(_ value: UInt64) -> String {
        if value == 0 { return "0 B" }
        let clamped = min(value, UInt64(Int64.max))
        return byteFormatter.string(fromByteCount: Int64(clamped))
    }

    static func bytes(_ value: Double) -> String {
        if value <= 0 { return "0 B" }
        return bytes(UInt64(value))
    }

    static func rate(_ bytesPerSec: Double) -> String {
        if bytesPerSec <= 0 { return "0 B/s" }
        if bytesPerSec < 1024 {
            return String(format: "%.0f B/s", bytesPerSec)
        }
        return "\(bytes(bytesPerSec))/s"
    }

    static func compactRate(_ bytesPerSec: Double) -> String {
        if bytesPerSec < 1024 {
            return String(format: "%.0fB/s", max(0, bytesPerSec))
        }
        let kb = bytesPerSec / 1024.0
        if kb < 1024 {
            return String(format: "%.0fK/s", kb)
        }
        let mb = kb / 1024.0
        if mb < 1024 {
            return String(format: "%.1fM/s", mb)
        }
        let gb = mb / 1024.0
        return String(format: "%.2fG/s", gb)
    }

    static func packetsPerSec(_ pps: Double) -> String {
        if pps < 1000 {
            return String(format: "%.0f pkt/s", max(0, pps))
        }
        if pps < 1_000_000 {
            return String(format: "%.1fK pkt/s", pps / 1000.0)
        }
        return String(format: "%.2fM pkt/s", pps / 1_000_000.0)
    }

    static func count(_ value: UInt64) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    static func percent(_ value: Double?) -> String {
        guard let value else { return "n/a" }
        return String(format: "%.1f%%", value)
    }
}
