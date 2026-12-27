import Foundation
import IdentifiedCollections
import Sharing

public extension URL {
    static let openSupportDirectory = URL.applicationSupportDirectory.appending(component: "Open")
}

public extension SharedKey where Self == FileStorageKey<IdentifiedArrayOf<AppEntry>>.Default {
    static var appIndex: Self {
        Self[
            .fileStorage(.openSupportDirectory.appending(component: "index.json")),
            default: []
        ]
    }
}

public extension SharedKey where Self == FileStorageKey<[String: LaunchStat]>.Default {
    static var launchStats: Self {
        Self[
            .fileStorage(.openSupportDirectory.appending(component: "stats.json")),
            default: [:]
        ]
    }
}

/// User-defined aliases keyed by bundle identifier, e.g. `["com.google.Chrome": ["browser", "gc"]]`.
public extension SharedKey where Self == FileStorageKey<[String: [String]]>.Default {
    static var appAliases: Self {
        Self[
            .fileStorage(.openSupportDirectory.appending(component: "aliases.json")),
            default: [:]
        ]
    }
}

/// Bundle identifiers the user hid from search results.
public extension SharedKey where Self == FileStorageKey<Set<String>>.Default {
    static var hiddenApps: Self {
        Self[
            .fileStorage(.openSupportDirectory.appending(component: "hidden.json")),
            default: []
        ]
    }
}

/// Raw values of the command groups turned off in Settings.
public extension SharedKey where Self == FileStorageKey<Set<String>>.Default {
    static var disabledCommandGroups: Self {
        Self[
            .fileStorage(.openSupportDirectory.appending(component: "disabled-commands.json")),
            default: CommandGroup.initiallyDisabled
        ]
    }
}

public extension SharedKey where Self == AppStorageKey<Bool>.Default {
    static var hasRequestedCalendarAccess: Self {
        Self[.appStorage("has_requested_calendar_access"), default: false]
    }

    static var hasLaunchedBefore: Self {
        Self[.appStorage("has_launched_before"), default: false]
    }

    static var hasRequestedMenuAccess: Self {
        Self[.appStorage("has_requested_menu_access"), default: false]
    }

    static var keepsClipboardHistory: Self {
        Self[.appStorage("keeps_clipboard_history"), default: true]
    }

    static var includeSystemApps: Self {
        Self[.appStorage("include_system_apps"), default: true]
    }
}
