import Foundation
import AppKit

protocol SidebarDelegate: AnyObject {
    func sidebar(_ sidebar: SidebarViewController, didSelect url: URL)
    func sidebar(_ sidebar: SidebarViewController, didRequestOpenNAS mount: NASMount, inNewTab: Bool, inOtherPane: Bool)
    func sidebar(_ sidebar: SidebarViewController, didSelectWorkspace workspace: SavedWorkspace)
    func sidebarDidRequestSaveWorkspace(_ sidebar: SidebarViewController)
    func sidebar(_ sidebar: SidebarViewController, didUpdateWorkspace workspace: SavedWorkspace)
    func sidebar(_ sidebar: SidebarViewController, didRenameWorkspace workspace: SavedWorkspace)
    func sidebar(_ sidebar: SidebarViewController, didCopyStashedURLs urls: [URL], move: Bool)
    func sidebarCurrentURL(_ sidebar: SidebarViewController) -> URL
    func sidebarDidRequestAddBookmark(_ sidebar: SidebarViewController)
    func sidebarDidDropFiles(_ sidebar: SidebarViewController)
    func sidebarDidSelectRecents(_ sidebar: SidebarViewController)
    func sidebar(_ sidebar: SidebarViewController, didSelectTag tag: FinderTagItem)
}

    private enum SidebarMetrics {
        static let stashHeight: CGFloat = 114
        static let bottomBarHeight: CGFloat = 26
        static let capacityTrackHeight: CGFloat = 4
        static let ejectReserve: CGFloat = 16
    }

struct VolumeCapacity {
    let total: Int64
    let available: Int64

    var used: Int64 { total - available }
    var usedFraction: CGFloat { CGFloat(Double(used) / Double(total)) }

    private func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .decimal)
    }

    func summary(mode: SidebarCapacityMode) -> String {
        let percent = Double(usedFraction).formatted(.percent.precision(.fractionLength(0)))
        let amount = mode == .used ? format(used) : L("可用 \(format(available))")
        return "\(L("已用 \(percent)")) · \(amount)"
    }

    var details: String {
        [L("已用 \(format(used))"), L("可用 \(format(available))"), L("总容量 \(format(total))")].joined(separator: "\n")
    }
}

private final class CapacityBarView: NSView {
    var usedFraction: CGFloat = 0 { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2
        let track = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        NSColor.separatorColor.setFill()
        track.fill()

        guard usedFraction > 0 else { return }
        let fill = NSRect(x: 0, y: 0, width: max(radius, bounds.width * usedFraction), height: bounds.height)
            .intersection(bounds)
        NSColor.labelColor.setFill()
        NSBezierPath(roundedRect: fill, xRadius: radius, yRadius: radius).fill()
    }
}

/// 生成类似 QSpace Pro 侧边栏工作区的圆角实心小方块图标（当前工作区蓝色，其余浅灰）
private func workspaceBadgeIcon(active: Bool) -> NSImage {
    let size = NSSize(width: 14, height: 14)
    let img = NSImage(size: size, flipped: false) { _ in
        let rect = NSRect(x: 3, y: 3, width: 8, height: 8)
        let path = NSBezierPath(roundedRect: rect, xRadius: 2.2, yRadius: 2.2)
        let color = active ? NSColor.controlAccentColor : NSColor.tertiaryLabelColor
        color.setFill()
        path.fill()
        return true
    }
    img.isTemplate = false
    return img
}

