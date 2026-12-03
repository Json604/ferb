// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FERBNotch",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "FERBNotch", targets: ["FERBNotch"])],
    dependencies: [
        // Automatic updates (L34 Phase G). Pinned exactly; a bump is its own reviewed change.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.0"),
    ],
    targets: [
        .target(name: "NotchCore"),
        // The design kit (T-1369): the redesign lab's FerbKit, FERB.app's one set of tokens, motion, glass and controls.
        .target(name: "FerbKit"),
        .target(name: "AudioCapture"),
        .executableTarget(name: "FERBNotch", dependencies: ["NotchCore", "FerbKit", "AudioCapture",
                                                            .product(name: "Sparkle", package: "Sparkle")],
                          resources: [.copy("Resources/ferb-mark.svg"), .copy("Resources/Sounds")],
                          // The intro playground (Sources/FERBNotch/Playground, PLAYGROUND.md) is compiled into debug
                          // builds only: FERB.app is built release (scripts/build-app.sh) and carries none of it.
                          swiftSettings: [.define("FERB_PLAYGROUND", .when(configuration: .debug))]),
        // APP-728 with TEST-508: the undeclared-preference test reads a list the build made from the sources, never
        // the repository itself (Tools/SettingsKeyScan, Plugins/SettingsKeysPlugin)
        .executableTarget(name: "SettingsKeyScan", path: "Tools/SettingsKeyScan"),
        .plugin(name: "SettingsKeysPlugin", capability: .buildTool(), dependencies: ["SettingsKeyScan"],
                path: "Plugins/SettingsKeysPlugin"),
        .testTarget(name: "NotchCoreTests", dependencies: ["NotchCore", "FerbKit", "FERBNotch", "AudioCapture"],
                    // Archives as released builds saved them (APP-801, STORE-403), read from the test bundle
                    resources: [.copy("Fixtures")],
                    swiftSettings: [.define("FERB_PLAYGROUND", .when(configuration: .debug))],
                    plugins: ["SettingsKeysPlugin"])
    ],
    swiftLanguageModes: [.v5]
)
