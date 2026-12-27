/// What Return does with an entry.
public enum PrimaryAction: Sendable {
    case openApp, openSetting, open, join, run, paste, copy, quit, uninstall
}

public extension AppEntry {
    var primaryAction: PrimaryAction {
        if let command { return command.scope == nil ? .run : .open }
        if menuItem != nil { return .run }
        if snippet != nil { return .paste }
        switch item?.action {
        case .quit, .forceQuit: return .quit
        case .copy: return .copy
        case .uninstall: return .uninstall
        case .open: return item?.sourceName == ScopeItem.joinTitle ? .join : .open
        case nil: return isFolder ? .open : setting == nil ? .openApp : .openSetting
        }
    }
}
