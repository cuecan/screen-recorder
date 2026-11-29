// swift-tools-version: 6.2
import PackageDescription

/// The `cuecan-ml` helper: Smooth cut's speech infilling on MLX, in its own process and its own package so
/// that CueCanKit, the `cuecan` helper and the app never link MLX (docs/decisions.md, 41 and 102).
///
/// Build it with `scripts/build-cuecan-ml.sh`, which uses `xcodebuild` because SwiftPM's own build doesn't
/// compile MLX's Metal shaders here. See README.md.
let package = Package(
    name: "CueCanML",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "cuecan-ml", targets: ["cuecan-ml"]),
    ],
    dependencies: [
        // Pinned exactly: a new MLX can change the numbers, which would mean running the parity check again.
        .package(url: "https://github.com/ml-explore/mlx-swift", exact: "0.33.0"),
    ],
    targets: [
        .target(
            name: "CueCanML",
            dependencies: [
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "MLXNN", package: "mlx-swift"),
                .product(name: "MLXFFT", package: "mlx-swift"),
                .product(name: "MLXRandom", package: "mlx-swift"),
            ]
        ),
        .executableTarget(
            name: "cuecan-ml",
            dependencies: ["CueCanML", .product(name: "MLX", package: "mlx-swift")]
        ),
        .testTarget(name: "CueCanMLTests", dependencies: ["CueCanML"], resources: [.copy("Fixtures")]),
    ]
)
