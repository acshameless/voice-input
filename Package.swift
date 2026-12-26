// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "VoiceInput",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "VoiceInput", targets: ["VoiceInput"])
    ],
    targets: [
        .target(
            name: "VoiceInputCore",
            path: "Sources/VoiceInputCore",
            linkerSettings: [
                .linkedFramework("Accelerate"),
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Speech"),
                .linkedFramework("Carbon"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("Security")
            ]
        ),
        .executableTarget(
            name: "VoiceInput",
            dependencies: ["VoiceInputCore"],
            path: "Sources/VoiceInput"
        ),
        .testTarget(
            name: "VoiceInputTests",
            dependencies: ["VoiceInputCore"],
            path: "Tests/VoiceInputTests"
        )
    ]
)
