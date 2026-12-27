import AppKit
import CoreGraphics
import Dependencies
import DependenciesMacros
import IOKit.pwr_mgt

@DependencyClient
public struct CommandClient: Sendable {
    /// Every command, titled for the present state of the Mac.
    public var list: @MainActor @Sendable () -> [AppEntry] = { [] }
    /// Groups whose app is installed.
    public var groups: @MainActor @Sendable () -> [CommandGroup] = { [] }
    public var run: @MainActor @Sendable (_ command: Command) async -> Void
}

extension CommandClient: DependencyKey {
    public static var liveValue: Self {
        Self(
            list: { CommandRunner.shared.commands.map { $0.entry(isOn: CommandRunner.shared.isOn($0)) } },
            groups: { CommandRunner.shared.groups },
            run: { await CommandRunner.shared.run($0) }
        )
    }
}

extension CommandClient: TestDependencyKey {
    public static var testValue: Self { Self() }

    public static var noop: Self { Self(list: { [] }, groups: { [] }, run: { _ in }) }
}

public extension DependencyValues {
    var commandClient: CommandClient {
        get { self[CommandClient.self] }
        set { self[CommandClient.self] = newValue }
    }
}

@MainActor
private final class CommandRunner {
    static let shared = CommandRunner()

    private static let availabilityLifetime: TimeInterval = 60
    private static let loremIpsum = """
        Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna \
        aliqua. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat.
        """
    private var awakeAssertion: IOPMAssertionID?
    private var available: (date: Date, groups: [CommandGroup], commands: [Command])?
    private var colorSampler: NSColorSampler?

    var groups: [CommandGroup] { availability.groups }
    var commands: [Command] { availability.commands }

    /// Kept for a minute, because the panel asks each time it opens.
    private var availability: (date: Date, groups: [CommandGroup], commands: [Command]) {
        if let available, -available.date.timeIntervalSinceNow < Self.availabilityLifetime { return available }
        let groups = CommandGroup.allCases.filter { group in
            group.requiredApp.map { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil } ?? true
        }
        let commands = Command.allCases.filter { command in
            guard groups.contains(command.group) else { return false }
            switch command {
            case .imageWebP, .imageAVIF:
                guard case let .convert(type)? = command.imageChange else { return false }
                return ImageConverter.canWrite(type)
            default: return true
            }
        }
        let new = (date: Date(), groups: groups, commands: commands)
        available = new
        return new
    }

    func isOn(_ command: Command) -> Bool {
        switch command {
        case .keepAwake: awakeAssertion != nil
        case .toggleDesktopIcons: DesktopIcons.areVisible
        default: false
        }
    }

    func run(_ command: Command) async {
        if let link = command.link { return openLink(link) }
        if let change = command.imageChange { return await ImageConverter.run(change) }
        switch command {
        // `-p` saves with the folder, format and thumbnail set in the Screenshot app.
        case .captureArea: await capture("-p", "-i", "-s")
        case .captureWindow: await capture("-p", "-i", "-w")
        case .captureScreen: await capture("-p")
        case .copyArea: await capture("-c", "-i", "-s")
        case .copyWindow: await capture("-c", "-i", "-w")
        case .copyScreen: await capture("-c")
        case .recordScreen: record("display")
        case .recordWindow: record("window")
        case .recordArea: record("selection")
        case .toggleDarkMode: toggleDarkMode()
        case .toggleDesktopIcons: await toggleDesktopIcons()
        case .keepAwake: toggleKeepAwake()
        case .lockScreen: lockScreen()
        case .startScreenSaver: open("/System/Library/CoreServices/ScreenSaverEngine.app")
        case .sleepDisplays: launch("/usr/bin/pmset", "displaysleepnow")
        case .sleep: launch("/usr/bin/pmset", "sleepnow")
        case .emptyTrash: launch("/usr/bin/osascript", "-e", "tell application \"Finder\" to empty trash")
        case .confetti: Confetti.fire()
        case .pickColor: pickColor()
        case .loremIpsum: await SnippetInserter.insert(.init(kind: .clipboard, text: Self.loremIpsum))
        case .petalPaste: await useLastTranscription { await SnippetInserter.insert(.init(kind: .clipboard, text: $0)) }
        case .petalCopy: await useLastTranscription { HUD.copy($0) }
        default: break
        }
    }

