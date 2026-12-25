// swift-tools-version:5.7
import PackageDescription

// The parts of Sofalark that need no iPhone: playlists, services, TV guide, watch history, .mkv repackaging.
// Tested on any computer with `swift test`; the app (App/, project.yml) uses it as a local package.
let package = Package(
    name: "SofalarkCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "SofalarkCore", targets: ["SofalarkCore", "MkvHLS", "Gunzip"])],
    targets: [
        .target(name: "COpus", path: "Core/Sources/Opus", exclude: ["COPYING", "README.md"],
                cSettings: [.define("OPUS_BUILD"), .define("USE_ALLOCA"), .define("HAVE_LRINTF"), .headerSearchPath("."), .headerSearchPath("celt"), .headerSearchPath("silk"), .headerSearchPath("src")]),
        .target(name: "MkvHLS", dependencies: ["COpus"], path: "Core/Sources/MkvHLS", linkerSettings: [.linkedLibrary("z")]), // with cSettings: [.define("NO_DTS")] DTS sound is left out
        .target(name: "Gunzip", path: "Core/Sources/Gunzip", linkerSettings: [.linkedLibrary("z")]),
        .target(name: "SofalarkCore", dependencies: ["Gunzip"], path: "Core/Sources/SofalarkCore"),
        .testTarget(name: "SofalarkCoreTests", dependencies: ["SofalarkCore", "MkvHLS"], path: "Core/Tests/SofalarkCoreTests"),
    ]
)
