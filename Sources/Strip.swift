import AppKit

let stripHeight: CGFloat = 22

/// How much the strip shows. Each step down gives up one thing, so the limits and reset times stay longest.
struct Detail: Equatable {
    var extras = true  // pace marker, countdown and the breakdown on hover
    var sessions = true
    var replyDetail = true  // context size and effort
    var model = true
    var updated = true
    var resetsWord = true
    var barWidth: CGFloat = 80
    var unused = true  // limits for one model, at 0%
    var resets = true
    var bars = true

    static let steps: [Detail] = {
        var detail = Detail()
        var steps = [detail]
        let cuts: [(inout Detail) -> Void] = [
            { $0.extras = false }, { $0.sessions = false }, { $0.replyDetail = false }, { $0.model = false },
            { $0.updated = false }, { $0.resetsWord = false }, { $0.barWidth = 40 }, { $0.unused = false },
            { $0.resets = false }, { $0.bars = false },
        ]
        for cut in cuts {
            cut(&detail)
            steps.append(detail)
        }
        return steps
    }()
}

/// Draws the usage line, dropping detail until it fits the width.
final class StripView: NSView {
    var state = UsageState() { didSet { changed() } }
    var reply: Reply? { didSet { if reply != oldValue { changed() } } }
    var sessions: SessionCount? { didSet { if sessions != oldValue { changed() } } }
    var settings = Settings() { didSet { changed() } }
    var theme = Theme() { didSet { needsDisplay = true } }
    var onClick: () -> Void = {}
    var makeMenu: () -> NSMenu? = { nil }

    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    private static let icon: NSImage? = {
        // Rex ships a Claude glyph; fall back to the Claude app's icon.
        let icons = appURL(rexID)?.appendingPathComponent(
            "Contents/Resources/SuperBlockIcons_SuperBlockIcons.bundle")
        if let glyph = icons.flatMap(Bundle.init(url:))?.image(forResource: "block-glyph-claude") {
            // The glyph is a plain shape; paint it Claude orange.
            return NSImage(size: NSSize(width: 13, height: 13), flipped: false) { box in
                glyph.draw(in: box)
                NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1).setFill()
                box.fill(using: .sourceAtop)
                return true
            }
        }
        return appURL("com.anthropic.claudefordesktop").map { NSWorkspace.shared.icon(forFile: $0.path) }
    }()

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event) } else { onClick() }
    }
    override func menu(for event: NSEvent) -> NSMenu? { makeMenu() }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        changed()
    }

    /// Call when anything shown changes, including the time.
    func changed() {
        needsDisplay = true
        let tip = tip(Date())
        if toolTip != tip { toolTip = tip }
    }

    func tip(_ now: Date) -> String {
        let hint = "Click to refresh. Right-click for options."
        let showsMore = detail(for: bounds.width, now).extras && !state.breakdown.isEmpty
        return showsMore ? "\(state.breakdown)\n\n\(hint)" : "Claude plan usage. \(hint)"
    }

    private var dim: NSColor { theme.foreground.withAlphaComponent(0.6) }

    private func text(_ string: String, _ color: NSColor) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.font: Self.font, .foregroundColor: color])
    }

    private func color(_ percent: Double) -> NSColor {
        percent >= 90 ? theme.red : percent >= 70 ? theme.yellow : theme.green
    }

    private func bar(_ limit: Limit, _ detail: Detail, _ now: Date) -> NSAttributedString {
        let (style, color, marker) = (settings.bar, color(limit.percent), theme.foreground)
        let pace = detail.extras && settings.showsPace ? limit.elapsed(now) : nil
        let size = NSSize(width: detail.barWidth, height: 9)
        let attachment = NSTextAttachment()
        attachment.image = NSImage(size: size, flipped: false) { box in
            NSGraphicsContext.saveGraphicsState()
            drawBar(style, limit.percent, color, in: box)
            NSGraphicsContext.restoreGraphicsState()
            if let pace {
                marker.setFill()
                NSRect(x: paceX(pace, of: box.width), y: 0, width: 1.5, height: box.height).fill()
            }
            return true
        }
        attachment.bounds = NSRect(origin: NSPoint(x: 0, y: -0.5), size: size)
        return NSAttributedString(attachment: attachment)
    }

    private func limitsText(_ detail: Detail, _ now: Date) -> NSAttributedString {
        let line = NSMutableAttributedString()
        for limit in state.limits where detail.unused || !limit.isUnusedExtra {
            if line.length > 0 { line.append(text("   ·   ", dim)) }
            line.append(text("\(limit.name) ", theme.foreground))
            if detail.bars && settings.bar != .none {
                line.append(bar(limit, detail, now))
                line.append(text(" ", dim))
            }
            line.append(text("\(Int(limit.percent.rounded()))%", color(limit.percent)))
            if detail.resets && !limit.resets.isEmpty {
                line.append(text(detail.resetsWord ? "  resets \(limit.resets)" : "  \(limit.resets)", dim))
                if detail.extras, settings.showsCountdown, let left = limit.countdown(now) {
                    line.append(text(" (\(left))", dim))
                }
            }
        }
        return line
    }

    /// The right side: sessions, the last reply, and the update time or what went wrong.
    private func statusText(_ detail: Detail, _ now: Date, busy: Bool) -> NSAttributedString {
        let updated = state.updatedText(now)
        var parts: [NSAttributedString] = []
        if detail.sessions, settings.showsSessions, let sessions = sessions?.text {
            parts.append(text(sessions, dim))
        }
        if let reply {
            let words = reply.text(model: detail.model && settings.showsModel,
                                   effort: detail.replyDetail && settings.showsEffort,
                                   context: detail.replyDetail && settings.showsContext)
            if !words.isEmpty { parts.append(text(words, theme.foreground)) }
        }
        if busy {
            if detail.updated { parts.append(text("refreshing…", dim)) }
        } else if let error = state.error {
            parts.append(text(detail.updated ? "⚠ \(error)  \(updated)" : "⚠", theme.yellow))
        } else if detail.updated {
            parts.append(text(updated, dim))
        }
        let line = NSMutableAttributedString()
        for part in parts {
            if line.length > 0 { line.append(text("   ·   ", dim)) }
            line.append(part)
        }
        return line
    }

    private static let margin: CGFloat = 14
    private var left: CGFloat { Self.margin + (Self.icon == nil ? 0 : 20) }

    /// The most detail that fits in `width`. Ignores a running update, so the strip doesn't jump during one.
    func detail(for width: CGFloat, _ now: Date) -> Detail {
        Detail.steps.first { step in
            let status = statusText(step, now, busy: false).size().width
            let gap: CGFloat = status > 0 ? 16 : 0
            return left + limitsText(step, now).size().width + gap + status + Self.margin <= width
        } ?? Detail.steps.last!
    }

    override func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()
        if let icon = Self.icon {
            icon.draw(in: NSRect(x: Self.margin, y: (bounds.height - 13) / 2, width: 13, height: 13))
        }
        func draw(_ string: NSAttributedString, x: CGFloat) {
            string.draw(at: NSPoint(x: x, y: (bounds.height - string.size().height) / 2))
        }
        let now = Date()
        let detail = detail(for: bounds.width, now)
        let status = statusText(detail, now, busy: state.busy)
        draw(limitsText(detail, now), x: left)
        draw(status, x: max(left, bounds.width - Self.margin - status.size().width))
    }
}