/// 仿 QSpace Pro 左侧边栏顶部的常驻「暂存架」拖放区
final class SidebarStashView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    var onCopyToActivePane: (([URL]) -> Void)?
    var onMoveToActivePane: (([URL]) -> Void)?

    private let bottomHairline = NSView()
    private let emptyLabel = NSTextField(labelWithString: L("暂存架"))
    private let headerLabel = NSTextField(labelWithString: "")
    private let clearBtn = NSButton()
    private let scrollView = NSScrollView()
    private let tableView = SidebarStashTableView()
    private let copyBtn = NSButton()
    private let moveBtn = NSButton()
    private var isDropActive = false { didSet { updateVisuals() } }

    private var items: [URL] { StashManager.shared.items }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        registerForDraggedTypes([.fileURL])

        bottomHairline.wantsLayer = true
        addSubview(bottomHairline)

        emptyLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        emptyLabel.textColor = .tertiaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.isEditable = false
        emptyLabel.isSelectable = false
        addSubview(emptyLabel)

        headerLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        headerLabel.textColor = .secondaryLabelColor
        addSubview(headerLabel)

        clearBtn.title = L("清空")
        clearBtn.bezelStyle = .inline
        clearBtn.isBordered = false
        clearBtn.font = NSFont.systemFont(ofSize: 10.5)
        clearBtn.contentTintColor = .secondaryLabelColor
        clearBtn.target = self
        clearBtn.action = #selector(clearTapped)
        addSubview(clearBtn)

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("sidebarStash"))
        col.width = 140
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.rowHeight = 20
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.dataSource = self
        tableView.delegate = self
        tableView.onDropURLs = { urls in StashManager.shared.add(urls) }

        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.documentView = tableView
        addSubview(scrollView)

        copyBtn.title = L("复制")
        copyBtn.bezelStyle = .rounded
        copyBtn.controlSize = .mini
        copyBtn.target = self
        copyBtn.action = #selector(copyTapped)
        addSubview(copyBtn)

        moveBtn.title = L("移动")
        moveBtn.bezelStyle = .rounded
        moveBtn.controlSize = .mini
        moveBtn.target = self
        moveBtn.action = #selector(moveTapped)
        addSubview(moveBtn)

        toolTip = L("将任意窗格的文件拖到这里暂存，可跨目录一键复制/移动或拖出")
        NotificationCenter.default.addObserver(self, selector: #selector(reloadData), name: .xspaceStashChanged, object: nil)
        updateVisuals()
        reloadData()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { NotificationCenter.default.removeObserver(self) }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateVisuals()
    }

    private func updateVisuals() {
        let bg = isDropActive ? NSColor.controlAccentColor.withAlphaComponent(0.14) : NSColor.clear
        layer?.backgroundColor = QSpaceTheme.cgColor(bg, in: self)
        bottomHairline.layer?.backgroundColor = QSpaceTheme.cgColor(QSpaceTheme.hairlineColor(in: self), in: self)
    }

    @objc func reloadData() {
        let empty = items.isEmpty
        emptyLabel.isHidden = !empty
        headerLabel.isHidden = empty
        clearBtn.isHidden = empty
        scrollView.isHidden = empty
        copyBtn.isHidden = empty
        moveBtn.isHidden = empty
        headerLabel.stringValue = "\(L("暂存架")) (\(items.count))"
        tableView.reloadData()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        bottomHairline.frame = NSRect(x: 10, y: 0, width: max(0, w - 20), height: 1)
        emptyLabel.frame = NSRect(x: 8, y: floor((h - 18) / 2), width: max(0, w - 16), height: 18)

        headerLabel.frame = NSRect(x: 10, y: h - 20, width: max(40, w - 52), height: 15)
        clearBtn.frame = NSRect(x: w - 40, y: h - 21, width: 32, height: 16)

        let btnW = max(44, floor((w - 26) / 2))
        copyBtn.frame = NSRect(x: 10, y: 6, width: btnW, height: 18)
        moveBtn.frame = NSRect(x: 16 + btnW, y: 6, width: btnW, height: 18)

        scrollView.frame = NSRect(x: 6, y: 27, width: max(40, w - 12), height: max(20, h - 50))
        if let col = tableView.tableColumns.first {
            col.width = max(40, scrollView.bounds.width - 4)
        }
    }

    @objc private func clearTapped() { StashManager.shared.clear() }
    @objc private func copyTapped() { onCopyToActivePane?(items) }
    @objc private func moveTapped() { onMoveToActivePane?(items) }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        isDropActive = true
        return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { isDropActive = false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDropActive = false
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              !urls.isEmpty else { return false }
        StashManager.shared.add(urls)
        return true
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard items.indices.contains(row) else { return nil }
        return items[row] as NSURL
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let url = items[row]
        let cell = SidebarStashItemCell(frame: NSRect(x: 0, y: 0, width: tableColumn?.width ?? 140, height: 20))
        cell.configure(url: url)
        cell.onRemove = { StashManager.shared.remove(url) }
        return cell
    }
}

private final class SidebarStashTableView: NSTableView {
    var onDropURLs: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
        setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        setDraggingSourceOperationMask([.copy, .move], forLocal: false)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              !urls.isEmpty else { return false }
        onDropURLs?(urls)
        return true
    }
}

private final class SidebarStashItemCell: NSTableCellView {
    private let iconV = NSImageView()
    private let nameL = NSTextField(labelWithString: "")
    private let removeBtn = NSButton()
    var onRemove: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        iconV.imageScaling = .scaleProportionallyDown
        addSubview(iconV)

        nameL.font = NSFont.systemFont(ofSize: 11)
        nameL.textColor = .labelColor
        nameL.lineBreakMode = .byTruncatingMiddle
        addSubview(nameL)

        removeBtn.bezelStyle = .regularSquare
        removeBtn.isBordered = false
        removeBtn.image = Symbol.image("xmark")
        removeBtn.imagePosition = .imageOnly
        removeBtn.contentTintColor = .tertiaryLabelColor
        removeBtn.target = self
        removeBtn.action = #selector(removeTapped)
        addSubview(removeBtn)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(url: URL) {
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 14, height: 14)
        iconV.image = icon
        nameL.stringValue = QuickAccessItem.localizedDisplayName(for: url)
        toolTip = url.path
    }

    override func layout() {
        super.layout()
        iconV.frame = NSRect(x: 4, y: 3, width: 14, height: 14)
        removeBtn.frame = NSRect(x: bounds.width - 16, y: 3, width: 14, height: 14)
        nameL.frame = NSRect(x: 22, y: 2, width: max(20, bounds.width - 40), height: 16)
    }

    @objc private func removeTapped() { onRemove?() }
}

