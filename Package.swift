// swift-tools-version: 5.10
import PackageDescription
import Foundation

let xcodePlugins = "/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins"
let swiftSettings: [SwiftSetting] = FileManager.default.fileExists(atPath: xcodePlugins)
    ? [.unsafeFlags(["-plugin-path", xcodePlugins])]
    : []

let package = Package(
    name: "StatusPro",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "StatusPro", targets: ["StatusPro"])
    ],
    targets: [
        .executableTarget(
            name: "StatusPro",
            swiftSettings: swiftSettings,
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreWLAN"),
                .linkedFramework("CoreLocation"),
                .linkedFramework("ServiceManagement"),
                .linkedLibrary("sqlite3")
            ]
        )
    ]
)