func drawBar(_ style: BarStyle, _ percent: Double, _ color: NSColor, in box: NSRect) {
    let spent = filledWidth(percent, of: box.width)
    let faint = color.withAlphaComponent(0.25)
    switch style {
    case .dotted:  // solid for what was spent, dots like "░" for what is left
        color.setFill()
        NSRect(x: 0, y: 0, width: spent, height: box.height).fill()
        color.withAlphaComponent(0.6).setFill()
        for column in 0..<Int(box.width / 2) where CGFloat(column * 2) >= spent {
            for row in 0..<3 {
                let y = CGFloat(row * 3 + (column % 2 == 0 ? 0 : 1)) + 0.5
                NSRect(x: CGFloat(column * 2) + 0.5, y: y, width: 1, height: 1).fill()
            }
        }
    case .solid, .line:
        let height: CGFloat = style == .line ? 3 : box.height
        let track = NSRect(x: 0, y: (box.height - height) / 2, width: box.width, height: height)
        NSBezierPath(roundedRect: track, xRadius: 1.5, yRadius: 1.5).addClip()
        faint.setFill()
        track.fill()
        color.setFill()
        NSRect(x: 0, y: track.minY, width: spent, height: height).fill()
    case .blocks:
        let count = 10
        let step = box.width / CGFloat(count)
        let full = percent <= 0 ? 0 : percent >= 100 ? count
            : min(max(Int((percent / 100 * Double(count)).rounded()), 1), count - 1)
        for index in 0..<count {
            (index < full ? color : faint).setFill()
            NSRect(x: CGFloat(index) * step, y: 0, width: step - 2, height: box.height).fill()
        }
    case .none:
        break
    }
}

/// Where the pace marker goes: `elapsed` of the way along, and always inside the bar.
func paceX(_ elapsed: Double, of width: CGFloat) -> CGFloat {
    min(max((width * elapsed * 2).rounded() / 2, 0), width - 1.5)
}

/// The spent part of a bar, in whole dot columns. Any use shows, and only 100% looks full.
func filledWidth(_ percent: Double, of width: CGFloat) -> CGFloat {
    if percent <= 0 { return 0 }
    if percent >= 100 { return width }
    return min(max((width * percent / 100 / 2).rounded() * 2, 2), width - 2)
}

struct WindowInfo {
    var pid: pid_t
    var layer: Int
    var alpha: Double
    var frame: CGRect  // top-left origin, as the window server reports it
}

struct StripPlace: Equatable {
    var pid: pid_t  // the terminal it sits on
    var frame: CGRect
}

/// The strip's place on the frontmost terminal window, or nil if there is none or something covers it.
/// `windows` is ordered front to back.
func stripPlace(windows: [WindowInfo], terminals: Set<pid_t>, own: pid_t) -> StripPlace? {
    var above: [CGRect] = []
    for window in windows where window.layer == 0 && window.alpha > 0 && window.pid != own {
        let frame = window.frame
        if terminals.contains(window.pid) && frame.width >= 300 && frame.height >= 200 {
            let strip = CGRect(x: frame.minX, y: frame.maxY - stripHeight, width: frame.width, height: stripHeight)
            return above.contains { $0.intersects(strip) } ? nil : StripPlace(pid: window.pid, frame: strip)
        }
        above.append(frame)
    }
    return nil
}
