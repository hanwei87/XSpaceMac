import AppKit

/// 绘制 QSpace Pro 风格的矢量多窗格布局示意图（同时用于工具栏按钮、布局选择弹窗与工作区列表）
enum PaneLayoutIcon {
    static func image(for layout: PaneLayout, size: NSSize = NSSize(width: 18, height: 15),
                      template: Bool = true, tint: NSColor = .labelColor) -> NSImage {
        let image = NSImage(size: size, flipped: false) { bounds in
            let inset: CGFloat = 1.25
            let rect = bounds.insetBy(dx: inset, dy: inset)
            let radius: CGFloat = max(1.8, min(rect.width, rect.height) * 0.16)
            let lineWidth: CGFloat = max(1.15, min(size.width, size.height) * 0.075)

            let color = template ? NSColor.black : tint
            color.setStroke()

            let outer = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
            outer.lineWidth = lineWidth
            outer.stroke()

            let midX = rect.midX
            let midY = rect.midY
            let thirdW = rect.width / 3.0

            func line(_ p1: NSPoint, _ p2: NSPoint) {
                let path = NSBezierPath()
                path.move(to: p1)
                path.line(to: p2)
                path.lineWidth = lineWidth
                path.stroke()
            }

            switch layout {
            case .single:
                break
            case .twoColumns:
                line(NSPoint(x: midX, y: rect.minY), NSPoint(x: midX, y: rect.maxY))
            case .twoRows:
                line(NSPoint(x: rect.minX, y: midY), NSPoint(x: rect.maxX, y: midY))
            case .threeColumns:
                line(NSPoint(x: rect.minX + thirdW, y: rect.minY), NSPoint(x: rect.minX + thirdW, y: rect.maxY))
                line(NSPoint(x: rect.minX + thirdW * 2, y: rect.minY), NSPoint(x: rect.minX + thirdW * 2, y: rect.maxY))
            case .threeLeftOne:
                line(NSPoint(x: midX, y: rect.minY), NSPoint(x: midX, y: rect.maxY))
                line(NSPoint(x: midX, y: midY), NSPoint(x: rect.maxX, y: midY))
            case .threeLeftTwo:
                line(NSPoint(x: midX, y: rect.minY), NSPoint(x: midX, y: rect.maxY))
                line(NSPoint(x: rect.minX, y: midY), NSPoint(x: midX, y: midY))
            case .threeTopOne:
                line(NSPoint(x: rect.minX, y: midY), NSPoint(x: rect.maxX, y: midY))
                line(NSPoint(x: midX, y: rect.minY), NSPoint(x: midX, y: midY))
            case .threeBottomOne:
                line(NSPoint(x: rect.minX, y: midY), NSPoint(x: rect.maxX, y: midY))
                line(NSPoint(x: midX, y: midY), NSPoint(x: midX, y: rect.maxY))
            case .four:
                line(NSPoint(x: midX, y: rect.minY), NSPoint(x: midX, y: rect.maxY))
                line(NSPoint(x: rect.minX, y: midY), NSPoint(x: rect.maxX, y: midY))
            }
            return true
        }
        image.isTemplate = template
        return image
    }
}

/// 单个布局网格卡片按钮（带悬停态与当前选中高亮）
private final class LayoutGridButton: NSControl {
    let layoutMode: PaneLayout
    var isCurrentSelection: Bool = false { didSet { needsDisplay = true } }
    private var isHovered = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?
    var onSelect: ((PaneLayout) -> Void)?

    init(layout: PaneLayout, frame: NSRect) {
        self.layoutMode = layout
        super.init(frame: frame)
        wantsLayer = true
        toolTip = layout.title
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func mouseDown(with event: NSEvent) {
        onSelect?(layoutMode)
    }

    override func draw(_ dirtyRect: NSRect) {
        let bgRect = bounds.insetBy(dx: 2, dy: 2)
        let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: 8, yRadius: 8)
        if isCurrentSelection {
            NSColor.controlAccentColor.withAlphaComponent(0.18).setFill()
            bgPath.fill()
            NSColor.controlAccentColor.withAlphaComponent(0.75).setStroke()
            bgPath.lineWidth = 1.2
            bgPath.stroke()
        } else if isHovered {
            QSpaceTheme.hoverTabFill(in: self).setFill()
            bgPath.fill()
            QSpaceTheme.hairlineColor(in: self).setStroke()
            bgPath.lineWidth = 1
            bgPath.stroke()
        } else {
            NSColor.quaternaryLabelColor.withAlphaComponent(0.12).setFill()
            bgPath.fill()
        }

        let iconSize = NSSize(width: 34, height: 24)
        let tint = isCurrentSelection ? NSColor.controlAccentColor : NSColor.labelColor
        let icon = PaneLayoutIcon.image(for: layoutMode, size: iconSize, template: false, tint: tint)
        let iconRect = NSRect(
            x: (bounds.width - iconSize.width) / 2,
            y: bounds.height - iconSize.height - 10,
            width: iconSize.width,
            height: iconSize.height
        )
        icon.draw(in: iconRect)

        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: isCurrentSelection ? .semibold : .regular),
            .foregroundColor: isCurrentSelection ? NSColor.controlAccentColor : NSColor.secondaryLabelColor,
            .paragraphStyle: style
        ]
        let labelRect = NSRect(x: 4, y: 6, width: bounds.width - 8, height: 15)
        (layoutMode.title as NSString).draw(in: labelRect, withAttributes: attrs)
    }
}

/// QSpace Pro 风格的 3×3 窗格布局选择弹窗
final class LayoutPickerPopoverController: NSViewController {
    var currentLayout: PaneLayout
    var onSelectLayout: ((PaneLayout) -> Void)?
    private var buttons: [LayoutGridButton] = []

    init(currentLayout: PaneLayout) {
        self.currentLayout = currentLayout
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let cols = 3
        let rows = 3
        let cellW: CGFloat = 94
        let cellH: CGFloat = 58
        let gap: CGFloat = 6
        let pad: CGFloat = 12
        let headerH: CGFloat = 28

        let totalW = pad * 2 + CGFloat(cols) * cellW + CGFloat(cols - 1) * gap
        let totalH = pad * 2 + headerH + CGFloat(rows) * cellH + CGFloat(rows - 1) * gap

        let root = NSView(frame: NSRect(x: 0, y: 0, width: totalW, height: totalH))

        let title = NSTextField(labelWithString: L("多窗格布局"))
        title.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        title.textColor = .labelColor
        title.frame = NSRect(x: pad + 2, y: totalH - pad - 18, width: totalW - pad * 2, height: 18)
        root.addSubview(title)

        buttons.removeAll()
        for (idx, layout) in PaneLayout.allCases.enumerated() {
            let row = idx / cols
            let col = idx % cols
            let x = pad + CGFloat(col) * (cellW + gap)
            let y = totalH - pad - headerH - CGFloat(row + 1) * cellH - CGFloat(row) * gap
            let btn = LayoutGridButton(layout: layout, frame: NSRect(x: x, y: y, width: cellW, height: cellH))
            btn.isCurrentSelection = (layout == currentLayout)
            btn.onSelect = { [weak self] chosen in
                self?.currentLayout = chosen
                self?.buttons.forEach { $0.isCurrentSelection = ($0.layoutMode == chosen) }
                self?.onSelectLayout?(chosen)
            }
            root.addSubview(btn)
            buttons.append(btn)
        }
        view = root
    }
}