    // MARK: Other apps

    private func openLink(_ url: URL) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.open(url, configuration: configuration, completionHandler: nil)
    }

    private func useLastTranscription(_ use: (String) async -> Void) async {
        guard let text = await Task.detached(operation: { PetalHistory().latest() }).value else {
            return HUD.show("No transcription found", symbol: "waveform.slash")
        }
        await use(text)
    }

    private func pickColor() {
        let sampler = NSColorSampler()
        colorSampler = sampler
        sampler.show { [weak self] color in
            MainActor.assumeIsolated {
                self?.colorSampler = nil
                guard let color = color?.usingColorSpace(.sRGB) else { return }
                let hex = [color.redComponent, color.greenComponent, color.blueComponent]
                    .map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("#\(hex)", forType: .string)
                HUD.show("Copied #\(hex)", symbol: "circle.fill", color: color)
            }
        }
    }

    // MARK: Screenshots

    private func capture(_ arguments: String...) async {
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else { return }
        // Leaves time for the panel to disappear from the picture.
        try? await Task.sleep(for: .milliseconds(150))
        launch("/usr/sbin/screencapture", arguments)
    }

    /// Opens Apple's capture toolbar, which reads the mode to preselect from its own preferences.
    private func record(_ style: String) {
        let domain = "com.apple.screencapture" as CFString
        CFPreferencesSetAppValue("style" as CFString, style as CFString, domain)
        CFPreferencesSetAppValue("video" as CFString, kCFBooleanTrue, domain)
        CFPreferencesAppSynchronize(domain)
        open("/System/Applications/Utilities/Screenshot.app")
    }

    // MARK: System

    /// Private, but unlike scripting System Events it needs no permission and acts at once.
    private func toggleDarkMode() {
        typealias Get = @convention(c) () -> Bool
        typealias Set = @convention(c) (Bool) -> Void
        let library = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
        guard let get = symbol("SLSGetAppearanceThemeLegacy", in: library, as: Get.self),
              let set = symbol("SLSSetAppearanceThemeLegacy", in: library, as: Set.self) else { return }
        set(!get())
    }

    private func lockScreen() {
        typealias Lock = @convention(c) () -> Int32
        let library = "/System/Library/PrivateFrameworks/login.framework/login"
        _ = symbol("SACLockScreenImmediate", in: library, as: Lock.self)?()
    }

    private func symbol<T>(_ name: String, in library: String, as type: T.Type) -> T? {
        guard let handle = dlopen(library, RTLD_LAZY), let address = dlsym(handle, name) else { return nil }
        return unsafeBitCast(address, to: type)
    }

    /// Finder reads the settings only when it starts. It is asked to quit, not killed, so it can
    /// refuse while it copies files; the settings then stay as they were.
    private func toggleDesktopIcons() async {
        let wereVisible = DesktopIcons.areVisible
        let previous = DesktopIcons.current
        DesktopIcons.set(wereVisible ? .hidden : .visible)
        for finder in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder") {
            finder.terminate()
            for _ in 0..<50 where !finder.isTerminated { try? await Task.sleep(for: .milliseconds(100)) }
            guard finder.isTerminated else { return DesktopIcons.set(previous) }
        }
        open("/System/Library/CoreServices/Finder.app", activates: false)
    }

    private func toggleKeepAwake() {
        if let assertion = awakeAssertion {
            IOPMAssertionRelease(assertion)
            awakeAssertion = nil
            return
        }
        var assertion = IOPMAssertionID(0)
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "Keep Mac Awake" as CFString, &assertion
        )
        if result == kIOReturnSuccess { awakeAssertion = assertion }
    }

    // MARK: Processes

    private func open(_ path: String, activates: Bool = true) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = activates
        NSWorkspace.shared.openApplication(at: URL(filePath: path), configuration: configuration, completionHandler: nil)
    }

    private func launch(_ path: String, _ arguments: String...) { launch(path, arguments) }

    private func launch(_ path: String, _ arguments: [String]) {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        try? process.run()
    }
}

