import Foundation

/// Commands that are turned on and off together in Settings.
public enum CommandGroup: String, Codable, CaseIterable, Sendable {
    case screenshots, system, text, processes, colors, images, network, calendar, petal, cleanShot

    public var title: String {
        switch self {
        case .screenshots: "Screenshots"
        case .system: "System"
        case .text: "Emoji and Clipboard"
        case .processes: "Kill Process"
        case .colors: "Color Picker"
        case .images: "Image Conversion"
        case .network: "IP Location"
        case .calendar: "Calendar"
        case .petal: "Petal"
        case .cleanShot: "CleanShot X"
        }
    }

    public var summary: String {
        switch self {
        case .screenshots: "Capture or record an area, a window or the screen"
        case .system: "Dark mode, desktop icons, sleep, lock and Trash"
        case .text: "Paste emoji and text you copied"
        case .processes: "Find and quit running processes"
        case .colors: "Copy a color from anywhere on the screen"
        case .images: "Convert, scale and turn images"
        case .network: "Look up your own or another IP address"
        case .calendar: "See your next event and join meetings"
        case .petal: "Dictate, and paste past transcriptions"
        case .cleanShot: "Capture with CleanShot X"
        }
    }

    public var symbol: String {
        switch self {
        case .screenshots: "camera.viewfinder"
        case .system: "gearshape.fill"
        case .text: "face.smiling.fill"
        case .processes: "xmark.octagon.fill"
        case .colors: "eyedropper"
        case .images: "photo.fill"
        case .network: "network"
        case .calendar: "calendar"
        case .petal: "waveform"
        case .cleanShot: "camera.fill"
        }
    }

    /// The app that does the work. The group is offered only where that app is installed.
    public var requiredApp: String? {
        switch self {
        case .petal: "com.optimalapps.petal"
        case .cleanShot: "pl.maketheweb.cleanshotx"
        default: nil
        }
    }

    /// Shown with the commands of the group. `nil` for those that no app provides.
    var source: (name: String, iconURL: URL)? {
        switch self {
        case .screenshots: ("Screenshot", URL(filePath: "/System/Applications/Utilities/Screenshot.app"))
        case .calendar: ("Calendar", URL(filePath: "/System/Applications/Calendar.app"))
        case .petal: ("Petal", PetalHistory.app)
        case .cleanShot: ("CleanShot X", URL(filePath: "/Applications/CleanShot X.app"))
        default: nil
        }
    }

    /// CleanShot repeats most of the built-in captures, so it starts turned off.
    public static let initiallyDisabled: Set<String> = [cleanShot.rawValue]
}
