import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

enum UsagePeriod: String, CaseIterable, Identifiable {
    case oneHour = "1h"
    case twentyFourHours = "24h"
    case sevenDays = "7d"
    case thirtyDays = "30d"
    case all = "All"

    var id: String { rawValue }

    var sinceDate: Date? {
        let now = Date()
        switch self {
        case .oneHour: return now.addingTimeInterval(-3600)
        case .twentyFourHours: return now.addingTimeInterval(-86400)
        case .sevenDays: return now.addingTimeInterval(-7 * 86400)
        case .thirtyDays: return now.addingTimeInterval(-30 * 86400)
        case .all: return nil
        }
    }

    var chartBucketSeconds: Int64 {
        switch self {
        case .oneHour: return 300        // 5 min
        case .twentyFourHours: return 3600 // hourly
        case .sevenDays: return 86400    // daily
        case .thirtyDays: return 86400   // daily
        case .all: return 86400          // daily
        }
    }
}

struct UsageTotals: Sendable {
    let bytesIn: UInt64
    let bytesOut: UInt64
    let packetsIn: UInt64
    let packetsOut: UInt64

    var totalBytes: UInt64 { bytesIn &+ bytesOut }
    static let zero = UsageTotals(bytesIn: 0, bytesOut: 0, packetsIn: 0, packetsOut: 0)
}

struct NetworkUsageRow: Identifiable, Sendable {
    var id: String { network }
    let network: String
    let bytesIn: UInt64
    let bytesOut: UInt64
    let packetsIn: UInt64
    let packetsOut: UInt64

    var totalBytes: UInt64 { bytesIn &+ bytesOut }
}

struct UsageSeriesPoint: Identifiable, Sendable {
    var id: Date { timestamp }
    let timestamp: Date
    let bytesIn: UInt64
    let bytesOut: UInt64
}

struct AppUsageRecord: Identifiable, Sendable {
    var id: String { app }
    let app: String
    let bytesIn: UInt64
    let bytesOut: UInt64
    var totalBytes: UInt64 { bytesIn &+ bytesOut }
}

struct NetKey: Hashable, Sendable {
    let bucket: Int64
    let network: String
}

struct NetDelta: Sendable {
    var bytesIn: UInt64 = 0
    var bytesOut: UInt64 = 0
    var packetsIn: UInt64 = 0
    var packetsOut: UInt64 = 0
}

struct AppKey: Hashable, Sendable {
    let bucket: Int64
    let app: String
}

struct AppDelta: Sendable {
    var bytesIn: UInt64 = 0
    var bytesOut: UInt64 = 0
}

