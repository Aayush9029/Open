// swift-tools-version: 6.0
import PackageDescription

#if TUIST
import ProjectDescription

// SwiftSyntax only runs inside macro plugins at build time and never ships in the app.
// Whole-module optimization compiles it on one core per architecture.
let macroToolTargets = [
    "SwiftBasicFormat",
    "SwiftCompilerPlugin",
    "SwiftCompilerPluginMessageHandling",
    "SwiftDiagnostics",
    "SwiftIfConfig",
    "SwiftOperators",
    "SwiftParser",
    "SwiftParserDiagnostics",
    "SwiftSyntax",
    "SwiftSyntaxBuilder",
    "SwiftSyntaxMacroExpansion",
    "SwiftSyntaxMacros",
]

let packageSettings = PackageSettings(
    productTypes: [
        "Dependencies": .staticFramework,
        "DependenciesMacros": .staticFramework,
        "Sharing": .staticFramework,
        "IdentifiedCollections": .staticFramework,
        "OrderedCollections": .staticFramework,
        "CasePaths": .staticFramework,
        "Tagged": .staticFramework,
        "IssueReporting": .staticFramework,
        "KeyboardShortcuts": .staticFramework,
    ],
    targetSettings: Dictionary(
        uniqueKeysWithValues: macroToolTargets.map {
            ($0, .settings(base: ["SWIFT_COMPILATION_MODE": "singlefile", "SWIFT_OPTIMIZATION_LEVEL": "-Onone"]))
        }
    )
)
#endif

let package = Package(
    name: "OpenDeps",
    dependencies: [
        .package(url: "https://github.com/pointfreeco/swift-dependencies", from: "1.17.2"),
        .package(url: "https://github.com/pointfreeco/swift-sharing", from: "2.10.1"),
        .package(url: "https://github.com/pointfreeco/swift-identified-collections", from: "1.1.1"),
        .package(url: "https://github.com/pointfreeco/swift-tagged", from: "0.10.0"),
        .package(url: "https://github.com/pointfreeco/swift-issue-reporting", from: "2.1.2"),
        .package(url: "https://github.com/pointfreeco/swift-custom-dump", from: "1.7.3"),
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", from: "3.1.0"),
    ]
)