private final class SidebarCellView: NSTableCellView {
    let ejectButton = NSButton(frame: NSRect(x: 0, y: 0, width: SidebarMetrics.ejectReserve, height: 16))
    let chevronButton = NSButton(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
    private let capacityTrack = CapacityBarView(frame: .zero)
    private let capacityLabel = NSTextField(labelWithString: "")
    var onEject: (() -> Void)?
    var onToggleCollapse: (() -> Void)?
    var isHeaderRow = false
    var showsEject = false {
        didSet { ejectButton.isHidden = !showsEject; needsLayout = true }
    }
    var showsChevron = false {
        didSet { chevronButton.isHidden = !showsChevron; needsLayout = true }
    }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let icon = NSImageView(frame: NSRect(x: 10, y: 3, width: 16, height: 16))
        icon.imageScaling = .scaleProportionallyDown
        addSubview(icon)
        imageView = icon

        let text = NSTextField(labelWithString: "")
        text.frame = NSRect(x: 30, y: 3, width: 130, height: 18)
        text.lineBreakMode = .byTruncatingTail
        text.isEditable = false
        text.isSelectable = false
        addSubview(text)
        textField = text

        ejectButton.bezelStyle = .regularSquare
        ejectButton.isBordered = false
        ejectButton.image = Symbol.image("eject.fill", fallback: "NSActionTemplate")
        ejectButton.imagePosition = .imageOnly
        ejectButton.contentTintColor = .secondaryLabelColor
        ejectButton.toolTip = L("推出")
        ejectButton.target = self
        ejectButton.action = #selector(ejectTapped)
        ejectButton.isHidden = true
        addSubview(ejectButton)

        chevronButton.bezelStyle = .regularSquare
        chevronButton.isBordered = false
        chevronButton.imagePosition = .imageOnly
        chevronButton.contentTintColor = .secondaryLabelColor
        chevronButton.target = self
        chevronButton.action = #selector(toggleCollapseTapped)
        chevronButton.isHidden = true
        addSubview(chevronButton)

        capacityTrack.isHidden = true
        addSubview(capacityTrack)

        capacityLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        capacityLabel.textColor = .labelColor
        capacityLabel.lineBreakMode = .byTruncatingTail
        capacityLabel.isEditable = false
        capacityLabel.isSelectable = false
        capacityLabel.drawsBackground = false
        capacityLabel.isBezeled = false
        capacityLabel.isHidden = true
        addSubview(capacityLabel)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(image: NSImage?, title: String, header: Bool, eject: Bool,
                   emphasized: Bool = false,
                   iconTint: NSColor? = nil,
                   collapsible: Bool = false,
                   collapsed: Bool = false,
                   capacityText: String? = nil, capacityToolTip: String? = nil,
                   capacityUsed: CGFloat? = nil) {
        isHeaderRow = header
        imageView?.image = image
        imageView?.contentTintColor = iconTint
        imageView?.isHidden = header || image == nil
        textField?.stringValue = title
        showsEject = eject
        showsChevron = header && collapsible
        if showsChevron {
            let symbolName = collapsed ? "chevron.right" : "chevron.down"
            let cfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
            chevronButton.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg)
        }
        capacityLabel.isHidden = capacityText == nil
        capacityLabel.stringValue = capacityText ?? ""
        capacityLabel.setAccessibilityLabel(capacityText)
        capacityTrack.isHidden = capacityUsed == nil
        capacityTrack.usedFraction = capacityUsed ?? 0
        toolTip = capacityToolTip ?? title
        textField?.font = header
            ? NSFont.systemFont(ofSize: 11, weight: .semibold)
            : NSFont.systemFont(ofSize: 12.5, weight: emphasized ? .medium : .regular)
        textField?.textColor = header ? .secondaryLabelColor : .labelColor
        needsLayout = true
    }

    @objc private func ejectTapped() { onEject?() }
    @objc private func toggleCollapseTapped() { onToggleCollapse?() }

    override func layout() {
        super.layout()
        let width = bounds.width
        let h = bounds.height
        let iconX: CGFloat = 10
        let textX: CGFloat = isHeaderRow ? 10 : 31
        let hasSubtitle = !capacityLabel.isHidden
        let titleY = hasSubtitle ? h - 21 : floor((h - 17) / 2)
        imageView?.frame = NSRect(x: iconX, y: titleY, width: 16, height: 16)

        let reserve = SidebarMetrics.ejectReserve
        let rightPad: CGFloat = 8
        let rightSpace: CGFloat = (showsEject || showsChevron) ? reserve + 4 : 0
        let contentWidth = max(0, width - textX - rightPad)
        textField?.frame = NSRect(x: textX, y: titleY, width: max(0, contentWidth - rightSpace), height: 17)
        ejectButton.frame = NSRect(x: max(textX, width - reserve - rightPad), y: titleY, width: reserve, height: 16)
        chevronButton.frame = NSRect(x: max(textX, width - reserve - rightPad), y: floor((h - 16) / 2), width: 16, height: 16)
        if hasSubtitle {
            let barHeight = SidebarMetrics.capacityTrackHeight
            capacityLabel.frame = NSRect(x: textX, y: capacityTrack.isHidden ? 3 : 9, width: contentWidth, height: 15)
            capacityTrack.frame = NSRect(x: textX, y: 4, width: contentWidth, height: barHeight)
        }
    }
}