private final class SQLiteDatabase: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.statuspro.usagestore")
    private var db: OpaquePointer?
    private let dbURL: URL

    init(dbURL: URL) {
        self.dbURL = dbURL
        queue.sync {
            self.openAndPrepareDB()
            self.pruneOldMinuteRows()
        }
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    func asyncWrite(netBatch: [NetKey: NetDelta], appBatch: [AppKey: AppDelta], completion: @escaping @Sendable (UsageTotals) -> Void) {
        let startOfDay = Calendar.current.startOfDay(for: Date())
        queue.async { [self] in
            if !netBatch.isEmpty || !appBatch.isEmpty {
                self.writeBatches(netBatch: netBatch, appBatch: appBatch)
            }
            let today = self.queryTotalsSync(since: startOfDay)
            completion(today)
        }
    }

    func syncWrite(netBatch: [NetKey: NetDelta], appBatch: [AppKey: AppDelta]) {
        queue.sync {
            if !netBatch.isEmpty || !appBatch.isEmpty {
                self.writeBatches(netBatch: netBatch, appBatch: appBatch)
            }
        }
    }

    func asyncQueryTotals(since: Date?, completion: @escaping @Sendable (UsageTotals) -> Void) {
        queue.async { [self] in
            completion(self.queryTotalsSync(since: since))
        }
    }

    func asyncQueryTotalsByNetwork(since: Date?, completion: @escaping @Sendable ([NetworkUsageRow]) -> Void) {
        queue.async { [self] in
            completion(self.queryTotalsByNetworkSync(since: since))
        }
    }

    func asyncQuerySeries(since: Date?, bucketSeconds: Int64, completion: @escaping @Sendable ([UsageSeriesPoint]) -> Void) {
        queue.async { [self] in
            completion(self.querySeriesSync(since: since, bucketSeconds: bucketSeconds))
        }
    }

    func asyncQueryTopApps(since: Date?, limit: Int, completion: @escaping @Sendable ([AppUsageRecord]) -> Void) {
        queue.async { [self] in
            completion(self.queryTopAppsSync(since: since, limit: limit))
        }
    }

    private func openAndPrepareDB() {
        var handle: OpaquePointer?
        if sqlite3_open(dbURL.path, &handle) != SQLITE_OK {
            if let handle { sqlite3_close(handle) }
            return
        }
        db = handle
        sqlite3_exec(db, "PRAGMA journal_mode=WAL;", nil, nil, nil)
        sqlite3_exec(db, "PRAGMA synchronous=NORMAL;", nil, nil, nil)

        let createNet = """
        CREATE TABLE IF NOT EXISTS net_usage (
            bucket INTEGER NOT NULL,
            network TEXT NOT NULL,
            bytes_in INTEGER NOT NULL,
            bytes_out INTEGER NOT NULL,
            pkts_in INTEGER NOT NULL,
            pkts_out INTEGER NOT NULL,
            PRIMARY KEY (bucket, network)
        );
        """
        let createApp = """
        CREATE TABLE IF NOT EXISTS app_usage (
            bucket INTEGER NOT NULL,
            app TEXT NOT NULL,
            bytes_in INTEGER NOT NULL,
            bytes_out INTEGER NOT NULL,
            PRIMARY KEY (bucket, app)
        );
        """
        sqlite3_exec(db, createNet, nil, nil, nil)
        sqlite3_exec(db, createApp, nil, nil, nil)
        sqlite3_exec(db, "CREATE INDEX IF NOT EXISTS idx_net_bucket ON net_usage(bucket);", nil, nil, nil)
        sqlite3_exec(db, "CREATE INDEX IF NOT EXISTS idx_app_bucket ON app_usage(bucket);", nil, nil, nil)
    }

    private func pruneOldMinuteRows() {
        guard let db else { return }
        let cutoff = Int64(Date().timeIntervalSince1970) - (90 * 86400)
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "DELETE FROM net_usage WHERE bucket < ?;", -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_int64(stmt, 1, cutoff)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }

    private func writeBatches(netBatch: [NetKey: NetDelta], appBatch: [AppKey: AppDelta]) {
        guard let db else { return }
        sqlite3_exec(db, "BEGIN IMMEDIATE TRANSACTION;", nil, nil, nil)

        if !netBatch.isEmpty {
            let sql = """
            INSERT INTO net_usage (bucket, network, bytes_in, bytes_out, pkts_in, pkts_out)
            VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(bucket, network) DO UPDATE SET
                bytes_in = bytes_in + excluded.bytes_in,
                bytes_out = bytes_out + excluded.bytes_out,
                pkts_in = pkts_in + excluded.pkts_in,
                pkts_out = pkts_out + excluded.pkts_out;
            """
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                for (key, delta) in netBatch {
                    sqlite3_reset(stmt)
                    sqlite3_clear_bindings(stmt)
                    sqlite3_bind_int64(stmt, 1, key.bucket)
                    sqlite3_bind_text(stmt, 2, key.network, -1, SQLITE_TRANSIENT)
                    sqlite3_bind_int64(stmt, 3, Int64(bitPattern: delta.bytesIn))
                    sqlite3_bind_int64(stmt, 4, Int64(bitPattern: delta.bytesOut))
                    sqlite3_bind_int64(stmt, 5, Int64(bitPattern: delta.packetsIn))
                    sqlite3_bind_int64(stmt, 6, Int64(bitPattern: delta.packetsOut))
                    sqlite3_step(stmt)
                }
            }
            sqlite3_finalize(stmt)
        }

        if !appBatch.isEmpty {
            let sql = """
            INSERT INTO app_usage (bucket, app, bytes_in, bytes_out)
            VALUES (?, ?, ?, ?)
            ON CONFLICT(bucket, app) DO UPDATE SET
                bytes_in = bytes_in + excluded.bytes_in,
                bytes_out = bytes_out + excluded.bytes_out;
            """
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                for (key, delta) in appBatch {
                    sqlite3_reset(stmt)
                    sqlite3_clear_bindings(stmt)
                    sqlite3_bind_int64(stmt, 1, key.bucket)
                    sqlite3_bind_text(stmt, 2, key.app, -1, SQLITE_TRANSIENT)
                    sqlite3_bind_int64(stmt, 3, Int64(bitPattern: delta.bytesIn))
                    sqlite3_bind_int64(stmt, 4, Int64(bitPattern: delta.bytesOut))
                    sqlite3_step(stmt)
                }
            }
            sqlite3_finalize(stmt)
        }

        sqlite3_exec(db, "COMMIT;", nil, nil, nil)
    }

    private func queryTotalsSync(since: Date?) -> UsageTotals {
        guard let db else { return .zero }
        let sql: String
        if since != nil {
            sql = "SELECT COALESCE(SUM(bytes_in),0), COALESCE(SUM(bytes_out),0), COALESCE(SUM(pkts_in),0), COALESCE(SUM(pkts_out),0) FROM net_usage WHERE bucket >= ?;"
        } else {
            sql = "SELECT COALESCE(SUM(bytes_in),0), COALESCE(SUM(bytes_out),0), COALESCE(SUM(pkts_in),0), COALESCE(SUM(pkts_out),0) FROM net_usage;"
        }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return .zero }
        if let since {
            sqlite3_bind_int64(stmt, 1, Int64(since.timeIntervalSince1970))
        }
        if sqlite3_step(stmt) == SQLITE_ROW {
            return UsageTotals(
                bytesIn: UInt64(max(0, sqlite3_column_int64(stmt, 0))),
                bytesOut: UInt64(max(0, sqlite3_column_int64(stmt, 1))),
                packetsIn: UInt64(max(0, sqlite3_column_int64(stmt, 2))),
                packetsOut: UInt64(max(0, sqlite3_column_int64(stmt, 3)))
            )
        }
        return .zero
    }

    private func queryTotalsByNetworkSync(since: Date?) -> [NetworkUsageRow] {
        guard let db else { return [] }
        let sql: String
        if since != nil {
            sql = """
            SELECT network, COALESCE(SUM(bytes_in),0), COALESCE(SUM(bytes_out),0), COALESCE(SUM(pkts_in),0), COALESCE(SUM(pkts_out),0)
            FROM net_usage
            WHERE bucket >= ?
            GROUP BY network
            ORDER BY (SUM(bytes_in) + SUM(bytes_out)) DESC;
            """
        } else {
            sql = """
            SELECT network, COALESCE(SUM(bytes_in),0), COALESCE(SUM(bytes_out),0), COALESCE(SUM(pkts_in),0), COALESCE(SUM(pkts_out),0)
            FROM net_usage
            GROUP BY network
            ORDER BY (SUM(bytes_in) + SUM(bytes_out)) DESC;
            """
        }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        if let since {
            sqlite3_bind_int64(stmt, 1, Int64(since.timeIntervalSince1970))
        }
        var rows: [NetworkUsageRow] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let name = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? "Unknown"
            rows.append(NetworkUsageRow(
                network: name,
                bytesIn: UInt64(max(0, sqlite3_column_int64(stmt, 1))),
                bytesOut: UInt64(max(0, sqlite3_column_int64(stmt, 2))),
                packetsIn: UInt64(max(0, sqlite3_column_int64(stmt, 3))),
                packetsOut: UInt64(max(0, sqlite3_column_int64(stmt, 4)))
            ))
        }
        return rows
    }

    private func querySeriesSync(since: Date?, bucketSeconds: Int64) -> [UsageSeriesPoint] {
        guard let db else { return [] }
        let bSec = max(60, bucketSeconds)
        let sql: String
        if since != nil {
            sql = """
            SELECT (bucket / ?) * ? AS grp, COALESCE(SUM(bytes_in),0), COALESCE(SUM(bytes_out),0)
            FROM net_usage
            WHERE bucket >= ?
            GROUP BY grp
            ORDER BY grp ASC;
            """
        } else {
            sql = """
            SELECT (bucket / ?) * ? AS grp, COALESCE(SUM(bytes_in),0), COALESCE(SUM(bytes_out),0)
            FROM net_usage
            GROUP BY grp
            ORDER BY grp ASC;
            """
        }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        sqlite3_bind_int64(stmt, 1, bSec)
        sqlite3_bind_int64(stmt, 2, bSec)
        if let since {
            sqlite3_bind_int64(stmt, 3, Int64(since.timeIntervalSince1970))
        }
        var points: [UsageSeriesPoint] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let ts = sqlite3_column_int64(stmt, 0)
            points.append(UsageSeriesPoint(
                timestamp: Date(timeIntervalSince1970: TimeInterval(ts)),
                bytesIn: UInt64(max(0, sqlite3_column_int64(stmt, 1))),
                bytesOut: UInt64(max(0, sqlite3_column_int64(stmt, 2)))
            ))
        }
        return points
    }

    private func queryTopAppsSync(since: Date?, limit: Int) -> [AppUsageRecord] {
        guard let db else { return [] }
        let sql: String
        if since != nil {
            sql = """
            SELECT app, COALESCE(SUM(bytes_in),0), COALESCE(SUM(bytes_out),0)
            FROM app_usage
            WHERE bucket >= ?
            GROUP BY app
            ORDER BY (SUM(bytes_in) + SUM(bytes_out)) DESC
            LIMIT ?;
            """
        } else {
            sql = """
            SELECT app, COALESCE(SUM(bytes_in),0), COALESCE(SUM(bytes_out),0)
            FROM app_usage
            GROUP BY app
            ORDER BY (SUM(bytes_in) + SUM(bytes_out)) DESC
            LIMIT ?;
            """
        }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        if let since {
            sqlite3_bind_int64(stmt, 1, Int64(since.timeIntervalSince1970))
            sqlite3_bind_int64(stmt, 2, Int64(limit))
        } else {
            sqlite3_bind_int64(stmt, 1, Int64(limit))
        }
        var rows: [AppUsageRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let name = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? "Unknown"
            rows.append(AppUsageRecord(
                app: name,
                bytesIn: UInt64(max(0, sqlite3_column_int64(stmt, 1))),
                bytesOut: UInt64(max(0, sqlite3_column_int64(stmt, 2)))
            ))
        }
        return rows
    }
}

