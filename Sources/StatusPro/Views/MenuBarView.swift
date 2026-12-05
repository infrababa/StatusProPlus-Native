import SwiftUI
import AppKit

struct MenuBarView: View {
    @ObservedObject var network: NetworkMonitor
    @ObservedObject var identity: NetworkIdentity
    @ObservedObject var system: SystemMonitor
    @ObservedObject var appTraffic: AppTrafficMonitor
    @ObservedObject var store: UsageStore
    var openDashboard: () -> Void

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

            // CPU / RAM / GPU gauges
            HStack(spacing: 10) {
                GaugePill(
                    title: "CPU",
                    valueText: Format.percent(system.cpuTotal),
                    fraction: system.cpuTotal / 100.0,
                    tint: .orange
                )
                GaugePill(
                    title: "RAM",
                    valueText: Format.percent(system.ramPercent),
                    fraction: system.ramPercent / 100.0,
                    tint: .purple
                )
                GaugePill(
                    title: "GPU",
                    valueText: Format.percent(system.gpuPercent),
                    fraction: (system.gpuPercent ?? 0) / 100.0,
                    tint: .teal
                )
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
}

private struct GaugePill: View {
    let title: String
    let valueText: String
    let fraction: Double
    let tint: Color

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
    }
}
