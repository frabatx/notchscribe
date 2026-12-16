// swift-tools-version: 6.0
import PackageDescription

// The core build must not even resolve the model package. scripts/test-core.sh runs
// this graph in a scratch directory on a Mac, with only the shared sources present.
#if os(macOS)
let buildMac = Context.environment["NOTCHSCRIBE_CORE_ONLY"] != "1"
// Swift Testing ships in the Command Line Tools without its Foundation overlay.
let cltFrameworks = "/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
let testSwiftSettings: [SwiftSetting] = [
    .unsafeFlags(["-F", cltFrameworks, "-Xfrontend", "-disable-cross-import-overlays"])
]
let testLinkerSettings: [LinkerSetting] = [
    .unsafeFlags(["-F", cltFrameworks, "-Xlinker", "-rpath", "-Xlinker", cltFrameworks])
]
#else
let buildMac = false
let testSwiftSettings: [SwiftSetting] = []
let testLinkerSettings: [LinkerSetting] = []
#endif

let package = Package(
    name: "notchscribe",
    products: [
        .library(name: "EngineCore", targets: ["EngineCore"]),
        .library(name: "ApplicationCore", targets: ["ApplicationCore"]),
    ],
    targets: [
        .target(name: "EngineCore"),
        .target(name: "ApplicationCore", dependencies: ["EngineCore"]),
        // With the CLT alone 'swift test' builds but does not run the suites.
        .executableTarget(
            name: "engine-tests",
            dependencies: buildMac ? ["EngineCore", "ApplicationCore", "EngineMac", "WidgetFeed"] : ["EngineCore", "ApplicationCore"],
            path: "Tests/EngineTests",
            exclude: buildMac ? [] : ["Mac"],
            swiftSettings: testSwiftSettings,
            linkerSettings: testLinkerSettings
        ),
    ],
    swiftLanguageModes: [.v5]
)

#if os(macOS)
// Only the desktop targets need SpeechAnalyzer. The standalone tests use modern Foundation.
package.platforms = [buildMac ? .macOS("26.0") : .macOS(.v14)]
#endif

if buildMac {
    package.products += [
        .executable(name: "notchscribe-engine", targets: ["notchscribe-engine"]),
        .executable(name: "Notchscribe", targets: ["Notchscribe"]),
        .executable(name: "NotchscribeWidget", targets: ["NotchscribeWidget"]),
    ]
    package.dependencies = [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.17.7")
    ]
    package.targets += [
        .target(name: "EngineMac", dependencies: ["EngineCore", "ApplicationCore"]),
        // Only the engine process loads the speech models.
        .target(
            name: "MacSpeech",
            dependencies: ["EngineCore", .product(name: "FluidAudio", package: "FluidAudio")]
        ),
        .executableTarget(name: "notchscribe-engine", dependencies: ["EngineCore", "ApplicationCore", "EngineMac", "MacSpeech"]),
        // The notch app: records and hands the meeting package to the engine.
        // Its notch panel is hand-made: DynamicNotchKit needs SwiftUI macros that only ship with Xcode
        .executableTarget(name: "Notchscribe", dependencies: ["EngineCore", "ApplicationCore", "EngineMac", "WidgetFeed"], path: "Sources/NotchscribeApp"),
        // What the board widget shows and how it draws it: shared by the app (which writes the list and
        // draws it in `--istantanea`) and the widget, which lives in a sandbox and only reads the list
        .target(name: "WidgetFeed"),
        // The widget extension, built without Xcode (scripts/build-app.sh puts it in the app). The entry point is
        // the extensions' one, as Xcode sets it: with the default one the process starts and quits at once, and the
        // widget never shows in the gallery. The extensions' entry then calls `main`, the Widget's: SwiftPM names it
        // `<target>_main` with `main` as an alias, which the linker would drop as unused without -export_dynamic
        .executableTarget(
            name: "NotchscribeWidget",
            dependencies: ["WidgetFeed"],
            swiftSettings: [.unsafeFlags(["-application-extension"])],
            linkerSettings: [.unsafeFlags([
                "-Xlinker", "-application_extension", "-Xlinker", "-e", "-Xlinker", "_NSExtensionMain",
                "-Xlinker", "-export_dynamic",
            ])]
        ),
    ]
}
