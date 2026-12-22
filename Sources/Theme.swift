import AppKit

/// The strip's colors: Rex's own theme on Rex, and plain dark or light ones elsewhere.
struct Theme {
    var background = NSColor(srgbRed: 0.09, green: 0.10, blue: 0.13, alpha: 1)
    var foreground = NSColor(srgbRed: 0.85, green: 0.87, blue: 0.90, alpha: 1)
    var red = NSColor.systemRed
    var green = NSColor.systemGreen
    var yellow = NSColor.systemYellow

    private static let light = Theme(
        background: NSColor(srgbRed: 0.95, green: 0.95, blue: 0.96, alpha: 1),
        foreground: NSColor(srgbRed: 0.13, green: 0.14, blue: 0.16, alpha: 1),
        red: NSColor(srgbRed: 0.78, green: 0.16, blue: 0.16, alpha: 1),
        green: NSColor(srgbRed: 0.13, green: 0.50, blue: 0.22, alpha: 1),
        yellow: NSColor(srgbRed: 0.65, green: 0.42, blue: 0.00, alpha: 1))

    static func current(for app: String?) -> Theme {
        let systemDark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        return app == rexID ? rex(systemDark: systemDark) : systemDark ? Theme() : light
    }

    /// Rex has no API for this, so read its preferences and theme list. Anything missing keeps a default.
    private static func rex(systemDark: Bool) -> Theme {
        let settings = UserDefaults(suiteName: rexID)
        let appearance = settings?.string(forKey: "Workspace.appearance")
        let dark = appearance == "dark" || (appearance != "light" && systemDark)
        var theme = dark ? Theme() : light
        let file = "Contents/Resources/SuperUI_SuperDesignTokens.bundle/Contents/Resources/themes.json"
        guard let id = settings?.string(forKey: dark ? "Workspace.darkThemeID" : "Workspace.lightThemeID"),
              let url = appURL(rexID)?.appendingPathComponent(file),
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data),
              let source = find(id, in: json)?["source"] as? [String: Any] else { return theme }
        func set(_ target: WritableKeyPath<Theme, NSColor>, _ hex: Any?) {
            if let color = (hex as? String).flatMap(parseHex) { theme[keyPath: target] = color }
        }
        set(\.background, source["background"])
        set(\.foreground, source["foreground"])
        if let ansi = source["ansi"] as? [String], ansi.count > 3 {
            set(\.red, ansi[1])
            set(\.green, ansi[2])
            set(\.yellow, ansi[3])
        }
        return theme
    }

    private static func find(_ id: String, in json: Any) -> [String: Any]? {
        if let object = json as? [String: Any] {
            if object["id"] as? String == id { return object }
            return object.values.lazy.compactMap { find(id, in: $0) }.first
        }
        return (json as? [Any])?.lazy.compactMap { find(id, in: $0) }.first
    }
}

func parseHex(_ hex: String) -> NSColor? {
    guard hex.count == 7, hex.hasPrefix("#"), let value = Int(hex.dropFirst(), radix: 16) else { return nil }
    return NSColor(srgbRed: CGFloat(value >> 16) / 255, green: CGFloat(value >> 8 & 255) / 255,
                   blue: CGFloat(value & 255) / 255, alpha: 1)
}