@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var todayTotals: UsageTotals = .zero
    @Published private(set) var lastFlushDate: Date?

    private var pendingNet: [NetKey: NetDelta] = [:]
    private var pendingApps: [AppKey: AppDelta] = [:]
    private var flushTimer: Timer?
    private let database: SQLiteDatabase

    init() {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("StatusPro", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dbURL = dir.appendingPathComponent("usage.sqlite")
        self.database = SQLiteDatabase(dbURL: dbURL)
        refreshTodayTotals()
    }

    func start() {
        guard flushTimer == nil else { return }
        flushTimer = Timer.scheduledTimer(withTimeInterval: 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.flush()
            }
        }
    }

    func stop() {
        flushTimer?.invalidate()
        flushTimer = nil
        flushSync()
    }

    func recordNetworkDelta(network: String, bytesIn: UInt64, bytesOut: UInt64, packetsIn: UInt64, packetsOut: UInt64, at date: Date = Date()) {
        guard bytesIn > 0 || bytesOut > 0 || packetsIn > 0 || packetsOut > 0 else { return }
        let bucket = (Int64(date.timeIntervalSince1970) / 60) * 60
        let key = NetKey(bucket: bucket, network: network.isEmpty ? "Unknown" : network)
        var delta = pendingNet[key] ?? NetDelta()
        delta.bytesIn &+= bytesIn
        delta.bytesOut &+= bytesOut
        delta.packetsIn &+= packetsIn
        delta.packetsOut &+= packetsOut
        pendingNet[key] = delta

        todayTotals = UsageTotals(
            bytesIn: todayTotals.bytesIn &+ bytesIn,
            bytesOut: todayTotals.bytesOut &+ bytesOut,
            packetsIn: todayTotals.packetsIn &+ packetsIn,
            packetsOut: todayTotals.packetsOut &+ packetsOut
        )
    }

    func recordAppDelta(app: String, bytesIn: UInt64, bytesOut: UInt64, at date: Date = Date()) {
        guard !app.isEmpty, (bytesIn > 0 || bytesOut > 0) else { return }
        let bucket = (Int64(date.timeIntervalSince1970) / 3600) * 3600
        let key = AppKey(bucket: bucket, app: app)
        var delta = pendingApps[key] ?? AppDelta()
        delta.bytesIn &+= bytesIn
        delta.bytesOut &+= bytesOut
        pendingApps[key] = delta
    }

    func flush() {
        let netBatch = pendingNet
        let appBatch = pendingApps
        pendingNet.removeAll()
        pendingApps.removeAll()

        guard !netBatch.isEmpty || !appBatch.isEmpty else {
            refreshTodayTotals()
            return
        }

        database.asyncWrite(netBatch: netBatch, appBatch: appBatch) { [weak self] today in
            DispatchQueue.main.async { [weak self] in
                self?.todayTotals = today
                self?.lastFlushDate = Date()
            }
        }
    }

    func flushSync() {
        let netBatch = pendingNet
        let appBatch = pendingApps
        pendingNet.removeAll()
        pendingApps.removeAll()

        database.syncWrite(netBatch: netBatch, appBatch: appBatch)
        refreshTodayTotals()
    }

    func refreshTodayTotals() {
        let startOfDay = Calendar.current.startOfDay(for: Date())
        let pending = pendingTotals(since: startOfDay)
        database.asyncQueryTotals(since: startOfDay) { [weak self] stored in
            let combined = UsageTotals(
                bytesIn: stored.bytesIn &+ pending.bytesIn,
                bytesOut: stored.bytesOut &+ pending.bytesOut,
                packetsIn: stored.packetsIn &+ pending.packetsIn,
                packetsOut: stored.packetsOut &+ pending.packetsOut
            )
            DispatchQueue.main.async { [weak self] in
                self?.todayTotals = combined
            }
        }
    }

    func totals(since: Date?) async -> UsageTotals {
        flushSync()
        return await withCheckedContinuation { continuation in
            database.asyncQueryTotals(since: since) { res in
                continuation.resume(returning: res)
            }
        }
    }

    func totalsByNetwork(since: Date?) async -> [NetworkUsageRow] {
        flushSync()
        return await withCheckedContinuation { continuation in
            database.asyncQueryTotalsByNetwork(since: since) { res in
                continuation.resume(returning: res)
            }
        }
    }

    func series(since: Date?, bucketSeconds: Int64) async -> [UsageSeriesPoint] {
        flushSync()
        return await withCheckedContinuation { continuation in
            database.asyncQuerySeries(since: since, bucketSeconds: bucketSeconds) { res in
                continuation.resume(returning: res)
            }
        }
    }

    func topApps(since: Date?, limit: Int) async -> [AppUsageRecord] {
        flushSync()
        return await withCheckedContinuation { continuation in
            database.asyncQueryTopApps(since: since, limit: limit) { res in
                continuation.resume(returning: res)
            }
        }
    }

    private func pendingTotals(since: Date?) -> UsageTotals {
        let cutoff = since.map { Int64($0.timeIntervalSince1970) } ?? 0
        var bIn: UInt64 = 0
        var bOut: UInt64 = 0
        var pIn: UInt64 = 0
        var pOut: UInt64 = 0
        for (key, delta) in pendingNet where key.bucket >= cutoff {
            bIn &+= delta.bytesIn
            bOut &+= delta.bytesOut
            pIn &+= delta.packetsIn
            pOut &+= delta.packetsOut
        }
        return UsageTotals(bytesIn: bIn, bytesOut: bOut, packetsIn: pIn, packetsOut: pOut)
    }
}
