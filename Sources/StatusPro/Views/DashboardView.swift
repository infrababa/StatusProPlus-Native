import SwiftUI
import ServiceManagement

struct DashboardView: View {
    @ObservedObject var network: NetworkMonitor
    @ObservedObject var identity: NetworkIdentity
    @ObservedObject var system: SystemMonitor
    @ObservedObject var processes: ProcessMonitor
    @ObservedObject var appTraffic: AppTrafficMonitor
    @ObservedObject var store: UsageStore

    @State private var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled)
    @State private var loginItemError: String?
    @State private var showSettingsPopover = false

    var body: some View {
        VStack(spacing: 0) {
            // Top bar
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "waveform.path.ecg")
                        .foregroundStyle(.blue)
                    Text("StatusPro+")
                        .font(.headline)
                    Text("• \(identity.currentNetworkName)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    showSettingsPopover.toggle()
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .popover(isPresented: $showSettingsPopover, arrowEdge: .bottom) {
                    settingsPopover
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            TabView {
                NetworkTab(network: network, identity: identity)
                    .tabItem {
                        Label("Network", systemImage: "arrow.up.arrow.down.circle")
                    }

                HistoryTab(store: store)
                    .tabItem {
                        Label("History", systemImage: "chart.bar.xaxis")
                    }

                AppsTab(appTraffic: appTraffic, processes: processes, store: store)
                    .tabItem {
                        Label("Apps", systemImage: "square.grid.2x2")
                    }

                SystemTab(system: system)
                    .tabItem {
                        Label("System", systemImage: "cpu")
                    }
            }
        }
        .frame(minWidth: 780, minHeight: 560)
    }

    private var settingsPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Settings")
                .font(.headline)

            Toggle("Launch at login", isOn: Binding(
                get: { launchAtLogin },
                set: { newValue in
                    setLaunchAtLogin(newValue)
                }
            ))

            if let loginItemError {
                Text(loginItemError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            Text("Data stored at ~/Library/Application Support/StatusPro/usage.sqlite")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 280)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        loginItemError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            loginItemError = "Could not update login item: \(error.localizedDescription)"
        }
    }
}
