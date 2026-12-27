import OpenKit
import SwiftUI

extension PrimaryAction {
    /// Short name for the button at the bottom of the panel.
    var title: LocalizedStringKey {
        switch self {
        case .openApp, .openSetting, .open: "Open"
        case .join: "Join"
        case .run: "Run"
        case .paste: "Paste"
        case .copy: "Copy"
        case .quit: "Quit"
        case .uninstall: "Uninstall"
        }
    }

    /// Full name for the actions panel.
    var menuTitle: LocalizedStringKey {
        switch self {
        case .openApp: "Open Application"
        case .openSetting: "Open in System Settings"
        case .run: "Run Command"
        case .quit: "Quit Process"
        case .uninstall: "Uninstall with Mole"
        case .open, .join, .paste, .copy: title
        }
    }
}
