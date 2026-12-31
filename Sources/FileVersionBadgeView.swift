import AppKit

final class FileVersionBadgeView: NSView {
    private struct Mark {
        let symbol: String
        let color: NSColor
        let foreground: NSColor
    }

    private static let gap: CGFloat = 2
    var diameter: CGFloat = 12 {
        didSet { if diameter != oldValue { needsDisplay = true } }
    }

    var badges: [FileVersionBadge] = [] {
        didSet {
            guard badges != oldValue else { return }
            let descriptions = badges.map(\.title).joined(separator: " · ")
            toolTip = descriptions.isEmpty ? nil : descriptions
            setAccessibilityLabel(descriptions)
            setAccessibilityValue(badges.map(\.symbol).joined(separator: " "))
            isHidden = badges.isEmpty
            needsDisplay = true
        }
    }

    var badgeSize: NSSize {
        guard !badges.isEmpty else { return .zero }
        return NSSize(width: diameter * CGFloat(badges.count) + Self.gap * CGFloat(badges.count - 1),
                      height: diameter)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !badges.isEmpty else { return }
        let gap = Self.gap
        let side = min(bounds.height, (bounds.width - gap * CGFloat(badges.count - 1)) / CGFloat(badges.count))
        guard side > 5 else { return }
        for (index, badge) in badges.enumerated() {
            let frame = NSRect(x: CGFloat(index) * (side + gap), y: bounds.midY - side / 2, width: side, height: side)
            let mark = Self.mark(for: badge.state)
            let inset = max(0.4, side * 0.04)
            let background = NSBezierPath(ovalIn: frame.insetBy(dx: inset, dy: inset))
            mark.color.setFill()
            background.fill()
            NSColor.controlBackgroundColor.setStroke()
            background.lineWidth = max(0.75, side * 0.075)
            background.stroke()

            let configuration = NSImage.SymbolConfiguration(pointSize: side * 0.54, weight: .bold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [mark.foreground]))
            if let image = NSImage(systemSymbolName: mark.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration) {
                let size = image.size
                image.draw(in: NSRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2,
                                      width: size.width, height: size.height))
            }
        }
    }

    private static func mark(for state: FileVersionState) -> Mark {
        let symbol: String
        let rgb: (CGFloat, CGFloat, CGFloat)
        switch state {
        case .clean:        symbol = "checkmark";                 rgb = (0.13, 0.52, 0.31)
        case .modified:     symbol = "exclamationmark";          rgb = (0.76, 0.21, 0.23)
        case .conflicted:   symbol = "exclamationmark.triangle"; rgb = (1.00, 0.76, 0.23)
        case .added:        symbol = "plus";                     rgb = (0.11, 0.41, 0.77)
        case .staged:       symbol = "arrow.up";                 rgb = (0.42, 0.28, 0.67)
        case .partlyStaged: symbol = "plusminus";                rgb = (0.67, 0.33, 0.08)
        case .removed:      symbol = "xmark";                    rgb = (0.49, 0.23, 0.30)
        case .ignored:      symbol = "minus";                    rgb = (0.45, 0.48, 0.55)
        case .untracked:    symbol = "questionmark";             rgb = (0.32, 0.38, 0.48)
        }
        let color = NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        return Mark(symbol: symbol, color: color, foreground: state == .conflicted ? .black : .white)
    }
}
