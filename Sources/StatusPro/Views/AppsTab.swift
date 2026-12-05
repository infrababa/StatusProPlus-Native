import SwiftUI
import AppKit

struct AppsTab: View {
    enum Mode: String, CaseIterable, Identifiable {
        case data = "Data"
        case cpu = "CPU"
        case memory = "Memory"
        var id: String { rawValue }
    }

    enum DataPeriod: String, CaseIterable, Identifiable {
        case live = "Live"
        case twentyFourHours = "24h"
        case sevenDays = "7d"
        case thirtyDays = "30d"
        var id: String { rawValue }

        var storePeriod: UsagePeriod? {
            switch self {
            case .live: return nil
            case .twentyFourHours: return .twentyFourHours
            case .sevenDays: return .sevenDays
            case .thirtyDays: return .thirtyDays
            }
        }
    }

    @ObservedObject var appTraffic: AppTrafficMonitor
    @ObservedObject var processes: ProcessMonitor
    @ObservedObject var store: UsageStore

    @State private var mode: Mode = .data
    @State private var dataPeriod: DataPeriod = .live
    @State private var storedApps: [AppUsageRecord] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Category", selection: $mode) {
                    ForEach(Mode.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 260)

                if mode == .data {
                    Spacer()
                    Picker("Period", selection: $dataPeriod) {
                        ForEach(DataPeriod.allCases) { p in
                            Text(p.rawValue).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 240)
                } else {
                    Spacer()
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)

            ScrollView {
                VStack(spacing: 8) {
                    switch mode {
                    case .data:
                        if dataPeriod == .live {
                            liveDataList
                        } else {
                            storedDataList
                        }
                    case .cpu:
                        cpuList
                    case .memory:
                        memoryList
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
        .task(id: "\(mode.rawValue)-\(dataPeriod.rawValue)") {
            if mode == .data, let p = dataPeriod.storePeriod {
                storedApps = await store.topApps(since: p.sinceDate, limit: 25)
            }
        }
    }

    @ViewBuilder
    private var liveDataList: some View {
        let items = appTraffic.liveApps
        if items.isEmpty {
            emptyState("Waiting for live per-app traffic samples…")
        } else {
            let maxRate = max(1.0, items.map(\.combinedRate).max() ?? 1.0)
            ForEach(items) { item in
                RankedAppRow(
                    name: item.name,
                    icon: item.icon,
                    primaryValue: "↓ \(Format.rate(item.rateIn))  ↑ \(Format.rate(item.rateOut))",
                    secondaryValue: "Session: \(Format.bytes(item.totalBytes))",
                    fraction: item.combinedRate / maxRate,
                    tint: .blue
                )
            }
        }
    }

    @ViewBuilder
    private var storedDataList: some View {
        if storedApps.isEmpty {
            emptyState("No historical per-app data recorded for \(dataPeriod.rawValue).")
        } else {
            let maxBytes = max(1.0, Double(storedApps.map(\.totalBytes).max() ?? 1))
            ForEach(storedApps) { item in
                RankedAppRow(
                    name: item.app,
                    icon: AppTrafficMonitor.iconForApp(name: item.app),
                    primaryValue: Format.bytes(item.totalBytes),
                    secondaryValue: "↓ \(Format.bytes(item.bytesIn))  ↑ \(Format.bytes(item.bytesOut))",
                    fraction: Double(item.totalBytes) / maxBytes,
                    tint: .indigo
                )
            }
        }
    }

    @ViewBuilder
    private var cpuList: some View {
        let items = processes.topByCPU
        if items.isEmpty {
            emptyState("Collecting process CPU metrics…")
        } else {
            let maxCPU = max(1.0, items.map(\.cpuPercent).max() ?? 1.0)
            ForEach(items) { item in
                RankedAppRow(
                    name: item.name,
                    icon: item.icon,
                    primaryValue: String(format: "%.1f%% CPU", item.cpuPercent),
                    secondaryValue: item.processCount > 1 ? "\(item.processCount) procs" : Format.bytes(item.memoryBytes),
                    fraction: item.cpuPercent / maxCPU,
                    tint: .orange
                )
            }
        }
    }

    @ViewBuilder
    private var memoryList: some View {
        let items = processes.topByMemory
        if items.isEmpty {
            emptyState("Collecting process memory metrics…")
        } else {
            let maxMem = max(1.0, Double(items.map(\.memoryBytes).max() ?? 1))
            ForEach(items) { item in
                RankedAppRow(
                    name: item.name,
                    icon: item.icon,
                    primaryValue: Format.bytes(item.memoryBytes),
                    secondaryValue: String(format: "%.1f%% CPU%@", item.cpuPercent, item.processCount > 1 ? " • \(item.processCount) procs" : ""),
                    fraction: Double(item.memoryBytes) / maxMem,
                    tint: .purple
                )
            }
        }
    }

    private func emptyState(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 160)
    }
}

private struct RankedAppRow: View {
    let name: String
    let icon: NSImage?
    let primaryValue: String
    let secondaryValue: String
    let fraction: Double
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                if let icon {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 20, height: 20)
                        .cornerRadius(4)
                } else {
                    Image(systemName: "app.dashed")
                        .frame(width: 20, height: 20)
                        .foregroundStyle(.secondary)
                }
                Text(name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(primaryValue)
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                    Text(secondaryValue)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 2)
                    .fill(tint.opacity(0.65))
                    .frame(width: max(2, geo.size.width * min(1, max(0, fraction))), height: 4)
            }
            .frame(height: 4)
        }
        .padding(10)
        .background(Color.primary.opacity(0.04))
        .cornerRadius(8)
    }
}
