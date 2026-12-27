import ProjectDescription

private let deploymentTargets: DeploymentTargets = .macOS("26.0")
private let destinations: Destinations = .macOS

let project = Project(
    name: "Open",
    options: .options(
        defaultKnownRegions: ["en"],
        developmentRegion: "en"
    ),
    settings: .settings(
        base: [
            "SWIFT_VERSION": "6.0",
            "MARKETING_VERSION": "0.1.0",
            "CURRENT_PROJECT_VERSION": "1",
            "CODE_SIGN_STYLE": "Automatic",
        ]
    ),
    targets: [
        .target(
            name: "Open",
            destinations: destinations,
            product: .app,
            bundleId: "art.aayush.Open",
            deploymentTargets: deploymentTargets,
            infoPlist: .file(path: "Open/Info.plist"),
            buildableFolders: ["Open/Sources"],
            entitlements: .file(path: "Open/Open.entitlements"),
            dependencies: [
                .target(name: "OpenKit"),
                .target(name: "OpenUI"),
            ],
            settings: .settings(
                base: [
                    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
                    "ENABLE_HARDENED_RUNTIME": "YES",
                    "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/../Frameworks",
                    "INFOPLIST_KEY_LSApplicationCategoryType": "public.app-category.utilities",
                ]
            )
        ),
        .target(
            name: "OpenKit",
            destinations: destinations,
            product: .staticFramework,
            bundleId: "art.aayush.OpenKit",
            deploymentTargets: deploymentTargets,
            infoPlist: .default,
            buildableFolders: ["OpenKit/Sources"],
            dependencies: [
                .external(name: "Dependencies"),
                .external(name: "DependenciesMacros"),
                .external(name: "Sharing"),
                .external(name: "IdentifiedCollections"),
                .external(name: "CasePaths"),
                .external(name: "SwiftNavigation"),
                .external(name: "Tagged"),
                .external(name: "IssueReporting"),
                .external(name: "KeyboardShortcuts"),
            ]
        ),
        .target(
            name: "OpenUI",
            destinations: destinations,
            product: .staticFramework,
            bundleId: "art.aayush.OpenUI",
            deploymentTargets: deploymentTargets,
            infoPlist: .default,
            buildableFolders: ["OpenUI/Sources"],
            dependencies: [
                .target(name: "OpenKit"),
                .external(name: "SwiftUINavigation"),
                .external(name: "Sharing"),
                .external(name: "KeyboardShortcuts"),
            ]
        ),
        .target(
            name: "OpenBench",
            destinations: destinations,
            product: .commandLineTool,
            bundleId: "art.aayush.OpenBench",
            deploymentTargets: deploymentTargets,
            infoPlist: .default,
            buildableFolders: ["OpenBench/Sources"],
            dependencies: [
                .target(name: "OpenKit"),
                .target(name: "OpenUI"),
            ]
        ),
        .target(
            name: "OpenKitTests",
            destinations: destinations,
            product: .unitTests,
            bundleId: "art.aayush.OpenKitTests",
            deploymentTargets: deploymentTargets,
            infoPlist: .default,
            buildableFolders: ["OpenKitTests"],
            dependencies: [
                .target(name: "OpenKit"),
                .external(name: "DependenciesTestSupport"),
                .external(name: "CustomDump"),
            ]
        ),
    ]
)
