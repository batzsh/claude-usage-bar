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
    var apps: Set<String> = [rexID, "com.mitchellh.ghostty", "com.googlecode.iterm2", "com.apple.Terminal"]

    init() {}

    /// Reads "name = value" lines. "#" starts a comment; anything missing or unknown keeps its default.
    init(_ text: String) {
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.prefix { $0 != "#" }.split(separator: "=", maxSplits: 1)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            switch parts[0] {
            case "bar": bar = BarStyle(rawValue: parts[1]) ?? bar
            case "model": showsModel = ["on", "yes", "true"].contains(parts[1])
            case "apps":
                let ids = parts[1].split { $0 == "," || $0 == " " }.map(String.init)
                if !ids.isEmpty { apps = Set(ids) }
            default: break
            }
        }
    }

    static func load() -> Settings {
        (try? String(contentsOf: file, encoding: .utf8)).map(Settings.init) ?? Settings()
    }
}

func appURL(_ bundleID: String) -> URL? {
    NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
}
