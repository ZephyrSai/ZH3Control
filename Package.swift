// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "ZH3Control",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "ZH3Control", targets: ["ZH3Control"])
    ],
    targets: [
        .target(
            name: "CZH3Shared",
            path: "Sources/CZH3Shared",
            publicHeadersPath: "include"
        ),
        .executableTarget(
            name: "ZH3Control",
            dependencies: ["CZH3Shared"],
            path: "Sources/ZH3Control",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("IOKit"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "ZH3ControlTests",
            dependencies: ["ZH3Control", "CZH3Shared"],
            path: "Tests/ZH3ControlTests"
        )
    ]
)