final class SidebarViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    weak var delegate: SidebarDelegate?

    private struct Entry {
        let title: String
        let url: URL?
        let icon: NSImage?
        let iconTint: NSColor?
        let isHeader: Bool
        let sectionKey: String?
        let isCollapsed: Bool
        let isBookmark: Bool
        let isRecents: Bool
        let tagItem: FinderTagItem?
        let canEject: Bool
        let nasMount: NASMount?
        let workspace: SavedWorkspace?
        let isActiveWorkspace: Bool
        let capacityText: String?
        let capacityToolTip: String?
        let capacityUsed: CGFloat?

        static func header(_ title: String, sectionKey: String? = nil, collapsed: Bool = false) -> Entry {
            Entry(title: title, url: nil, icon: nil, iconTint: nil, isHeader: true,
                  sectionKey: sectionKey, isCollapsed: collapsed,
                  isBookmark: false, isRecents: false, tagItem: nil, canEject: false,
                  nasMount: nil, workspace: nil, isActiveWorkspace: false,
                  capacityText: nil, capacityToolTip: nil, capacityUsed: nil)
        }

        static func item(_ title: String, _ url: URL?, _ icon: NSImage?,
                         iconTint: NSColor? = nil,
                         bookmark: Bool = false, recents: Bool = false,
                         tagItem: FinderTagItem? = nil,
                         ejectable: Bool = false,
                         nasMount: NASMount? = nil,
                         capacityText: String? = nil, capacityToolTip: String? = nil,
                         capacityUsed: CGFloat? = nil) -> Entry {
            Entry(title: title, url: url, icon: icon, iconTint: iconTint, isHeader: false,
                  sectionKey: nil, isCollapsed: false,
                  isBookmark: bookmark, isRecents: recents, tagItem: tagItem, canEject: ejectable,
                  nasMount: nasMount, workspace: nil, isActiveWorkspace: false,
                  capacityText: capacityText, capacityToolTip: capacityToolTip, capacityUsed: capacityUsed)
        }

        static func workspaceItem(_ ws: SavedWorkspace, active: Bool) -> Entry {
            Entry(title: ws.name, url: nil, icon: workspaceBadgeIcon(active: active), iconTint: nil, isHeader: false,
                  sectionKey: nil, isCollapsed: false,
                  isBookmark: false, isRecents: false, tagItem: nil, canEject: false,
                  nasMount: nil, workspace: ws, isActiveWorkspace: active,
                  capacityText: nil, capacityToolTip: nil, capacityUsed: nil)
        }
    }

    private let visualEffectView = NSVisualEffectView()
    private let bleedView = NSImageView()
    private let stashView = SidebarStashView()
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let bottomBar = NSView()
    private let bottomTopHairline = NSView()
    private let saveWorkspaceBtn = NSButton()
    private let moreSidebarBtn = NSButton()
    private var entries: [Entry] = []

    override func loadView() {
        visualEffectView.material = .sidebar
        visualEffectView.blendingMode = .behindWindow
        visualEffectView.state = .followsWindowActiveState
        visualEffectView.wantsLayer = true
        visualEffectView.layer?.masksToBounds = true
        view = visualEffectView
    }

    private static let activeBleedAlpha: CGFloat = 0.20
    private static let inactiveBleedAlpha: CGFloat = 0.10

    func setWorkspaceWallpaper(_ image: NSImage?, canvasSize: CGSize) {
        guard let image, canvasSize.width > 1, canvasSize.height > 1 else {
            bleedView.isHidden = true
            bleedView.image = nil
            return
        }
        bleedView.image = image
        bleedView.frame = NSRect(origin: .zero, size: canvasSize)
        bleedView.isHidden = false
        updateBleedAlpha()
    }

    private func updateBleedAlpha() {
        let active = view.window?.isKeyWindow ?? true
        bleedView.alphaValue = active ? Self.activeBleedAlpha : Self.inactiveBleedAlpha
    }

    @objc private func windowKeyStateChanged(_ note: Notification) {
        guard let window = note.object as? NSWindow, window === view.window else { return }
        updateBleedAlpha()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        bleedView.imageScaling = .scaleAxesIndependently
        bleedView.imageFrameStyle = .none
        bleedView.alphaValue = Self.activeBleedAlpha
        bleedView.isHidden = true
        view.addSubview(bleedView)

        NotificationCenter.default.addObserver(
            self, selector: #selector(windowKeyStateChanged(_:)),
            name: NSWindow.didBecomeKeyNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowKeyStateChanged(_:)),
            name: NSWindow.didResignKeyNotification, object: nil
        )

        // 顶部常驻「暂存架」区域（仿 QSpace Pro）
        stashView.onCopyToActivePane = { [weak self] urls in
            guard let self else { return }
            self.delegate?.sidebar(self, didCopyStashedURLs: urls, move: false)
        }
        stashView.onMoveToActivePane = { [weak self] urls in
            guard let self else { return }
            self.delegate?.sidebar(self, didCopyStashedURLs: urls, move: true)
        }
        view.addSubview(stashView)

        // 中部可滚动边栏（书签 / 服务器 / 位置 / 工作区）
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        view.addSubview(scrollView)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("sidebar"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.style = .sourceList
        tableView.backgroundColor = .clear
        tableView.rowHeight = 25
        tableView.intercellSpacing = NSSize(width: 0, height: 1)
        tableView.headerView = nil
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(clickRow)
        tableView.registerForDraggedTypes([.fileURL])
        scrollView.documentView = tableView

        // 底部紧凑工具条（仿 QSpace Pro 侧栏底部的快捷按钮与 ...）
        bottomBar.wantsLayer = true
        bottomTopHairline.wantsLayer = true
        bottomBar.addSubview(bottomTopHairline)

        saveWorkspaceBtn.bezelStyle = .regularSquare
        saveWorkspaceBtn.isBordered = false
        saveWorkspaceBtn.image = Symbol.image("square.grid.2x2.fill")
        saveWorkspaceBtn.imagePosition = .imageOnly
        saveWorkspaceBtn.contentTintColor = .secondaryLabelColor
        saveWorkspaceBtn.toolTip = L("保存当前布局为工作区")
        saveWorkspaceBtn.target = self
        saveWorkspaceBtn.action = #selector(saveWorkspaceTapped)
        bottomBar.addSubview(saveWorkspaceBtn)

        moreSidebarBtn.bezelStyle = .regularSquare
        moreSidebarBtn.isBordered = false
        moreSidebarBtn.image = Symbol.image("ellipsis")
        moreSidebarBtn.imagePosition = .imageOnly
        moreSidebarBtn.contentTintColor = .secondaryLabelColor
        moreSidebarBtn.toolTip = L("侧边栏快捷操作")
        moreSidebarBtn.target = self
        moreSidebarBtn.action = #selector(showSidebarBottomMenu(_:))
        bottomBar.addSubview(moreSidebarBtn)
        view.addSubview(bottomBar)

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceCenter.addObserver(self, selector: #selector(volumesChanged),
                                    name: NSWorkspace.didMountNotification, object: nil)
        workspaceCenter.addObserver(self, selector: #selector(volumesChanged),
                                    name: NSWorkspace.didUnmountNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(customPathsChanged),
                                               name: .xspaceCustomPathsChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(customPathsChanged),
                                               name: .xspaceBookmarksChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(capacityModeChanged),
                                               name: .xspaceSidebarCapacityModeChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(workspacesChanged),
                                               name: .xspaceWorkspacesChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appearanceChanged),
                                               name: .xspaceAppearanceModeChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(customPathsChanged),
                                               name: .xspaceFinderTagsChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(customPathsChanged),
                                               name: .xspaceSidebarConfigChanged, object: nil)
        rebuild()
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func volumesChanged() { DispatchQueue.main.async { [weak self] in self?.rebuild() } }
    @objc private func customPathsChanged() { DispatchQueue.main.async { [weak self] in self?.rebuild() } }
    @objc private func capacityModeChanged() { DispatchQueue.main.async { [weak self] in self?.rebuild() } }
    @objc private func workspacesChanged() { DispatchQueue.main.async { [weak self] in self?.rebuild() } }
    @objc private func appearanceChanged() {
        bottomTopHairline.layer?.backgroundColor = QSpaceTheme.cgColor(QSpaceTheme.hairlineColor(in: view), in: view)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let w = view.bounds.width
        let h = view.bounds.height
        let stashH = SidebarMetrics.stashHeight
        let bottomH = SidebarMetrics.bottomBarHeight

        stashView.frame = NSRect(x: 0, y: max(0, h - stashH), width: w, height: stashH)
        bottomBar.frame = NSRect(x: 0, y: 0, width: w, height: bottomH)
        bottomTopHairline.frame = NSRect(x: 0, y: bottomH - 1, width: w, height: 1)
        bottomTopHairline.layer?.backgroundColor = QSpaceTheme.cgColor(QSpaceTheme.hairlineColor(in: view), in: view)
        saveWorkspaceBtn.frame = NSRect(x: 8, y: 3, width: 22, height: 20)
        moreSidebarBtn.frame = NSRect(x: max(34, w - 30), y: 3, width: 22, height: 20)

        let listH = max(0, h - stashH - bottomH)
        scrollView.frame = NSRect(x: 0, y: bottomH, width: w, height: listH)
        tableView.sizeLastColumnToFit()
    }

    /// 获取原版 QSpace Pro 风格的彩色 macOS 系统文件夹/卷图标
    private func nativeIcon(for url: URL, fallbackSymbol: String = "folder") -> NSImage? {
        if FileManager.default.fileExists(atPath: url.path) {
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 16, height: 16)
            return icon
        }
        return Symbol.image(fallbackSymbol)
    }

    /// 访达风格边栏 SF Symbol（个人收藏用蓝色、位置用中性灰）
    private func finderSymbol(_ name: String, fallback: String = "folder") -> NSImage? {
        let cfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .regular)
        let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            ?? Symbol.image(fallback)
        img?.isTemplate = true
        return img
    }

    private func favoriteSymbol(for path: String, home: URL) -> NSImage? {
        let norm = AppSettings.bookmarkPath(path)
        if norm == AppSettings.bookmarkPath("/Applications") || norm == AppSettings.bookmarkPath("/System/Applications") {
            return finderSymbol("app.badge", fallback: "square.grid.2x2")
        }
        if norm == AppSettings.bookmarkPath(home.appendingPathComponent("Desktop").path) {
            return finderSymbol("macwindow", fallback: "folder")
        }
        if norm == AppSettings.bookmarkPath(home.appendingPathComponent("Downloads").path) {
            return finderSymbol("arrow.down.circle", fallback: "folder")
        }
        if norm == AppSettings.bookmarkPath(home.appendingPathComponent("Documents").path) {
            return finderSymbol("doc.text", fallback: "folder")
        }
        if norm == AppSettings.bookmarkPath(home.appendingPathComponent("Movies").path) {
            return finderSymbol("film", fallback: "folder")
        }
        if norm == AppSettings.bookmarkPath(home.appendingPathComponent("Music").path) {
            return finderSymbol("music.note", fallback: "folder")
        }
        if norm == AppSettings.bookmarkPath(home.appendingPathComponent("Pictures").path) {
            return finderSymbol("photo", fallback: "folder")
        }
        if norm == AppSettings.bookmarkPath(home.appendingPathComponent(".Trash").path) {
            return finderSymbol("trash", fallback: "trash")
        }
        if norm == AppSettings.bookmarkPath(home.path) {
            return finderSymbol("house", fallback: "folder")
        }
        return finderSymbol("folder")
    }

    func rebuild() {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let visibility = AppSettings.sidebarVisibility
        let collapsed = AppSettings.collapsedSidebarSections
        let favoriteTint = NSColor.controlAccentColor
        let locationTint = NSColor.secondaryLabelColor
        var list: [Entry] = []

        // 0. 顶部「最近使用」（与访达侧边栏一致）
        if visibility.showRecents {
            list.append(.item(L("最近使用"), nil, finderSymbol("clock", fallback: "clock"),
                              iconTint: favoriteTint, recents: true))
        }

        // 1. 「个人收藏」（参考访达：蓝色 SF Symbol 图标 + 收藏列表）
        if visibility.showFavorites {
            list.append(.header(L("个人收藏")))
            for item in AppSettings.quickAccessItems {
                let icon = favoriteSymbol(for: item.path, home: home)
                list.append(.item(item.displayTitle, item.url, icon, iconTint: favoriteTint, bookmark: true))
            }
        }

        // 2. 「位置」（可折叠：iCloud 云盘 / 个人主目录 / 本机磁盘 / 外置磁盘 / 服务器与 NAS / 废纸篓）
        let manager = NASManager.shared
        let nasMounts = AppSettings.nasMounts
        let nasMountRoot = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("XSpace/NASMounts", isDirectory: true).standardizedFileURL.path
        let configuredNASPaths: Set<String> = Set(nasMounts.compactMap {
            NASManager.shared.resolvedMountedPath(for: $0)?.precomposedStringWithCanonicalMapping
        })

        let mountedVolumes = (fm.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? [])
            .filter {
                let volNorm = $0.standardizedFileURL.path.precomposedStringWithCanonicalMapping
                return !volNorm.hasPrefix(nasMountRoot + "/") && !configuredNASPaths.contains(volNorm)
            }

        let iCloudURL = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        let hasICloud = visibility.showICloud && fm.fileExists(atPath: iCloudURL.path)
        let trashURL = home.appendingPathComponent(".Trash", isDirectory: true)
        let hasAnyLocation = hasICloud || visibility.showHome || visibility.showTrash
            || (visibility.showServers && !nasMounts.isEmpty)
            || ((visibility.showLocalDisks || visibility.showExternalDisks || visibility.showServers) && !mountedVolumes.isEmpty)

        if hasAnyLocation {
            let locationsCollapsed = collapsed.contains("locations")
            list.append(.header(L("位置"), sectionKey: "locations", collapsed: locationsCollapsed))
            if !locationsCollapsed {
                if hasICloud {
                    list.append(.item(L("iCloud 云盘"), iCloudURL, finderSymbol("icloud", fallback: "folder"),
                                      iconTint: locationTint))
                }
                if visibility.showHome {
                    list.append(.item(home.lastPathComponent, home, finderSymbol("house", fallback: "folder"),
                                      iconTint: locationTint))
                }
                let networkCapacities = manager.cachedNetworkCapacities()
                let mode = AppSettings.sidebarCapacityMode
                for volume in mountedVolumes {
                    let isNetVol = manager.isNetworkPath(volume.path)
                    let ejectable = isNetVol ? true : isEjectable(volume)
                    if isNetVol && !visibility.showServers { continue }
                    if !isNetVol && ejectable && !visibility.showExternalDisks { continue }
                    if !isNetVol && !ejectable && !visibility.showLocalDisks { continue }

                    let name = volume.path == "/" ? fm.displayName(atPath: "/") : (volume.lastPathComponent.isEmpty ? L("磁盘") : volume.lastPathComponent)
                    let capacity = isNetVol ? networkCapacities[AppSettings.bookmarkPath(volume.path)] : volumeCapacity(volume)
                    let symbolName = isNetVol ? "network" : (ejectable ? "externaldrive" : "internaldrive")
                    list.append(.item(name, volume, finderSymbol(symbolName, fallback: "internaldrive"),
                                      iconTint: locationTint,
                                      ejectable: ejectable,
                                      capacityText: capacity?.summary(mode: mode) ?? L("容量不可用"),
                                      capacityToolTip: capacity?.details, capacityUsed: capacity?.usedFraction))
                }
                if visibility.showServers {
                    for nas in nasMounts {
                        let mountedPath = manager.resolvedMountedPath(for: nas)
                        let mounted = mountedPath != nil
                        let url = URL(fileURLWithPath: mountedPath ?? manager.mountPath(for: nas), isDirectory: true)
                        let cleanName = nas.displayName.hasPrefix("NAS · ")
                            ? String(nas.displayName.dropFirst(6))
                            : nas.displayName
                        let capacity = mountedPath.flatMap { networkCapacities[AppSettings.bookmarkPath($0)] }
                        list.append(.item(cleanName, url,
                                          finderSymbol(mounted ? "externaldrive.connected.to.line.below" : "network", fallback: "network"),
                                          iconTint: locationTint,
                                          ejectable: mounted, nasMount: nas,
                                          capacityText: capacity?.summary(mode: mode) ?? L(mounted ? "容量不可用" : "未连接"),
                                          capacityToolTip: capacity?.details, capacityUsed: capacity?.usedFraction))
                    }
                }
                if visibility.showTrash {
                    list.append(.item(L("废纸篓"), trashURL, finderSymbol("trash", fallback: "trash"),
                                      iconTint: locationTint))
                }
            }
        }

        // 3. 「标签」（可折叠：展示在边栏中启用的颜色标签，点击按标签筛选文件）
        let visibleTags = AppSettings.finderTags.filter(\.showInSidebar)
        if visibility.showTags && !visibleTags.isEmpty {
            let tagsCollapsed = collapsed.contains("tags")
            list.append(.header(L("标签"), sectionKey: "tags", collapsed: tagsCollapsed))
            if !tagsCollapsed {
                for tag in visibleTags {
                    list.append(.item(tag.displayName, nil, tag.color.dotImage(diameter: 12),
                                      iconTint: nil, tagItem: tag))
                }
            }
        }

        entries = list
        tableView.reloadData()
    }

    private func toggleSectionCollapse(_ key: String) {
        var set = AppSettings.collapsedSidebarSections
        if set.contains(key) { set.remove(key) } else { set.insert(key) }
        AppSettings.collapsedSidebarSections = set
        rebuild()
    }

    private func volumeCapacity(_ url: URL) -> VolumeCapacity? {
        guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey]),
              let total = values.volumeTotalCapacity, total > 0,
              let available = values.volumeAvailableCapacity else { return nil }
        return VolumeCapacity(total: Int64(total), available: Int64(max(0, min(available, total))))
    }

    private func isEjectable(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        if path == "/" || path.hasPrefix("/System/Volumes/") { return false }
        if path.hasPrefix("/Volumes/") { return true }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else { return false }
        if let values = try? url.resourceValues(forKeys: [.volumeIsEjectableKey, .volumeIsRemovableKey]) {
            return (values.volumeIsEjectable ?? false) || (values.volumeIsRemovable ?? false)
        }
        return false
    }

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard row < entries.count else { return 25 }
        let entry = entries[row]
        if entry.isHeader { return 22 }
        if entry.capacityUsed != nil { return 47 }
        return entry.capacityText == nil ? 25 : 39
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < entries.count else { return nil }
        let entry = entries[row]
        let identifier = NSUserInterfaceItemIdentifier(entry.isHeader ? "header" : "entry")
        let cell = (tableView.makeView(withIdentifier: identifier, owner: self) as? SidebarCellView) ?? {
            let cell = SidebarCellView(frame: NSRect(x: 0, y: 0, width: 166, height: 25))
            cell.identifier = identifier
            return cell
        }()
        cell.configure(
            image: entry.icon,
            title: entry.title,
            header: entry.isHeader,
            eject: entry.canEject,
            emphasized: entry.isActiveWorkspace,
            iconTint: entry.iconTint,
            collapsible: entry.sectionKey != nil,
            collapsed: entry.isCollapsed,
            capacityText: entry.capacityText,
            capacityToolTip: entry.capacityToolTip,
            capacityUsed: entry.capacityUsed
        )
        cell.onEject = { [weak self] in
            guard let self else { return }
            let row = self.tableView.row(for: cell)
            guard row >= 0 else { return }
            self.ejectVolume(at: row)
        }
        cell.onToggleCollapse = { [weak self] in
            guard let self, let key = entry.sectionKey else { return }
            self.toggleSectionCollapse(key)
        }
        return cell
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        row < entries.count && !entries[row].isHeader
    }

    // MARK: - 拖放到侧边栏目录

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo,
                   proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        guard row >= 0, row < entries.count,
              !entries[row].isHeader, entries[row].workspace == nil,
              let url = entries[row].url else { return [] }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return [] }
        tableView.setDropRow(row, dropOperation: .on)
        return NSEvent.modifierFlags.contains(.option) ? .copy : .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo,
                   row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        guard row >= 0, row < entries.count, let url = entries[row].url else { return false }
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let dropped = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              !dropped.isEmpty else { return false }
        let trashPath = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").standardizedFileURL.path
        if url.standardizedFileURL.path == trashPath {
            FileOperations.trashItems(dropped)
        } else {
            let moving = !NSEvent.modifierFlags.contains(.option)
            let incoming = dropped.filter {
                $0.standardizedFileURL.path != url.standardizedFileURL.path &&
                $0.deletingLastPathComponent().standardizedFileURL.path != url.standardizedFileURL.path
            }
            guard !incoming.isEmpty else { return true }
            _ = FileOperations.copyItems(incoming, into: url, move: moving)
        }
        delegate?.sidebarDidDropFiles(self)
        return true
    }

    func tableView(_ tableView: NSTableView, menuFor tableColumn: NSTableColumn?, row: Int) -> NSMenu? {
        guard row >= 0, row < entries.count, !entries[row].isHeader else { return nil }
        let entry = entries[row]
        let menu = NSMenu()

        func add(_ title: String, _ action: Selector, object: Any? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = object
            menu.addItem(item)
        }

        if let ws = entry.workspace {
            add(L("切换到此工作区"), #selector(selectWorkspaceItem(_:)), object: ws)
            add(L("用当前布局覆盖更新"), #selector(updateWorkspaceItem(_:)), object: ws)
            add(L("重命名…"), #selector(renameWorkspaceItem(_:)), object: ws)
            menu.addItem(.separator())
            add(L("删除工作区"), #selector(deleteWorkspaceItem(_:)), object: ws)
            return menu
        }

        if let nas = entry.nasMount {
            add(L("在当前窗格打开"), #selector(openNASInActivePane(_:)), object: nas)
            add(L("在新标签页打开"), #selector(openNASInNewTab(_:)), object: nas)
            add(L("在其他窗格打开"), #selector(openNASInOtherPane(_:)), object: nas)
            if entry.canEject, let url = entry.url {
                menu.addItem(.separator())
                add(L("断开连接"), #selector(ejectMenuItem(_:)), object: url)
            }
            return menu
        }

        if entry.canEject, let url = entry.url {
            add(L("推出"), #selector(ejectMenuItem(_:)), object: url)
            menu.addItem(.separator())
        }
        if entry.isBookmark, let url = entry.url {
            add(L("移除书签"), #selector(removeBookmarkItem(_:)), object: url)
        }
        if let url = entry.url, FileOperations.isInTrash(url) {
            add(L("清倒废纸篓…"), #selector(emptyTrashMenuItem))
        }
        return menu.items.isEmpty ? nil : menu
    }

    @objc private func selectWorkspaceItem(_ sender: NSMenuItem) {
        guard let ws = sender.representedObject as? SavedWorkspace else { return }
        delegate?.sidebar(self, didSelectWorkspace: ws)
    }

    @objc private func updateWorkspaceItem(_ sender: NSMenuItem) {
        guard let ws = sender.representedObject as? SavedWorkspace else { return }
        delegate?.sidebar(self, didUpdateWorkspace: ws)
    }

    @objc private func renameWorkspaceItem(_ sender: NSMenuItem) {
        guard let ws = sender.representedObject as? SavedWorkspace else { return }
        delegate?.sidebar(self, didRenameWorkspace: ws)
    }

    @objc private func deleteWorkspaceItem(_ sender: NSMenuItem) {
        guard let ws = sender.representedObject as? SavedWorkspace else { return }
        WorkspaceManager.shared.delete(id: ws.id)
    }

    @objc private func openNASInActivePane(_ sender: NSMenuItem) {
        guard let nas = sender.representedObject as? NASMount else { return }
        delegate?.sidebar(self, didRequestOpenNAS: nas, inNewTab: false, inOtherPane: false)
    }

    @objc private func openNASInNewTab(_ sender: NSMenuItem) {
        guard let nas = sender.representedObject as? NASMount else { return }
        delegate?.sidebar(self, didRequestOpenNAS: nas, inNewTab: true, inOtherPane: false)
    }

    @objc private func openNASInOtherPane(_ sender: NSMenuItem) {
        guard let nas = sender.representedObject as? NASMount else { return }
        delegate?.sidebar(self, didRequestOpenNAS: nas, inNewTab: false, inOtherPane: true)
    }

    @objc private func clickRow() {
        let row = tableView.selectedRow
        guard row >= 0, row < entries.count else { return }
        let entry = entries[row]
        if entry.isHeader, let key = entry.sectionKey {
            toggleSectionCollapse(key)
        } else if entry.isRecents {
            delegate?.sidebarDidSelectRecents(self)
        } else if let tag = entry.tagItem {
            delegate?.sidebar(self, didSelectTag: tag)
        } else if let ws = entry.workspace {
            delegate?.sidebar(self, didSelectWorkspace: ws)
        } else if let nas = entry.nasMount {
            delegate?.sidebar(self, didRequestOpenNAS: nas, inNewTab: false, inOtherPane: false)
        } else if let url = entry.url {
            delegate?.sidebar(self, didSelect: url)
        }
    }

    @objc private func saveWorkspaceTapped() {
        delegate?.sidebarDidRequestSaveWorkspace(self)
    }

    @objc private func showSidebarBottomMenu(_ sender: NSButton) {
        let menu = NSMenu()
        menu.addItem(withTitle: L("保存当前布局为工作区…"), action: #selector(saveWorkspaceTapped), keyEquivalent: "").target = self
        menu.addItem(withTitle: L("添加当前文件夹为书签"), action: #selector(addBookmark), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: L("管理 NAS 与布局…"), action: #selector(openPreferencesAction), keyEquivalent: "").target = self
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func openPreferencesAction() {
        appDelegate.showPreferences()
    }

    private func ejectVolume(at row: Int) {
        guard row >= 0, row < entries.count, entries[row].canEject, let url = entries[row].url else { return }
        if let nas = entries[row].nasMount {
            NASManager.shared.unmount(nas)
        } else {
            do {
                try NSWorkspace.shared.unmountAndEjectDevice(at: url)
            } catch {
                Dialog.alert(title: L("推出失败"), message: L("无法推出“\(url.lastPathComponent)”：\(error.localizedDescription)"), window: view.window)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.rebuild() }
    }

    @objc private func ejectMenuItem(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL,
              let row = entries.firstIndex(where: { $0.url?.standardizedFileURL == url.standardizedFileURL && $0.canEject }) else { return }
        ejectVolume(at: row)
    }

    @objc func addBookmark() {
        delegate?.sidebarDidRequestAddBookmark(self)
    }

    @objc private func removeBookmarkItem(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        let previous = AppSettings.quickAccessItems
        AppSettings.removeQuickAccess(path: url.path)
        FileUndoStack.shared.record(L("移除个人收藏（\(url.lastPathComponent)）")) {
            AppSettings.quickAccessItems = previous
        }
    }

    @objc private func emptyTrashMenuItem() {
        appDelegate.emptyTrashWithConfirm()
    }
}