/// Two settings hide desktop icons: Finder's own, and the one in System Settings.
@MainActor
private struct DesktopIcons {
    static let hidden = DesktopIcons(createsDesktop: false, hidesItems: nil)
    static let visible = DesktopIcons(createsDesktop: nil, hidesItems: false)

    private static let finder = "com.apple.finder" as CFString
    private static let createsDesktopKey = "CreateDesktop" as CFString
    private static let windowManager = "com.apple.WindowManager" as CFString
    private static let hidesItemsKey = "StandardHideDesktopIcons" as CFString

    var createsDesktop: Bool?
    /// `nil` leaves the setting alone.
    var hidesItems: Bool?

    static var current: DesktopIcons {
        CFPreferencesAppSynchronize(finder)
        CFPreferencesAppSynchronize(windowManager)
        return DesktopIcons(
            createsDesktop: (CFPreferencesCopyAppValue(createsDesktopKey, finder) as? NSNumber)?.boolValue,
            hidesItems: (CFPreferencesCopyAppValue(hidesItemsKey, windowManager) as? NSNumber)?.boolValue
        )
    }

    static var areVisible: Bool {
        let current = current
        return current.createsDesktop != false && current.hidesItems != true
    }

    static func set(_ new: DesktopIcons) {
        CFPreferencesSetAppValue(createsDesktopKey, new.createsDesktop.map { $0 as CFBoolean }, finder)
        CFPreferencesAppSynchronize(finder)
        guard let hidesItems = new.hidesItems else { return }
        CFPreferencesSetAppValue(hidesItemsKey, hidesItems as CFBoolean, windowManager)
        CFPreferencesAppSynchronize(windowManager)
    }
}

@MainActor
private enum Confetti {
    static func fire() {
        guard let screen = NSScreen.main else { return }
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        window.contentView = view

        let emitters = [CGFloat.pi / 3, .pi * 2 / 3].map { angle in
            let emitter = CAEmitterLayer()
            emitter.emitterPosition = CGPoint(x: angle < .pi / 2 ? 0 : view.bounds.width, y: 0)
            emitter.emitterCells = cells(angle: angle, height: view.bounds.height)
            emitter.beginTime = CACurrentMediaTime()
            view.layer?.addSublayer(emitter)
            return emitter
        }
        window.orderFrontRegardless()
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            emitters.forEach { $0.birthRate = 0 }
            try? await Task.sleep(for: .seconds(5))
            window.close()
        }
    }

    private static func cells(angle: CGFloat, height: CGFloat) -> [CAEmitterCell] {
        let gravity = height * 0.75
        let colors: [NSColor] = [.systemRed, .systemOrange, .systemYellow, .systemGreen, .systemBlue, .systemPurple, .systemPink]
        return colors.map { color in
            let cell = CAEmitterCell()
            cell.contents = piece
            cell.color = color.cgColor
            cell.birthRate = 90
            cell.lifetime = 5
            cell.velocity = sqrt(2 * gravity * height) * 0.85
            cell.velocityRange = cell.velocity * 0.5
            cell.emissionLongitude = angle
            cell.emissionRange = .pi / 7
            cell.yAcceleration = -gravity
            cell.spin = 4
            cell.spinRange = 8
            cell.scale = 0.5
            cell.scaleRange = 0.25
            return cell
        }
    }

    private static let piece: CGImage? = {
        let context = CGContext(
            data: nil, width: 16, height: 26, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        context?.setFillColor(.white)
        context?.fill(CGRect(x: 0, y: 0, width: 16, height: 26))
        return context?.makeImage()
    }()
}
