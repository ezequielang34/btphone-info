// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FoneGlass",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "FoneGlass",
            path: "Sources/FoneGlass",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("IOBluetooth"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("CoreMotion"),
                .linkedFramework("CoreBluetooth"),
            ]
        )
    ]
)
