// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Islet",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        .executableTarget(
            name: "Islet",
            path: "Sources/Islet",
            exclude: ["Resources/Info.plist"],
            // Bare SPM executables have no Info.plist — but EventKit/AVFoundation
            // ABORT the process without usage strings. Embed one in the binary.
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Sources/Islet/Resources/Info.plist",
                ])
            ]
        ),
        .testTarget(
            name: "IsletTests",
            dependencies: ["Islet"],
            path: "Tests/IsletTests"
        )
    ]
)
