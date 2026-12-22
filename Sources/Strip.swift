import AppKit

let stripHeight: CGFloat = 22

/// Draws the usage line, dropping detail until it fits the width.
final class StripView: NSView {
    var state = UsageState() { didSet { needsDisplay = true } }
    var model: String? { didSet { if model != oldValue { needsDisplay = true } } }
    var style = BarStyle.dotted
    var theme = Theme() { didSet { needsDisplay = true } }
    var onClick: () -> Void = {}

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
    override func mouseDown(with event: NSEvent) { onClick() }

    private var dim: NSColor { theme.foreground.withAlphaComponent(0.6) }

    private func text(_ string: String, _ color: NSColor) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.font: Self.font, .foregroundColor: color])
    }

    private func color(_ percent: Double) -> NSColor {
        percent >= 90 ? theme.red : percent >= 70 ? theme.yellow : theme.green
    }

    private func bar(_ percent: Double) -> NSAttributedString {
        let (style, color) = (style, color(percent))
        let size = NSSize(width: 80, height: 9)
        let attachment = NSTextAttachment()
        attachment.image = NSImage(size: size, flipped: false) { box in
            drawBar(style, percent, color, in: box)
            return true
        }
        attachment.bounds = NSRect(origin: NSPoint(x: 0, y: -0.5), size: size)
        return NSAttributedString(attachment: attachment)
    }

    private func limitsText(bars: Bool, resets: Bool) -> NSAttributedString {
        let line = NSMutableAttributedString()
        for limit in state.limits {
            if line.length > 0 { line.append(text("   ·   ", dim)) }
            line.append(text("\(limit.name) ", theme.foreground))
            if bars && style != .none {
                line.append(bar(limit.percent))
                line.append(text(" ", dim))
            }
            line.append(text("\(Int(limit.percent.rounded()))%", color(limit.percent)))
            if resets && !limit.resets.isEmpty {
                line.append(text("  resets \(limit.resets)", dim))
            }
        }
        return line
    }

    override func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()

        let margin: CGFloat = 14
        var left = margin
        if let icon = Self.icon {
            let box = NSRect(x: left, y: (bounds.height - 13) / 2, width: 13, height: 13)
            icon.draw(in: box)
            left = box.maxX + 7
        }

        let updated = state.updatedText(Date())
        var right = text(updated, dim)
        if state.busy {
            right = text("refreshing…  \(updated)", dim)
        } else if let error = state.error {
            right = text("⚠ \(error)  \(updated)", theme.yellow)
        }
        func draw(_ string: NSAttributedString, x: CGFloat) {
            string.draw(at: NSPoint(x: x, y: (bounds.height - string.size().height) / 2))
        }
        if let model {
            let both = NSMutableAttributedString(attributedString: text(model, theme.foreground))
            both.append(text("   ·   ", dim))
            both.append(right)
            let plain = limitsText(bars: false, resets: false).size().width
            if left + plain + 16 + both.size().width + margin <= bounds.width { right = both }
        }
        let room = bounds.width - left - margin - right.size().width - 16
        let forms = [limitsText(bars: true, resets: true), limitsText(bars: true, resets: false),
                     limitsText(bars: false, resets: false)]
        if let line = forms.first(where: { $0.size().width <= room }) {
            draw(line, x: left)
        }
        draw(right, x: max(left, bounds.width - margin - right.size().width))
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
/// `windows` is ordered front to back. A window inside a larger one of the same app is taken for a dialog
/// or settings window, so the strip stays on the larger one.
func stripPlace(windows: [WindowInfo], terminals: Set<pid_t>, own: pid_t) -> StripPlace? {
    var above: [CGRect] = []
    let windows = windows.filter { $0.layer == 0 && $0.alpha > 0 && $0.pid != own }
    for (index, window) in windows.enumerated() {
        let frame = window.frame
        let isDialog = windows[(index + 1)...].contains {
            $0.pid == window.pid && $0.frame != frame && $0.frame.contains(frame)
        }
        if terminals.contains(window.pid) && frame.width >= 300 && frame.height >= 200 && !isDialog {
            let strip = CGRect(x: frame.minX, y: frame.maxY - stripHeight, width: frame.width, height: stripHeight)
            return above.contains { $0.intersects(strip) } ? nil : StripPlace(pid: window.pid, frame: strip)
        }
        above.append(frame)
    }
    return nil
}
