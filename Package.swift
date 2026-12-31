// swift-tools-version: 6.1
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
        .executable(name: "notchscribe-desktop-core", targets: ["notchscribe-desktop-core"]),
        .library(name: "EngineCore", targets: ["EngineCore"]),
        .library(name: "ApplicationCore", targets: ["ApplicationCore"]),
    ],
    targets: [
        .executableTarget(name: "notchscribe-desktop-core", dependencies: buildMac ? ["EngineCore", "ApplicationCore", "EngineMac"] : ["EngineCore", "ApplicationCore"], path: "src/desktop/bridge"),
        .target(name: "EngineCore", path: "src/core/engine"),
        .target(name: "ApplicationCore", dependencies: ["EngineCore"], path: "src/core/application"),
        // With the CLT alone 'swift test' builds but does not run the suites.
        .executableTarget(
            name: "engine-tests",
            dependencies: buildMac ? ["EngineCore", "ApplicationCore", "EngineMac", "WidgetFeed"] : ["EngineCore", "ApplicationCore"],
            path: buildMac ? "tests" : "tests/core",
            exclude: buildMac ? ["plugin", "desktop"] : [],
            sources: buildMac ? ["core", "macos"] : nil,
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
        .library(name: "StudioMenu", type: .dynamic, targets: ["StudioMenu"]),
        .executable(name: "notchscribe-engine", targets: ["notchscribe-engine"]),
        .executable(name: "Notchscribe", targets: ["Notchscribe"]),
        .executable(name: "NotchscribeWidget", targets: ["NotchscribeWidget"]),
    ]
    package.dependencies = [
        // Only ASR and diarization are used. Skip the prebuilt NeMo text-to-speech
        // normalizer, which also embeds paths from its upstream build machine.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.17.7", traits: [])
    ]
    package.targets += [
        // Official SwiftPM distribution, including the matching feed signing tools.
        .binaryTarget(
            name: "Sparkle",
            url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-for-Swift-Package-Manager.zip",
            checksum: "f5328479d1cc4474e22ee872b4bba05f1db736490aedf9edfa50cf07f98a6c15"
        ),
        .target(name: "EngineMac", dependencies: ["EngineCore", "ApplicationCore"], path: "src/macos/engine"),
        .target(name: "DesktopFixtures", dependencies: ["EngineMac"], path: "tests/desktop/ui",
                exclude: ["KanbanTests.cs", "MonitorTest.cs", "PreviewExport.cs", "ProcessAudioTests.cs", "ShellTests.cs",
                          "RecordingTest.cs", "SetupTests.cs", "SourceTests.cs", "StabilityTests.cs", "WindowsRecordingTests.cs"]),
        .target(name: "StudioMenu", dependencies: ["EngineCore", "ApplicationCore", "EngineMac", "DesktopFixtures"],
                path: "src/desktop/macos"),
        // Only the engine process loads the speech models.
        .target(
            name: "MacSpeech",
            dependencies: ["EngineCore", .product(name: "FluidAudio", package: "FluidAudio")],
            path: "src/macos/speech"
        ),
        .executableTarget(
            name: "notchscribe-engine",
            dependencies: ["EngineCore", "ApplicationCore", "EngineMac", "MacSpeech"],
            path: "src/macos/cli"
        ),
        .executableTarget(
            name: "Notchscribe",
            dependencies: ["EngineCore", "ApplicationCore", "EngineMac", "WidgetFeed", "Sparkle"],
            path: "src/macos/app",
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        // The app writes the feed and renders previews. The sandboxed widget only reads it.
        .target(name: "WidgetFeed", path: "src/macos/widget-feed"),
        // The widget extension, built without Xcode (scripts/build-app.sh puts it in the app). The entry point is
        // the extensions' one, as Xcode sets it: with the default one the process starts and quits at once, and the
        // widget never shows in the gallery. The extensions' entry then calls `main`, the Widget's: SwiftPM names it
        // `<target>_main` with `main` as an alias, which the linker would drop as unused without -export_dynamic
        .executableTarget(
            name: "NotchscribeWidget",
            dependencies: ["WidgetFeed"],
            path: "src/macos/widget",
            swiftSettings: [.unsafeFlags(["-application-extension"])],
            linkerSettings: [.unsafeFlags([
                "-Xlinker", "-application_extension", "-Xlinker", "-e", "-Xlinker", "_NSExtensionMain",
                "-Xlinker", "-export_dynamic",
            ])]
        ),
    ]
}
