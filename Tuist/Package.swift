// swift-tools-version: 6.0
import PackageDescription

#if TUIST
import struct ProjectDescription.PackageSettings

let packageSettings = PackageSettings(
    productTypes: [
        "Dependencies": .staticFramework,
        "DependenciesMacros": .staticFramework,
        "Sharing": .staticFramework,
        "IdentifiedCollections": .staticFramework,
        "OrderedCollections": .staticFramework,
        "CasePaths": .staticFramework,
        "SwiftNavigation": .staticFramework,
        "SwiftUINavigation": .staticFramework,
        "Tagged": .staticFramework,
        "IssueReporting": .staticFramework,
        "XCTestDynamicOverlay": .staticFramework,
        "KeyboardShortcuts": .staticFramework,
    ]
)
#endif

let package = Package(
    name: "OpenDeps",
    dependencies: [
        .package(url: "https://github.com/pointfreeco/swift-dependencies", from: "1.14.1"),
        .package(url: "https://github.com/pointfreeco/swift-sharing", from: "2.9.1"),
        .package(url: "https://github.com/pointfreeco/swift-identified-collections", from: "1.1.1"),
        .package(url: "https://github.com/pointfreeco/swift-case-paths", from: "1.8.0"),
        .package(url: "https://github.com/pointfreeco/swift-navigation", from: "2.10.2"),
        .package(url: "https://github.com/pointfreeco/swift-tagged", from: "0.10.0"),
        .package(url: "https://github.com/pointfreeco/xctest-dynamic-overlay", from: "1.10.1"),
        .package(url: "https://github.com/pointfreeco/swift-custom-dump", from: "1.6.1"),
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", from: "3.0.1"),
    ]
)
