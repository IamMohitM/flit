// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Flit",
    platforms: [.macOS(.v14)],
    targets: [
        // Shared: settings model, layout maths, hotkey state machine, switcher view.
        .target(name: "FlitKit"),
        // The background agent. No SwiftUI, so it stays small.
        .executableTarget(name: "Flit", dependencies: ["FlitKit"]),
        // The settings window. A separate process, so its memory is freed when it closes.
        .executableTarget(name: "FlitSettings", dependencies: ["FlitKit"]),
        .testTarget(name: "FlitKitTests", dependencies: ["FlitKit"]),
    ]
)
