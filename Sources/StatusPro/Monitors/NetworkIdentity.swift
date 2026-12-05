import Foundation
import CoreWLAN
import CoreLocation

@MainActor
final class NetworkIdentity: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var currentNetworkName: String = "Unknown"
    @Published private(set) var locationStatus: CLAuthorizationStatus = .notDetermined

    private let locationManager = CLLocationManager()
    private var timer: Timer?
    private var hardwarePorts: [String: String] = [:]
    private var lastPrimaryInterface: String = "en0"
    private var isRefreshingPorts = false

    override init() {
        super.init()
        locationManager.delegate = self
        locationStatus = locationManager.authorizationStatus
    }

    func requestLocationIfNeeded() {
        let status = locationManager.authorizationStatus
        locationStatus = status
        if status == .notDetermined {
            locationManager.requestWhenInUseAuthorization()
        }
    }

    func start(primaryInterfaceProvider: @escaping () -> String) {
        requestLocationIfNeeded()
        refreshHardwarePorts()
        refresh(primaryInterface: primaryInterfaceProvider())

        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 10.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshHardwarePorts()
                self.refresh(primaryInterface: primaryInterfaceProvider())
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.locationStatus = status
            self.refresh(primaryInterface: self.lastPrimaryInterface)
        }
    }

    func refreshOnceSync(primaryInterface: String) {
        hardwarePorts = Self.loadHardwarePortsSync()
        refresh(primaryInterface: primaryInterface)
    }

    func refresh(primaryInterface: String) {
        lastPrimaryInterface = primaryInterface
        let wifiIface = CWWiFiClient.shared().interface()
        let wifiBsdName = wifiIface?.interfaceName
        let isWifiPrimary = (wifiBsdName == primaryInterface) || (wifiIface?.ssid() != nil && primaryInterface == "en0")

        if isWifiPrimary || wifiBsdName == primaryInterface {
            if let ssid = wifiIface?.ssid(), !ssid.isEmpty {
                currentNetworkName = ssid
                return
            }
            if let wifiIface, wifiIface.powerOn() {
                currentNetworkName = "Wi-Fi (unknown)"
                return
            }
        }

        if let portName = hardwarePorts[primaryInterface], !portName.isEmpty {
            if portName.localizedCaseInsensitiveContains("wi-fi") {
                if let ssid = wifiIface?.ssid(), !ssid.isEmpty {
                    currentNetworkName = ssid
                } else {
                    currentNetworkName = "Wi-Fi (unknown)"
                }
            } else if portName.localizedCaseInsensitiveContains("ethernet") || portName.localizedCaseInsensitiveContains("thunderbolt") || portName.localizedCaseInsensitiveContains("usb") {
                currentNetworkName = "\(portName) (\(primaryInterface))"
            } else {
                currentNetworkName = portName
            }
            return
        }

        if primaryInterface.hasPrefix("en") {
            currentNetworkName = "Ethernet (\(primaryInterface))"
        } else {
            currentNetworkName = primaryInterface
        }
    }

    private func refreshHardwarePorts() {
        guard !isRefreshingPorts else { return }
        isRefreshingPorts = true
        Task.detached(priority: .utility) { [weak self] in
            let map = Self.loadHardwarePortsSync()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isRefreshingPorts = false
                if !map.isEmpty {
                    self.hardwarePorts = map
                }
            }
        }
    }

    nonisolated private static func loadHardwarePortsSync() -> [String: String] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
        proc.arguments = ["-listallhardwareports"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return [:]
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard let output = String(data: data, encoding: .utf8) else { return [:] }

        var map: [String: String] = [:]
        var currentPort: String?
        for rawLine in output.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Hardware Port:") {
                currentPort = line.dropFirst("Hardware Port:".count).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("Device:"), let port = currentPort {
                let device = line.dropFirst("Device:".count).trimmingCharacters(in: .whitespaces)
                if !device.isEmpty {
                    map[device] = port
                }
            }
        }
        return map
    }
}
