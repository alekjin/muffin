// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Muffin",
    defaultLocalization: "en",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "muffin", targets: ["muffin"]),
        .executable(name: "MuffinApp", targets: ["MuffinApp"]),
    ],
    targets: [
        // ms-sys boot record writers (vendored from Rufus, GPLv2+) + authopen helper
        .target(name: "CMuffin", cSettings: [.headerSearchPath("."), .unsafeFlags(["-w"])]),
        // ntfs-3g (libntfs-3g LGPLv2+, mkntfs GPLv2+), vendored; see Sources/CNTFS/README.MUFFIN
        .target(name: "CNTFS", exclude: ["COPYING", "COPYING.LIB", "README.MUFFIN"],
                cSettings: [.define("HAVE_CONFIG_H"), .headerSearchPath("."), .headerSearchPath("ntfs-3g"),
                            .headerSearchPath("progs"),
                            // SwiftPM defines DEBUG in debug builds, which turns on ntfs-3g trace logging
                            .unsafeFlags(["-w", "-UDEBUG"])]),
        // wimlib 1.14.5 (GPLv3+/LGPLv3+), vendored; see Sources/CWim/README.MUFFIN
        .target(name: "CWim", exclude: ["COPYING", "COPYING.GPLv3", "COPYING.LGPL", "README.MUFFIN"],
                cSettings: [.define("HAVE_CONFIG_H"), .define("BUILDING_WIMLIB"),
                            .headerSearchPath("."), .headerSearchPath("wimlib_include"),
                            .unsafeFlags(["-w"])]),
        // libext2fs subset (LGPLv2) from Rufus' src/ext2fs + MUFFIN glue (GPLv3); see Sources/CExt2/README.MUFFIN
        .target(name: "CExt2", exclude: ["COPYING.LIB", "README.MUFFIN"],
                cSettings: [.define("HAVE_CONFIG_H"), .headerSearchPath("."), .headerSearchPath("ext2fs"),
                            .unsafeFlags(["-w", "-UDEBUG"])]),
        .target(name: "MuffinCore", dependencies: ["CMuffin", "CNTFS", "CWim", "CExt2"], resources: [.copy("Resources")]),
        .executableTarget(name: "muffin", dependencies: ["MuffinCore"]),
        // UI strings: Rufus' translations (res/loc/rufus.loc), see scripts/import-rufus-loc.py
        .executableTarget(name: "MuffinApp", dependencies: ["MuffinCore"], resources: [.process("Resources")]),
        .testTarget(name: "MuffinCoreTests", dependencies: ["MuffinCore", "CMuffin", "CWim"]),
    ],
    swiftLanguageModes: [.v5]
)
