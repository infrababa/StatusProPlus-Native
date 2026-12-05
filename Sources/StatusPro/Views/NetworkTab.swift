import SwiftUI
import Charts

struct NetworkTab: View {
    @ObservedObject var network: NetworkMonitor
    @ObservedObject var identity: NetworkIdentity

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Summary Cards
                HStack(spacing: 12) {
                    MetricCard(
                        title: "Download",
                        primary: Format.rate(network.downRate),
                        secondary: "Session: \(Format.bytes(network.sessionBytesIn))",
                        tertiary: "\(Format.packetsPerSec(network.packetsInRate)) • \(Format.count(network.sessionPacketsIn)) pkts",
                        color: .blue,
                        icon: "arrow.down.circle.fill"
                    )
                    MetricCard(
                        title: "Upload",
                        primary: Format.rate(network.upRate),
                        secondary: "Session: \(Format.bytes(network.sessionBytesOut))",
                        tertiary: "\(Format.packetsPerSec(network.packetsOutRate)) • \(Format.count(network.sessionPacketsOut)) pkts",
                        color: .green,
                        icon: "arrow.up.circle.fill"
                    )
                    MetricCard(
                        title: "Active Network",
                        primary: identity.currentNetworkName,
                        secondary: "Interface: \(network.primaryInterface)",
                        tertiary: "Combined: \(Format.rate(network.downRate + network.upRate))",
                        color: .indigo,
                        icon: "network"
                    )
                }

                // Live Throughput Chart
                GroupBox("Live Throughput (Last 2 Minutes)") {
                    if network.history.isEmpty {
                        Text("Waiting for network samples…")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 180)
                    } else {
                        Chart {
                            ForEach(network.history) { sample in
                                LineMark(
                                    x: .value("Time", sample.timestamp),
                                    y: .value("Bytes/s", sample.downRate),
                                    series: .value("Direction", "Download")
                                )
                                .foregroundStyle(.blue)
                                .interpolationMethod(.monotone)

                                AreaMark(
                                    x: .value("Time", sample.timestamp),
                                    y: .value("Bytes/s", sample.downRate),
                                    series: .value("Direction", "Download")
                                )
                                .foregroundStyle(.blue.opacity(0.12))
                                .interpolationMethod(.monotone)

                                LineMark(
                                    x: .value("Time", sample.timestamp),
                                    y: .value("Bytes/s", sample.upRate),
                                    series: .value("Direction", "Upload")
                                )
                                .foregroundStyle(.green)
                                .interpolationMethod(.monotone)
                            }
                        }
                        .chartYAxis {
                            AxisMarks { value in
                                AxisGridLine()
                                AxisValueLabel {
                                    if let v = value.as(Double.self) {
                                        Text(Format.compactRate(v))
                                            .font(.caption2)
                                    }
                                }
                            }
                        }
                        .chartForegroundStyleScale([
                            "Download": .blue,
                            "Upload": .green
                        ])
                        .frame(height: 200)
                        .padding(.top, 6)
                    }
                }

                // Per-Interface Table
                GroupBox("Interfaces") {
                    if network.interfaces.isEmpty {
                        Text("No active interfaces found.")
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 12)
                    } else {
                        VStack(spacing: 0) {
                            HStack {
                                Text("Interface").frame(width: 90, alignment: .leading)
                                Text("↓ Rate").frame(maxWidth: .infinity, alignment: .trailing)
                                Text("↑ Rate").frame(maxWidth: .infinity, alignment: .trailing)
                                Text("Pkts In/s").frame(maxWidth: .infinity, alignment: .trailing)
                                Text("Pkts Out/s").frame(maxWidth: .infinity, alignment: .trailing)
                                Text("Total In").frame(maxWidth: .infinity, alignment: .trailing)
                                Text("Total Out").frame(maxWidth: .infinity, alignment: .trailing)
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                            .padding(.horizontal, 8)

                            Divider()

                            ForEach(network.interfaces) { iface in
                                HStack {
                                    HStack(spacing: 4) {
                                        Text(iface.name)
                                            .fontWeight(iface.name == network.primaryInterface ? .semibold : .regular)
                                        if iface.name == network.primaryInterface {
                                            Circle()
                                                .fill(.green)
                                                .frame(width: 6, height: 6)
                                        }
                                    }
                                    .frame(width: 90, alignment: .leading)

                                    Text(Format.rate(iface.rateIn))
                                        .frame(maxWidth: .infinity, alignment: .trailing)
                                    Text(Format.rate(iface.rateOut))
                                        .frame(maxWidth: .infinity, alignment: .trailing)
                                    Text(Format.packetsPerSec(iface.ppsIn))
                                        .frame(maxWidth: .infinity, alignment: .trailing)
                                    Text(Format.packetsPerSec(iface.ppsOut))
                                        .frame(maxWidth: .infinity, alignment: .trailing)
                                    Text(Format.bytes(iface.bytesIn))
                                        .frame(maxWidth: .infinity, alignment: .trailing)
                                    Text(Format.bytes(iface.bytesOut))
                                        .frame(maxWidth: .infinity, alignment: .trailing)
                                }
                                .font(.caption)
                                .monospacedDigit()
                                .padding(.vertical, 6)
                                .padding(.horizontal, 8)
                                Divider()
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
    }
}

struct MetricCard: View {
    let title: String
    let primary: String
    let secondary: String
    let tertiary: String
    let color: Color
    let icon: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(color)
            Text(primary)
                .font(.title2.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
            Text(secondary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Text(tertiary)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.primary.opacity(0.04))
        .cornerRadius(10)
    }
}
