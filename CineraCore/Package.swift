// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CineraCore",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v18),
        .macOS(.v15)
    ],
    products: [
        .library(name: "CineraCore", targets: ["CineraCore"])
    ],
    dependencies: [
        // libmpv (LGPL build): plays MKV, AVI, DTS/TrueHD, ASS subtitles etc.
        // directly, without asking the server to convert.
        .package(url: "https://github.com/mpvkit/MPVKit.git", exact: "1.1.0-n9.0.2"),
    ],
    targets: [
        .target(
            name: "CineraCore",
            dependencies: [.product(name: "MPVKit", package: "MPVKit")],
            path: "Sources/CineraCore",
            // Neural-network upscaling shaders for mpv (licences in each file).
            resources: [.copy("Playback/Shaders")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
