import SwiftUI
import AppKit

@MainActor
final class AppCoordinator: ObservableObject {
    let network = NetworkMonitor()
    let identity = NetworkIdentity()
    let system = SystemMonitor()
    let processes = ProcessMonitor()
    let appTraffic = AppTrafficMonitor()
    let store = UsageStore()

    private var started = false
    private var terminationObserver: NSObjectProtocol?

    func start() {
        guard !started else { return }
        started = true

        network.onDelta = { [weak self] bytesIn, bytesOut, pktsIn, pktsOut in
            guard let self else { return }
            self.store.recordNetworkDelta(
                network: self.identity.currentNetworkName,
                bytesIn: bytesIn,
                bytesOut: bytesOut,
                packetsIn: pktsIn,
                packetsOut: pktsOut
            )
        }

        appTraffic.onAppDeltas = { [weak self] deltas in
            guard let self else { return }
            for d in deltas {
                self.store.recordAppDelta(app: d.app, bytesIn: d.bytesIn, bytesOut: d.bytesOut)
            }
        }

        network.start()
        identity.start { [weak network] in
            network?.primaryInterface ?? "en0"
        }
        system.start()
        processes.start()
        appTraffic.start()
        store.start()

        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.shutdown()
            }
        }
    }

    func shutdown() {
        network.stop()
        identity.stop()
        system.stop()
        processes.stop()
        appTraffic.stop()
        store.stop()
    }
}

@main
enum StatusProLauncher {
    @MainActor
    static func main() {
        if CommandLine.arguments.contains("--selftest") {
            runSelfTest()
            return
        }
        StatusProApp.main()
    }

    @MainActor
    private static func runSelfTest() {
        let network = NetworkMonitor()
        let identity = NetworkIdentity()
        let system = SystemMonitor()
        let processes = ProcessMonitor()
        let appTraffic = AppTrafficMonitor()

        // Initial baseline samples
        network.sampleOnceSync()
        system.sampleOnceSync()
        processes.pollOnceSyncForSelfTest()
        appTraffic.pollOnceSyncForSelfTest()

        Thread.sleep(forTimeInterval: 2.0)

        // Second sample after 2s
        network.sampleOnceSync()
        identity.refreshOnceSync(primaryInterface: network.primaryInterface)
        system.sampleOnceSync()
        processes.pollOnceSyncForSelfTest()
        appTraffic.pollOnceSyncForSelfTest()

        print("=== StatusPro+ Self-Test ===")
        print("Network: \(identity.currentNetworkName) (iface: \(network.primaryInterface))")
        print("Down Rate: \(Format.rate(network.downRate)) (\(Format.packetsPerSec(network.packetsInRate)))")
        print("Up Rate:   \(Format.rate(network.upRate)) (\(Format.packetsPerSec(network.packetsOutRate)))")
        print(String(format: "CPU:       %.1f%% (%d cores)", system.cpuTotal, system.cpuPerCore.count))
        print("RAM:       \(Format.bytes(system.ramUsedBytes)) / \(Format.bytes(system.ramTotalBytes)) (\(Format.percent(system.ramPercent)))")
        print("GPU:       \(Format.percent(system.gpuPercent))")
        print("Storage:   \(Format.bytes(system.diskUsedBytes)) / \(Format.bytes(system.diskTotalBytes)) (\(Format.percent(system.diskPercent))) — \(system.diskVolumeName)")

        print("Top 5 Processes by CPU:")
        for proc in processes.topByCPU.prefix(5) {
            print(String(format: "  - %-28s %6.1f%%  %@", (proc.name as NSString).utf8String ?? "", proc.cpuPercent, Format.bytes(proc.memoryBytes)))
        }

        print("Top 3 Processes by GPU:")
        for proc in processes.topByGPU.prefix(3) {
            print(String(format: "  - %-28s %6.1f%%", (proc.name as NSString).utf8String ?? "", proc.gpuPercent))
        }

        print("Top 3 Processes by Disk Activity:")
        for proc in processes.topByDisk.prefix(3) {
            print("  - \(proc.name): R \(Format.compactRate(proc.diskReadPerSec)) · W \(Format.compactRate(proc.diskWritePerSec))")
        }

        print("Top 5 Apps by nettop bytes (cumulative snapshot):")
        for app in appTraffic.cumulativeSnapshotApps.prefix(5) {
            print("  - \(app.name): in=\(Format.bytes(app.totalBytesIn)) out=\(Format.bytes(app.totalBytesOut))")
        }
    }
}

struct MenuBarLabel: View {
    @ObservedObject var network: NetworkMonitor
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(nsImage: renderedImage())
    }

    @MainActor
    private func renderedImage() -> NSImage {
        let valueColor: Color = colorScheme == .dark ? .white : .black
        let content = HStack(spacing: 6) {
            HStack(spacing: 1) {
                Text("↓").foregroundStyle(Color(nsColor: .systemGreen))
                Text(Format.compactRate(network.downRate)).foregroundStyle(valueColor)
            }
            HStack(spacing: 1) {
                Text("↑").foregroundStyle(Color(nsColor: .systemRed))
                Text(Format.compactRate(network.upRate)).foregroundStyle(valueColor)
            }
        }
        .font(.system(size: 12, weight: .bold).monospacedDigit())
        .padding(.horizontal, 1)

        let renderer = ImageRenderer(content: content)
        renderer.scale = max(displayScale, 2)
        let image = renderer.nsImage ?? NSImage(size: NSSize(width: 1, height: 1))
        image.isTemplate = false
        return image
    }
}

@MainActor
struct StatusProApp: App {
    @StateObject private var coordinator: AppCoordinator
    @Environment(\.openWindow) private var openWindow

    init() {
        let c = AppCoordinator()
        _coordinator = StateObject(wrappedValue: c)
        c.start()
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(
                network: coordinator.network,
                identity: coordinator.identity,
                system: coordinator.system,
                processes: coordinator.processes,
                appTraffic: coordinator.appTraffic,
                store: coordinator.store,
                openDashboard: {
                    openWindow(id: "dashboard")
                    NSApp.activate(ignoringOtherApps: true)
                }
            )
            .onAppear {
                coordinator.start()
            }
        } label: {
            MenuBarLabel(network: coordinator.network)
                .onAppear {
                    coordinator.start()
                }
        }
        .menuBarExtraStyle(.window)

        Window("StatusPro+ Dashboard", id: "dashboard") {
            DashboardView(
                network: coordinator.network,
                identity: coordinator.identity,
                system: coordinator.system,
                processes: coordinator.processes,
                appTraffic: coordinator.appTraffic,
                store: coordinator.store
            )
            .onAppear {
                coordinator.start()
            }
        }
        .defaultSize(width: 860, height: 620)
    }
}
