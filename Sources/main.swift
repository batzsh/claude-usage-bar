import AppKit

final class Controller: NSObject, NSApplicationDelegate {
    private let view = StripView()
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
    private let settings = Settings.load()
    private let tracker = ModelTracker()
    private var lastPlace: StripPlace?
    private var lastTerminal: pid_t?  // stays set while the strip is hidden
    private var movedAt = Date.distantPast

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.contentView = view
        view.style = settings.bar
        tracker.onChange = { [weak self] in self?.view.model = $0 }
        view.toolTip = "Claude plan usage. Click to refresh."
        view.onClick = { [weak self] in self?.refresh() }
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
                view.model = nil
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
        if settings.showsModel, let place {
            tracker.follow(place.pid, isRex: app(of: place) == rexID)
        }
        if place != nil && view.state.isDue(Date()) { refresh() }
        let delay = Date().timeIntervalSince(movedAt) < 1 ? 0.03 : 0.3
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.tick() }
    }

    private func app(of place: StripPlace) -> String? {
        NSRunningApplication(processIdentifier: place.pid)?.bundleIdentifier
    }

    private func refresh() {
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
    view.style = Settings.load().bar
    view.state.finish(Result { try fetchUsage() }, at: Date())
    let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: image)
    try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    exit(0)
}

let controller = Controller()
app.delegate = controller
app.run()
