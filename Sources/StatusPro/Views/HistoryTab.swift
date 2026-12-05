import SwiftUI
import Charts

struct HistoryTab: View {
    @ObservedObject var store: UsageStore

    @State private var selectedPeriod: UsagePeriod = .twentyFourHours
    @State private var totals: UsageTotals = .zero
    @State private var byNetwork: [NetworkUsageRow] = []
    @State private var seriesPoints: [UsageSeriesPoint] = []
    @State private var isLoading = false

    private let periods: [UsagePeriod] = [.oneHour, .twentyFourHours, .sevenDays, .thirtyDays, .all]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Picker("Period", selection: $selectedPeriod) {
                        ForEach(periods) { period in
                            Text(period.rawValue).tag(period)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 340)

                    Spacer()

                    Button {
                        Task { await loadHistory() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .controlSize(.small)
                }

                // Totals summary
                HStack(spacing: 12) {
                    MetricCard(
                        title: "Downloaded (\(selectedPeriod.rawValue))",
                        primary: Format.bytes(totals.bytesIn),
                        secondary: "\(Format.count(totals.packetsIn)) packets in",
                        tertiary: "",
                        color: .blue,
                        icon: "arrow.down.circle.fill"
                    )
                    MetricCard(
                        title: "Uploaded (\(selectedPeriod.rawValue))",
                        primary: Format.bytes(totals.bytesOut),
                        secondary: "\(Format.count(totals.packetsOut)) packets out",
                        tertiary: "",
                        color: .green,
                        icon: "arrow.up.circle.fill"
                    )
                    MetricCard(
                        title: "Total Consumed",
                        primary: Format.bytes(totals.totalBytes),
                        secondary: "\(byNetwork.count) network(s)",
                        tertiary: "",
                        color: .purple,
                        icon: "externaldrive.connected.to.line.below.fill"
                    )
                }

                // Usage bar chart over time
                GroupBox("Usage Over Time") {
                    if seriesPoints.isEmpty {
                        Text("No recorded usage for this period yet.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 190)
                    } else {
                        Chart {
                            ForEach(seriesPoints) { pt in
                                BarMark(
                                    x: .value("Time", pt.timestamp),
                                    y: .value("Bytes", Double(pt.bytesIn))
                                )
                                .foregroundStyle(.blue)
                                .position(by: .value("Direction", "Download"))

                                BarMark(
                                    x: .value("Time", pt.timestamp),
                                    y: .value("Bytes", Double(pt.bytesOut))
                                )
                                .foregroundStyle(.green)
                                .position(by: .value("Direction", "Upload"))
                            }
                        }
                        .chartYAxis {
                            AxisMarks { value in
                                AxisGridLine()
                                AxisValueLabel {
                                    if let v = value.as(Double.self) {
                                        Text(Format.bytes(v))
                                            .font(.caption2)
                                    }
                                }
                            }
                        }
                        .chartForegroundStyleScale([
                            "Download": .blue,
                            "Upload": .green
                        ])
                        .frame(height: 210)
                        .padding(.top, 6)
                    }
                }

                // By Network table
                GroupBox("By Network") {
                    if byNetwork.isEmpty {
                        Text("No per-network usage recorded yet.")
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 12)
                    } else {
                        let maxTotal = max(1, byNetwork.map(\.totalBytes).max() ?? 1)
                        VStack(spacing: 0) {
                            HStack {
                                Text("Network").frame(maxWidth: .infinity, alignment: .leading)
                                Text("Downloaded").frame(width: 110, alignment: .trailing)
                                Text("Uploaded").frame(width: 110, alignment: .trailing)
                                Text("Total").frame(width: 110, alignment: .trailing)
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                            .padding(.horizontal, 8)

                            Divider()

                            ForEach(byNetwork) { row in
                                VStack(spacing: 4) {
                                    HStack {
                                        Text(row.network)
                                            .fontWeight(.medium)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                        Text(Format.bytes(row.bytesIn))
                                            .frame(width: 110, alignment: .trailing)
                                        Text(Format.bytes(row.bytesOut))
                                            .frame(width: 110, alignment: .trailing)
                                        Text(Format.bytes(row.totalBytes))
                                            .fontWeight(.semibold)
                                            .frame(width: 110, alignment: .trailing)
                                    }
                                    .font(.caption)
                                    .monospacedDigit()

                                    GeometryReader { geo in
                                        let ratio = Double(row.totalBytes) / Double(maxTotal)
                                        RoundedRectangle(cornerRadius: 2)
                                            .fill(Color.accentColor.opacity(0.6))
                                            .frame(width: max(2, geo.size.width * ratio), height: 4)
                                    }
                                    .frame(height: 4)
                                }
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
        .task(id: selectedPeriod) {
            await loadHistory()
        }
    }

    private func loadHistory() async {
        isLoading = true
        let since = selectedPeriod.sinceDate
        let bucket = selectedPeriod.chartBucketSeconds
        async let t = store.totals(since: since)
        async let n = store.totalsByNetwork(since: since)
        async let s = store.series(since: since, bucketSeconds: bucket)
        totals = await t
        byNetwork = await n
        seriesPoints = await s
        isLoading = false
    }
}
