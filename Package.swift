// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SoullessChess",
    platforms: [.macOS(.v14), .iOS(.v17)],
    targets: [
        .target(name: "ChessCore"),
        .target(name: "EngineKit", dependencies: ["ChessCore"]),
        .executableTarget(name: "SoullessChess", dependencies: ["ChessCore", "EngineKit"]),
        .testTarget(name: "ChessCoreTests", dependencies: ["ChessCore"]),
        .testTarget(name: "EngineKitTests", dependencies: ["EngineKit", "ChessCore"]),
    ]
)
