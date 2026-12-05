import SwiftUI
import Charts

struct SystemTab: View {
    @ObservedObject var system: SystemMonitor

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Top cards
                HStack(spacing: 12) {
                    MetricCard(
                        title: "CPU Usage",
                        primary: Format.percent(system.cpuTotal),
                        secondary: "\(system.cpuPerCore.count) cores",
                        tertiary: "Per-core breakdown below",
                        color: .orange,
                        icon: "cpu"
                    )
                    MetricCard(
                        title: "Memory (RAM)",
                        primary: "\(Format.bytes(system.ramUsedBytes)) / \(Format.bytes(system.ramTotalBytes))",
                        secondary: "\(Format.percent(system.ramPercent)) used",
                        tertiary: "Swap: \(Format.bytes(system.swapUsedBytes)) / \(Format.bytes(system.swapTotalBytes))",
                        color: .purple,
                        icon: "memorychip"
                    )
                    MetricCard(
                        title: "GPU Utilization",
                        primary: Format.percent(system.gpuPercent),
                        secondary: system.gpuPercent == nil ? "IOAccelerator unavailable" : "Device utilization",
                        tertiary: "System-wide GPU",
                        color: .teal,
                        icon: "display"
                    )
                    MetricCard(
                        title: "Storage",
                        primary: "\(Format.bytes(system.diskUsedBytes)) / \(Format.bytes(system.diskTotalBytes))",
                        secondary: "\(Format.percent(system.diskPercent)) used",
                        tertiary: system.diskVolumeName,
                        color: .blue,
                        icon: "internaldrive"
                    )
                }

                // CPU / RAM / GPU history chart
                GroupBox("Resource History (CPU / RAM / GPU)") {
                    if system.history.isEmpty {
                        Text("Collecting system metrics…")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 180)
                    } else {
                        Chart {
                            ForEach(system.history) { sample in
                                LineMark(
                                    x: .value("Time", sample.timestamp),
                                    y: .value("%", sample.cpuPercent),
                                    series: .value("Metric", "CPU")
                                )
                                .foregroundStyle(.orange)
                                .interpolationMethod(.monotone)

                                LineMark(
                                    x: .value("Time", sample.timestamp),
                                    y: .value("%", sample.ramPercent),
                                    series: .value("Metric", "RAM")
                                )
                                .foregroundStyle(.purple)
                                .interpolationMethod(.monotone)

                                if let gpu = sample.gpuPercent {
                                    LineMark(
                                        x: .value("Time", sample.timestamp),
                                        y: .value("%", gpu),
                                        series: .value("Metric", "GPU")
                                    )
                                    .foregroundStyle(.teal)
                                    .interpolationMethod(.monotone)
                                }
                            }
                        }
                        .chartYScale(domain: 0...100)
                        .chartYAxis {
                            AxisMarks(values: [0, 25, 50, 75, 100]) { value in
                                AxisGridLine()
                                AxisValueLabel {
                                    if let v = value.as(Int.self) {
                                        Text("\(v)%").font(.caption2)
                                    }
                                }
                            }
                        }
                        .chartForegroundStyleScale([
                            "CPU": .orange,
                            "RAM": .purple,
                            "GPU": .teal
                        ])
                        .frame(height: 190)
                        .padding(.top, 6)
                    }
                }

                // Per-core bars
                GroupBox("CPU Per-Core Usage") {
                    if system.cpuPerCore.isEmpty {
                        Text("Sampling cores…")
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
                            ForEach(Array(system.cpuPerCore.enumerated()), id: \.offset) { index, pct in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text("Core \(index)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Text(String(format: "%.0f%%", pct))
                                            .font(.caption.weight(.semibold))
                                            .monospacedDigit()
                                    }
                                    ProgressView(value: min(1.0, max(0.0, pct / 100.0)))
                                        .tint(.orange)
                                }
                                .padding(8)
                                .background(Color.primary.opacity(0.04))
                                .cornerRadius(6)
                            }
                        }
                        .padding(.top, 4)
                    }
                }

                // Memory breakdown
                GroupBox("Memory Breakdown") {
                    VStack(spacing: 8) {
                        MemoryRow(label: "Active", bytes: system.ramActiveBytes, total: system.ramTotalBytes, color: .purple)
                        MemoryRow(label: "Wired", bytes: system.ramWiredBytes, total: system.ramTotalBytes, color: .pink)
                        MemoryRow(label: "Compressed", bytes: system.ramCompressedBytes, total: system.ramTotalBytes, color: .indigo)
                        MemoryRow(label: "Swap Used", bytes: system.swapUsedBytes, total: max(system.swapTotalBytes, 1), color: .orange)
                    }
                    .padding(.top, 4)
                }
            }
            .padding(16)
        }
    }
}

private struct MemoryRow: View {
    let label: String
    let bytes: UInt64
    let total: UInt64
    let color: Color

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.caption)
                .frame(width: 90, alignment: .leading)
            ProgressView(value: total > 0 ? min(1.0, Double(bytes) / Double(total)) : 0)
                .tint(color)
            Text(Format.bytes(bytes))
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .frame(width: 90, alignment: .trailing)
        }
    }
}
