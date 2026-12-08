// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "iPhoneExplorer",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "iPhoneExplorer", targets: ["iPhoneExplorer"])
    ],
    targets: [
        // Wraps the Homebrew-installed C library. SwiftPM asks pkg-config where it lives,
        // so the same manifest works for /opt/homebrew (Apple Silicon) and /usr/local (Intel).
        .systemLibrary(
            name: "CLibIMobileDevice",
            pkgConfig: "libimobiledevice-1.0",
            providers: [.brew(["libimobiledevice"])]
        ),
        .executableTarget(
            name: "iPhoneExplorer",
            dependencies: ["CLibIMobileDevice"],
            path: "Sources/iPhoneExplorer"
        )
    ]
)
