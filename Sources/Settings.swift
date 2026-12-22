import AppKit

let rexID = "com.superlogical.rex"

enum BarStyle: String, CaseIterable {
    case dotted, solid, blocks, line, none
}

/// The user's choices, from ~/.config/claude-usage-bar/settings, which install.sh writes.
struct Settings: Equatable {
    static let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/claude-usage-bar/settings")

    var bar = BarStyle.dotted
    var showsModel = false
    var showsEffort = false
    var showsContext = false
    var showsSessions = false
    var showsPace = true
    var showsCountdown = true
    var apps: Set<String> = [rexID, "com.mitchellh.ghostty", "com.googlecode.iterm2", "com.apple.Terminal"]

    /// The on/off choices, by their name in the file and in the menu.
    static let switches: [(name: String, title: String, path: WritableKeyPath<Settings, Bool>)] = [
        ("model", "Model", \.showsModel), ("effort", "Effort", \.showsEffort),
        ("context", "Context Size", \.showsContext), ("sessions", "Open Sessions", \.showsSessions),
        ("pace", "Pace Marker", \.showsPace), ("countdown", "Time Until Reset", \.showsCountdown),
    ]

    var showsReply: Bool { showsModel || showsEffort || showsContext }

    init() {}

    /// Reads "name = value" lines. "#" starts a comment; anything missing or unknown keeps its default.
    init(_ text: String) {
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.prefix { $0 != "#" }.split(separator: "=", maxSplits: 1)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            switch parts[0] {
            case "bar": bar = BarStyle(rawValue: parts[1]) ?? bar
            case "apps":
                let ids = parts[1].split { $0 == "," || $0 == " " }.map(String.init)
                if !ids.isEmpty { apps = Set(ids) }
            default:
                guard let path = Self.switches.first(where: { $0.name == parts[0] })?.path else { continue }
                if ["on", "yes", "true"].contains(parts[1]) { self[keyPath: path] = true }
                if ["off", "no", "false"].contains(parts[1]) { self[keyPath: path] = false }
            }
        }
    }

    /// `text` with one choice changed. Everything else the user wrote stays.
    static func replacing(_ name: String, with value: String, in text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        lines.removeAll { line in
            line.contains("=") && line.prefix { $0 != "=" }.trimmingCharacters(in: .whitespaces) == name
        }
        return (lines + ["\(name) = \(value)"]).joined(separator: "\n") + "\n"
    }

    static func save(_ name: String, _ value: String) throws {
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A file that exists but can't be read must not be replaced.
        let text = FileManager.default.fileExists(atPath: file.path) ? try String(contentsOf: file, encoding: .utf8) : ""
        try replacing(name, with: value, in: text).write(to: file, atomically: true, encoding: .utf8)
    }

    static func load() -> Settings {
        (try? String(contentsOf: file, encoding: .utf8)).map(Settings.init) ?? Settings()
    }
}

func appURL(_ bundleID: String) -> URL? {
    NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
}
