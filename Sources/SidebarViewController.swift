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
}

    private enum SidebarMetrics {
        static let stashHeight: CGFloat = 114
        static let bottomBarHeight: CGFloat = 26
        static let capacityTrackWidth: CGFloat = 48
        static let capacityTrackHeight: CGFloat = 13
        static let ejectReserve: CGFloat = 16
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
        nameL.stringValue = url.lastPathComponent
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
    private let capacityTrack = NSView(frame: .zero)
    private let capacityFill = NSView(frame: .zero)
    private let capacityLabel = NSTextField(labelWithString: "")
    var onEject: (() -> Void)?
    var isHeaderRow = false
    var showsEject = false {
        didSet { ejectButton.isHidden = !showsEject; needsLayout = true }
    }
    var showsCapacity = false {
        didSet {
            capacityTrack.isHidden = !showsCapacity
            capacityLabel.isHidden = !showsCapacity
            needsLayout = true
        }
    }
    private var usedFraction: CGFloat = 0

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

        capacityTrack.wantsLayer = true
        capacityTrack.layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
        capacityTrack.layer?.cornerRadius = SidebarMetrics.capacityTrackHeight / 2
        capacityTrack.alphaValue = 0.5
        capacityFill.wantsLayer = true
        capacityFill.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        capacityFill.layer?.cornerRadius = SidebarMetrics.capacityTrackHeight / 2
        capacityTrack.addSubview(capacityFill)
        capacityTrack.isHidden = true
        addSubview(capacityTrack)

        capacityLabel.font = NSFont.boldSystemFont(ofSize: 8.5)
        capacityLabel.textColor = .white
        capacityLabel.alignment = .center
        capacityLabel.lineBreakMode = .byClipping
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
                   capacityText: String? = nil, capacityToolTip: String? = nil,
                   capacityUsed: CGFloat = 0) {
        isHeaderRow = header
        imageView?.image = image
        imageView?.isHidden = header || image == nil
        textField?.stringValue = title
        showsEject = eject
        if let text = capacityText {
            showsCapacity = true
            usedFraction = max(0, min(1, capacityUsed))
            capacityLabel.stringValue = text.uppercased()
            capacityLabel.toolTip = capacityToolTip ?? text
        } else {
            showsCapacity = false
        }
        textField?.font = header
            ? NSFont.systemFont(ofSize: 10.5, weight: .semibold)
            : NSFont.systemFont(ofSize: 12.5, weight: emphasized ? .medium : .regular)
        textField?.textColor = header ? .secondaryLabelColor : .labelColor
        needsLayout = true
    }

    @objc private func ejectTapped() { onEject?() }

    override func layout() {
        super.layout()
        let width = bounds.width
        let h = bounds.height
        let iconX: CGFloat = 10
        let textX: CGFloat = isHeaderRow ? 10 : 31
        imageView?.frame = NSRect(x: iconX, y: floor((h - 16) / 2), width: 16, height: 16)

        let trackWidth = showsCapacity ? SidebarMetrics.capacityTrackWidth : 0
        let reserve = SidebarMetrics.ejectReserve
        let rightPad: CGFloat = 8
        let ejectSpace: CGFloat = showsEject ? reserve + 4 : 0
        let rightInset: CGFloat = showsCapacity
            ? rightPad + ejectSpace + trackWidth + 6
            : (showsEject ? rightPad + reserve + 4 : 8)
        textField?.frame = NSRect(x: textX, y: floor((h - 17) / 2), width: max(36, width - textX - rightInset), height: 17)
        ejectButton.frame = NSRect(x: max(textX, width - reserve - rightPad), y: floor((h - 14) / 2), width: reserve, height: 14)
        if showsCapacity {
            let trackX = max(textX, width - trackWidth - rightPad - ejectSpace)
            let trackY = floor((h - SidebarMetrics.capacityTrackHeight) / 2)
            capacityTrack.frame = NSRect(x: trackX, y: trackY, width: trackWidth, height: SidebarMetrics.capacityTrackHeight)
            capacityFill.frame = NSRect(x: 0, y: 0, width: usedFraction * trackWidth, height: SidebarMetrics.capacityTrackHeight)
            capacityLabel.frame = NSRect(x: trackX, y: trackY, width: trackWidth, height: SidebarMetrics.capacityTrackHeight)
        }
    }
}

