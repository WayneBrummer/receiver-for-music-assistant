// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Receiver",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Receiver",
            path: "Sources/Receiver",
            resources: [.process("Resources")],
            linkerSettings: [
                .linkedFramework("CoreWLAN"),
                .linkedFramework("MediaPlayer"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .testTarget(
            name: "ReceiverTests",
            dependencies: ["Receiver"],
            path: "Tests/ReceiverTests"
        ),
    ]
)
