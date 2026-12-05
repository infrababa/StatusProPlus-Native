import SwiftUI
import AppKit

struct MenuBarView: View {
    private enum ResourceKind {
        case cpu
        case ram
        case gpu
        case storage

        var headerTitle: String {
            switch self {
            case .cpu: return "Top apps by CPU"
            case .ram: return "Top apps by Memory"
            case .gpu: return "Top apps by GPU"
            case .storage: return "Top apps by Disk Activity"
            }
        }

        var tint: Color {
            switch self {
            case .cpu: return .orange
            case .ram: return .purple
            case .gpu: return .teal
            case .storage: return .blue
            }
        }
    }

    @ObservedObject var network: NetworkMonitor
    @ObservedObject var identity: NetworkIdentity
    @ObservedObject var system: SystemMonitor
    @ObservedObject var processes: ProcessMonitor
    @ObservedObject var appTraffic: AppTrafficMonitor
    @ObservedObject var store: UsageStore
    var openDashboard: () -> Void

    @State private var selected: ResourceKind?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header: network name + today's total
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: identity.currentNetworkName.localizedCaseInsensitiveContains("ethernet") ? "cable.connector" : "wifi")
                        .foregroundStyle(.blue)
                    Text(identity.currentNetworkName)
                        .font(.headline)
                        .lineLimit(1)
                }
                Spacer()
                Text("Today: \(Format.bytes(store.todayTotals.totalBytes))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Divider()

            // Live Down/Up & Packets/s
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Download", systemImage: "arrow.down.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.blue)
                    Text(Format.rate(network.downRate))
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                    Text(Format.packetsPerSec(network.packetsInRate))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 2) {
                    Label("Upload", systemImage: "arrow.up.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                    Text(Format.rate(network.upRate))
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                    Text(Format.packetsPerSec(network.packetsOutRate))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()

            // CPU / RAM / GPU gauges + Storage bar + optional Top 5 apps list
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        toggle(.cpu)
                    } label: {
                        GaugePill(
                            title: "CPU",
                            valueText: Format.percent(system.cpuTotal),
                            fraction: system.cpuTotal / 100.0,
                            tint: .orange,
                            isSelected: selected == .cpu
                        )
                    }
                    .buttonStyle(.plain)

                    Button {
                        toggle(.ram)
                    } label: {
                        GaugePill(
                            title: "RAM",
                            valueText: Format.percent(system.ramPercent),
                            fraction: system.ramPercent / 100.0,
                            tint: .purple,
                            isSelected: selected == .ram
                        )
                    }
                    .buttonStyle(.plain)

                    Button {
                        toggle(.gpu)
                    } label: {
                        GaugePill(
                            title: "GPU",
                            valueText: Format.percent(system.gpuPercent),
                            fraction: (system.gpuPercent ?? 0) / 100.0,
                            tint: .teal,
                            isSelected: selected == .gpu
                        )
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    toggle(.storage)
                } label: {
                    StorageBar(
                        volumeName: system.diskVolumeName,
                        usedBytes: system.diskUsedBytes,
                        totalBytes: system.diskTotalBytes,
                        percent: system.diskPercent,
                        isSelected: selected == .storage
                    )
                }
                .buttonStyle(.plain)

                if let selected {
                    TopUsageList(kind: selected, processes: processes)
                }
            }

            Divider()

            // Top 3 apps by data
            VStack(alignment: .leading, spacing: 6) {
                Text("Top Apps (Live Data)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                let topApps = Array(appTraffic.liveApps.prefix(3))
                if topApps.isEmpty {
                    Text("Collecting traffic samples…")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    ForEach(topApps) { app in
                        HStack(spacing: 8) {
                            if let icon = app.icon {
                                Image(nsImage: icon)
                                    .resizable()
                                    .frame(width: 16, height: 16)
                                    .cornerRadius(3)
                            } else {
                                Image(systemName: "app.fill")
                                    .frame(width: 16, height: 16)
                                    .foregroundStyle(.secondary)
                            }
                            Text(app.name)
                                .font(.caption)
                                .lineLimit(1)
                            Spacer()
                            Text("↓\(Format.compactRate(app.rateIn)) ↑\(Format.compactRate(app.rateOut))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                }
            }

            Divider()

            // Footer actions
            HStack {
                Button {
                    openDashboard()
                } label: {
                    Label("Open Dashboard", systemImage: "macwindow")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Spacer()

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 320)
    }

    private func toggle(_ kind: ResourceKind) {
        withAnimation(.easeInOut(duration: 0.15)) {
            selected = (selected == kind ? nil : kind)
        }
    }

    private struct TopUsageList: View {
        let kind: ResourceKind
        @ObservedObject var processes: ProcessMonitor

        private struct RowItem: Identifiable {
            var id: String { name }
            let name: String
            let icon: NSImage?
            let valueText: String
            let metric: Double
        }

        private var items: [RowItem] {
            switch kind {
            case .cpu:
                return processes.topByCPU.prefix(5).map {
                    RowItem(
                        name: $0.name,
                        icon: $0.icon,
                        valueText: String(format: "%.1f%%", $0.cpuPercent),
                        metric: $0.cpuPercent
                    )
                }
            case .ram:
                return processes.topByMemory.prefix(5).map {
                    RowItem(
                        name: $0.name,
                        icon: $0.icon,
                        valueText: Format.bytes($0.memoryBytes),
                        metric: Double($0.memoryBytes)
                    )
                }
            case .gpu:
                return processes.topByGPU.prefix(5).map {
                    let clamped = min($0.gpuPercent, 100.0)
                    return RowItem(
                        name: $0.name,
                        icon: $0.icon,
                        valueText: String(format: "%.1f%%", clamped),
                        metric: clamped
                    )
                }
            case .storage:
                return processes.topByDisk.prefix(5).map {
                    RowItem(
                        name: $0.name,
                        icon: $0.icon,
                        valueText: "R \(Format.compactRate($0.diskReadPerSec)) · W \(Format.compactRate($0.diskWritePerSec))",
                        metric: $0.diskTotalPerSec
                    )
                }
            }
        }

        private var emptyText: String {
            switch kind {
            case .gpu: return "No GPU activity right now"
            case .storage: return "No disk activity right now"
            case .cpu, .ram: return "Collecting…"
            }
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Text(kind.headerTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                let rows = items
                if rows.isEmpty {
                    Text(emptyText)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    let maxMetric = max(1e-6, rows.map(\.metric).max() ?? 1.0)
                    ForEach(rows) { row in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                if let icon = row.icon {
                                    Image(nsImage: icon)
                                        .resizable()
                                        .frame(width: 16, height: 16)
                                        .cornerRadius(3)
                                } else {
                                    Image(systemName: "app.fill")
                                        .frame(width: 16, height: 16)
                                        .foregroundStyle(.secondary)
                                }
                                Text(row.name)
                                    .font(.caption)
                                    .lineLimit(1)
                                Spacer()
                                Text(row.valueText)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            GeometryReader { geo in
                                let ratio = min(1.0, max(0.0, row.metric / maxMetric))
                                RoundedRectangle(cornerRadius: 1.5)
                                    .fill(kind.tint.opacity(0.65))
                                    .frame(width: max(2, geo.size.width * ratio), height: 3)
                            }
                            .frame(height: 3)
                        }
                    }
                }
            }
            .padding(8)
            .background(Color.primary.opacity(0.04))
            .cornerRadius(8)
        }
    }
}

private struct GaugePill: View {
    let title: String
    let valueText: String
    let fraction: Double
    let tint: Color
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(valueText)
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
            }
            ProgressView(value: min(1.0, max(0.0, fraction)))
                .tint(tint)
        }
        .padding(8)
        .background(Color.primary.opacity(0.05))
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isSelected ? tint : Color.clear, lineWidth: 1.5)
        )
        .contentShape(Rectangle())
    }
}

private struct StorageBar: View {
    let volumeName: String
    let usedBytes: UInt64
    let totalBytes: UInt64
    let percent: Double
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Storage")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(volumeName)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                Spacer()
                Text("\(Format.bytes(usedBytes)) of \(Format.bytes(totalBytes)) (\(Format.percent(percent)))")
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
            }
            ProgressView(value: min(1.0, max(0.0, percent / 100.0)))
                .tint(.blue)
        }
        .frame(maxWidth: .infinity)
        .padding(8)
        .background(Color.primary.opacity(0.05))
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isSelected ? Color.blue : Color.clear, lineWidth: 1.5)
        )
        .contentShape(Rectangle())
    }
}
