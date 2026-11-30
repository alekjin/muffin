// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Muffin",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "muffin", targets: ["muffin"]),
        .executable(name: "MuffinApp", targets: ["MuffinApp"]),
    ],
    targets: [
        // ms-sys boot record writers (vendored from Rufus, GPLv2+) + authopen helper
        .target(name: "CMuffin", cSettings: [.headerSearchPath("."), .unsafeFlags(["-w"])]),
        .target(name: "MuffinCore", dependencies: ["CMuffin"], resources: [.copy("Resources")]),
        .executableTarget(name: "muffin", dependencies: ["MuffinCore"]),
        .executableTarget(name: "MuffinApp", dependencies: ["MuffinCore"]),
        .testTarget(name: "MuffinCoreTests", dependencies: ["MuffinCore", "CMuffin"]),
    ],
    swiftLanguageModes: [.v5]
)
