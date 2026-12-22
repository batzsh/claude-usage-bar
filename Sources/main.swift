import AppKit

final class Controller: NSObject, NSApplicationDelegate {
    private let view = StripView()
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
    private var settings = Settings.load()
    private let tracker = ModelTracker()
    private var lastPlace: StripPlace?
    private var lastTerminal: pid_t?  // stays set while the strip is hidden
    private var movedAt = Date.distantPast
    private var minute = 0
    private var countedAt = Date.distantPast
    private var counting = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.contentView = view
        panel.allowsToolTipsWhenApplicationIsInactive = true  // this app never becomes active
        view.settings = settings
        tracker.onChange = { [weak self] in self?.view.reply = $0 }
        view.onClick = { [weak self] in self?.refresh() }
        view.makeMenu = { [weak self] in self?.menu() }
        tick()
    }

    func applicationWillTerminate(_ notification: Notification) { tracker.stop() }

    private func findPlace() -> StripPlace? {
        let terminals = Set(NSWorkspace.shared.runningApplications
            .filter { settings.apps.contains($0.bundleIdentifier ?? "") }.map(\.processIdentifier))
        guard !terminals.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[CFString: Any]] else { return nil }
        let windows = list.compactMap { info -> WindowInfo? in
            guard let bounds = info[kCGWindowBounds] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds),
                  let pid = info[kCGWindowOwnerPID] as? pid_t else { return nil }
            return WindowInfo(pid: pid, layer: info[kCGWindowLayer] as? Int ?? 0,
                              alpha: info[kCGWindowAlpha] as? Double ?? 1, frame: frame)
        }
        return stripPlace(windows: windows, terminals: terminals, own: getpid())
    }

    /// Follows the terminal window: quickly while it moves, slowly otherwise.
    private func tick() {
        let place = findPlace()
        if place != lastPlace {
            if place?.pid != lastPlace?.pid {
                NSLog("strip %@", place.map { app(of: $0) ?? "?" } ?? "hidden")
            }
            if let place, place.pid != lastTerminal {
                lastTerminal = place.pid
                view.theme = .current(for: app(of: place))
                view.reply = nil
            }
            lastPlace = place
            movedAt = Date()
            if var frame = place?.frame, let primary = NSScreen.screens.first {
                frame.origin.y = primary.frame.height - frame.maxY  // to bottom-left origin
                panel.setFrame(frame, display: true)
                panel.orderFrontRegardless()
            } else {
                panel.orderOut(nil)
            }
        }
        if settings.showsReply, let place {
            tracker.follow(place.pid, isRex: app(of: place) == rexID)
        }
        if settings.showsSessions && place != nil { countOpenSessions() }
        // The countdown and pace marker move with the clock.
        let now = Int(Date().timeIntervalSince1970 / 60)
        if now != minute && place != nil {
            minute = now
            view.changed()
        }
        if place != nil && view.state.isDue(Date()) { refresh() }
        let delay = Date().timeIntervalSince(movedAt) < 1 ? 0.03 : 0.3
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.tick() }
    }

    private func app(of place: StripPlace) -> String? {
        NSRunningApplication(processIdentifier: place.pid)?.bundleIdentifier
    }

    private func countOpenSessions() {
        guard !counting, Date().timeIntervalSince(countedAt) >= 2 else { return }
        (counting, countedAt) = (true, Date())
        DispatchQueue.global().async {
            let count = countSessions()
            DispatchQueue.main.async {
                self.counting = false
                self.view.sessions = count
            }
        }
    }

    private func menu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ value: String? = nil, on: Bool = false, to menu: NSMenu) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = value
            item.state = on ? .on : .off
        }
        func submenu(_ title: String) -> NSMenu {
            let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: title)
            item.submenu = submenu
            return submenu
        }
        add("Refresh Now", #selector(refresh), to: menu)
        add("Copy Usage", #selector(copyUsage), to: menu)
        add("Open Usage Page", #selector(openUsagePage), to: menu)
        menu.addItem(.separator())
        let styles = submenu("Bar Style")
        for style in BarStyle.allCases {
            add(style.rawValue.capitalized, #selector(chooseStyle(_:)), style.rawValue, on: style == settings.bar,
                to: styles)
        }
        let shown = submenu("Show")
        for choice in Settings.switches {
            add(choice.title, #selector(toggle(_:)), choice.name, on: settings[keyPath: choice.path], to: shown)
        }
        return menu
    }

    @objc private func copyUsage() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(view.state.summary(Date()), forType: .string)
    }

    @objc private func openUsagePage() {
        NSWorkspace.shared.open(URL(string: "https://claude.ai/settings/usage")!)
    }

    @objc private func chooseStyle(_ item: NSMenuItem) {
        guard let name = item.representedObject as? String, let style = BarStyle(rawValue: name) else { return }
        settings.bar = style
        apply("bar", name)
    }

    @objc private func toggle(_ item: NSMenuItem) {
        guard let choice = Settings.switches.first(where: { $0.name == item.representedObject as? String }) else {
            return
        }
        settings[keyPath: choice.path].toggle()
        if !settings.showsReply { tracker.stop() }
        apply(choice.name, settings[keyPath: choice.path] ? "on" : "off")
    }

    private func apply(_ name: String, _ value: String) {
        view.settings = settings
        do { try Settings.save(name, value) } catch { NSLog("could not save settings: %@", "\(error)") }
    }

    @objc private func refresh() {
        guard !view.state.busy else { return }
        view.state.busy = true
        view.theme = .current(for: lastPlace.flatMap(app(of:)))  // picks up a theme change within one update
        DispatchQueue.global().async {
            let result = Result { try fetchUsage() }
            DispatchQueue.main.async {
                self.view.state.finish(result, at: Date())
                NSLog("usage %@", self.view.state.error ?? "updated")
            }
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

// `claude-usage-bar --snapshot FILE [WIDTH] [APP]` draws the strip to a PNG, to check its look.
if CommandLine.arguments.count > 2 && CommandLine.arguments[1] == "--snapshot" {
    let width = CommandLine.arguments.count > 3 ? Double(CommandLine.arguments[3]) ?? 1200 : 1200
    let view = StripView(frame: NSRect(x: 0, y: 0, width: width, height: stripHeight))
    view.theme = .current(for: CommandLine.arguments.dropFirst(4).first ?? rexID)
    view.settings = Settings.load()
    view.reply = ownReply()
    view.sessions = countSessions()
    view.state.finish(Result { try fetchUsage() }, at: Date())
    let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: image)
    try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    exit(0)
}

let controller = Controller()
app.delegate = controller
app.run()
