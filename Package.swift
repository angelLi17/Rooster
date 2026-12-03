// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "WakeAlarm",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "WakeAlarm",
            path: "Sources/WakeAlarm",
            linkerSettings: [.linkedFramework("IOKit")]
        )
    ]
)