final class SidebarViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    weak var delegate: SidebarDelegate?

    private struct Entry {
        let title: String
        let url: URL?
        let icon: NSImage?
        let isHeader: Bool
        let isQuickAccess: Bool
        let isBookmark: Bool
        let canEject: Bool
        let nasMount: NASMount?
        let workspace: SavedWorkspace?
        let isActiveWorkspace: Bool
        let capacityText: String?
        let capacityToolTip: String?
        let capacityUsed: CGFloat

        static func header(_ title: String) -> Entry {
            Entry(title: title, url: nil, icon: nil, isHeader: true,
                  isQuickAccess: false, isBookmark: false, canEject: false,
                  nasMount: nil, workspace: nil, isActiveWorkspace: false,
                  capacityText: nil, capacityToolTip: nil, capacityUsed: 0)
        }

        static func item(_ title: String, _ url: URL, _ icon: NSImage?,
                         quickAccess: Bool = false, bookmark: Bool = false, ejectable: Bool = false,
                         nasMount: NASMount? = nil,
                         capacityText: String? = nil, capacityToolTip: String? = nil,
                         capacityUsed: CGFloat = 0) -> Entry {
            Entry(title: title, url: url, icon: icon, isHeader: false,
                  isQuickAccess: quickAccess, isBookmark: bookmark, canEject: ejectable,
                  nasMount: nasMount, workspace: nil, isActiveWorkspace: false,
                  capacityText: capacityText, capacityToolTip: capacityToolTip, capacityUsed: capacityUsed)
        }

        static func workspaceItem(_ ws: SavedWorkspace, active: Bool) -> Entry {
            Entry(title: ws.name, url: nil, icon: workspaceBadgeIcon(active: active), isHeader: false,
                  isQuickAccess: false, isBookmark: false, canEject: false,
                  nasMount: nil, workspace: ws, isActiveWorkspace: active,
                  capacityText: nil, capacityToolTip: nil, capacityUsed: 0)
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
        NotificationCenter.default.addObserver(self, selector: #selector(capacityModeChanged),
                                               name: .xspaceSidebarCapacityModeChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(workspacesChanged),
                                               name: .xspaceWorkspacesChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appearanceChanged),
                                               name: .xspaceAppearanceModeChanged, object: nil)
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

    func rebuild() {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var list: [Entry] = []

        // 1. 「书签」：使用 macOS 彩色系统目录图标（与 QSpace Pro 一致：桌面/下载/文稿/影片/音乐/图片/个人/应用程序/废纸篓 + 用户书签）
        list.append(.header(L("书签")))
        var seenPaths = Set<String>()

        func appendBookmarkFolder(title: String, url: URL, quickAccess: Bool = true, bookmark: Bool = false) {
            let norm = url.standardizedFileURL.path
            guard !seenPaths.contains(norm) else { return }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: norm, isDirectory: &isDir), isDir.boolValue else { return }
            seenPaths.insert(norm)
            list.append(.item(title, url, nativeIcon(for: url), quickAccess: quickAccess, bookmark: bookmark))
        }

        let standardBookmarks: [(String, URL)] = [
            (L("桌面"), fm.urls(for: .desktopDirectory, in: .userDomainMask).first ?? home.appendingPathComponent("Desktop")),
            (L("下载"), fm.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? home.appendingPathComponent("Downloads")),
            (L("文稿"), fm.urls(for: .documentDirectory, in: .userDomainMask).first ?? home.appendingPathComponent("Documents")),
            (L("影片"), fm.urls(for: .moviesDirectory, in: .userDomainMask).first ?? home.appendingPathComponent("Movies")),
            (L("音乐"), fm.urls(for: .musicDirectory, in: .userDomainMask).first ?? home.appendingPathComponent("Music")),
            (L("图片"), fm.urls(for: .picturesDirectory, in: .userDomainMask).first ?? home.appendingPathComponent("Pictures")),
            (home.lastPathComponent, home),
            (L("应用程序"), URL(fileURLWithPath: "/Applications"))
        ]
        for (title, url) in standardBookmarks {
            appendBookmarkFolder(title: title, url: url, quickAccess: false)
        }
        // 追加用户自定义的快速访问项与书签
        for item in AppSettings.quickAccessItems {
            appendBookmarkFolder(title: L(item.title.isEmpty ? item.url.lastPathComponent : item.title),
                                 url: item.url, quickAccess: true)
        }
        for url in AppSettings.bookmarks {
            appendBookmarkFolder(title: url.lastPathComponent, url: url, quickAccess: false, bookmark: true)
        }
        let trashURL = home.appendingPathComponent(".Trash")
        let trashIcon = NSWorkspace.shared.icon(forFileType: NSFileTypeForHFSTypeCode(OSType(kTrashIcon)))
        trashIcon.size = NSSize(width: 16, height: 16)
        list.append(.item(L("废纸篓"), trashURL, trashIcon))

        // 2. 「服务器」：已配置的 NAS 共享 + 外部/本地卷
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

        if !nasMounts.isEmpty || !mountedVolumes.isEmpty {
            list.append(.header(L("服务器")))
            let manager = NASManager.shared
            for nas in nasMounts {
                let mountedPath = manager.resolvedMountedPath(for: nas)
                let mounted = mountedPath != nil
                let url = URL(fileURLWithPath: mountedPath ?? manager.mountPath(for: nas), isDirectory: true)
                let cleanName = nas.displayName.hasPrefix("NAS · ")
                    ? String(nas.displayName.dropFirst(6))
                    : nas.displayName
                let title = cleanName
                let icon: NSImage?
                if mounted {
                    // 绝不在主线程对网络挂载点调用 fileExists / icon(forFile:)，防止 NAS 离线时卡死主线程
                    let serverIcon = NSWorkspace.shared.icon(forFileType: NSFileTypeForHFSTypeCode(OSType(kGenericFileServerIcon)))
                    serverIcon.size = NSSize(width: 16, height: 16)
                    icon = serverIcon
                } else {
                    icon = Symbol.image("network", fallback: "externaldrive")
                }
                list.append(.item(title, url, icon, ejectable: mounted, nasMount: nas))
            }
            for volume in mountedVolumes {
                let isNetVol = manager.isNetworkPath(volume.path)
                let name = volume.path == "/" ? fm.displayName(atPath: "/") : (volume.lastPathComponent.isEmpty ? L("磁盘") : volume.lastPathComponent)
                let ejectable = isNetVol ? true : isEjectable(volume)
                let capacity = isNetVol ? nil : volumeCapacity(volume)
                let showUsed = AppSettings.sidebarCapacityMode == .used
                let capacityText = capacity.map { showUsed ? $0.usedText : $0.availableText }
                let capacityToolTip = capacityText.map { showUsed ? L("已使用 \($0)") : L("剩余可用 \($0)") }
                let volIcon: NSImage?
                if isNetVol {
                    let serverIcon = NSWorkspace.shared.icon(forFileType: NSFileTypeForHFSTypeCode(OSType(kGenericFileServerIcon)))
                    serverIcon.size = NSSize(width: 16, height: 16)
                    volIcon = serverIcon
                } else {
                    volIcon = nativeIcon(for: volume, fallbackSymbol: ejectable ? "externaldrive" : "internaldrive")
                }
                list.append(.item(name, volume, volIcon,
                                  ejectable: ejectable,
                                  capacityText: capacityText, capacityToolTip: capacityToolTip,
                                  capacityUsed: capacity?.used ?? 0))
            }
        }

        entries = list
        tableView.reloadData()
    }

    private func volumeCapacity(_ url: URL) -> (availableText: String, usedText: String, used: CGFloat)? {
        guard let values = try? url.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeTotalCapacityKey
        ]), let total = values.volumeTotalCapacity, total > 0 else { return nil }
        let available = values.volumeAvailableCapacityForImportantUsage ?? Int64(values.volumeAvailableCapacity ?? 0)
        func text(_ bytes: Int64) -> String {
            String(format: "%.0fG", Double(max(0, bytes)) / 1_000_000_000)
        }
        let used = CGFloat(max(0, min(1, 1 - Double(available) / Double(total))))
        return (text(available), text(Int64(total) - available), used)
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
        return entries[row].isHeader ? 22 : 25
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
        if entry.isQuickAccess, let url = entry.url {
            add(L("从快速访问移除"), #selector(removeCustomPathItem(_:)), object: url)
        }
        if entry.isBookmark, let url = entry.url {
            add(L("移除书签"), #selector(removeBookmarkItem(_:)), object: url)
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
        if let ws = entry.workspace {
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

    @objc private func removeCustomPathItem(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        AppSettings.removeQuickAccess(path: url.path)
        rebuild()
    }

    @objc private func removeBookmarkItem(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        AppSettings.bookmarks = AppSettings.bookmarks.filter { $0.standardizedFileURL != url.standardizedFileURL }
        rebuild()
    }
}
