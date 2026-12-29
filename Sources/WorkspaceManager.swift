import AppKit

/// 单个窗格的持久化快照（用于工作区保存与上次会话自动还原）
struct SavedPaneSnapshot: Codable, Equatable {
    var tabPaths: [String]
    var activeTabIndex: Int
    var viewModeRaw: String
    var sortKeyRaw: String
    var sortAscending: Bool
    /// 每个标签页各自的视图模式 / 排序字段 / 排序方向（可选，兼容旧版 workspaces.json）
    var tabViewModes: [String]? = nil
    var tabSortKeys: [String]? = nil
    var tabSortAscendings: [Bool]? = nil
}

/// 主窗口上次关闭时的完整会话快照（窗格布局、全部标签页、分割比例、侧边栏宽度与窗口位置）
struct LastSessionState: Codable, Equatable {
    var layout: PaneLayout
    var panes: [SavedPaneSnapshot]
    var activePaneIndex: Int
    var sidebarVisible: Bool
    var sidebarWidth: CGFloat?
    /// 各内容分隔条的比例（0~1），与 contentSplits 顺序一一对应
    var splitRatios: [[CGFloat]]?
    /// 主窗口 frame（NSStringFromRect）
    var windowFrame: String?
}

/// 一个保存的 QSpace Pro 风格工作区（含多窗格布局与每个窗格的全部标签页）
struct SavedWorkspace: Codable, Equatable, Identifiable {
    let id: String
    var name: String
    var layout: PaneLayout
    var panes: [SavedPaneSnapshot]
    var activePaneIndex: Int
    var updatedAt: Date

    var totalTabCount: Int {
        panes.reduce(0) { $0 + max(1, $1.tabPaths.count) }
    }
}

/// 工作区持久化存储管理器
final class WorkspaceManager {
    static let shared = WorkspaceManager()

    private(set) var workspaces: [SavedWorkspace] = []
    var activeWorkspaceID: String? {
        get { AppSettings.activeWorkspaceID }
        set {
            AppSettings.activeWorkspaceID = newValue
            NotificationCenter.default.post(name: .xspaceWorkspacesChanged, object: nil)
        }
    }

    var activeWorkspace: SavedWorkspace? {
        guard let id = activeWorkspaceID else { return nil }
        return workspaces.first { $0.id == id }
    }

    private var fileURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = support.appendingPathComponent("XSpace", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("workspaces.json")
    }

    private init() {
        load()
    }

    func load() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([SavedWorkspace].self, from: data) {
            workspaces = decoded
        }
        if workspaces.isEmpty {
            // 提供两个开箱即用的示例工作区，用户可随时编辑、覆盖或新建
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.path ?? home
            let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path ?? home
            let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.path ?? home
            workspaces = [
                SavedWorkspace(
                    id: UUID().uuidString,
                    name: L("日常双栏"),
                    layout: .twoColumns,
                    panes: [
                        SavedPaneSnapshot(tabPaths: [desktop, documents], activeTabIndex: 0, viewModeRaw: "list", sortKeyRaw: "name", sortAscending: true),
                        SavedPaneSnapshot(tabPaths: [downloads, "/Applications"], activeTabIndex: 0, viewModeRaw: "list", sortKeyRaw: "modified", sortAscending: false)
                    ],
                    activePaneIndex: 0,
                    updatedAt: Date()
                ),
                SavedWorkspace(
                    id: UUID().uuidString,
                    name: L("四宫格总览"),
                    layout: .four,
                    panes: [
                        SavedPaneSnapshot(tabPaths: [desktop], activeTabIndex: 0, viewModeRaw: "icon", sortKeyRaw: "name", sortAscending: true),
                        SavedPaneSnapshot(tabPaths: [downloads], activeTabIndex: 0, viewModeRaw: "list", sortKeyRaw: "modified", sortAscending: false),
                        SavedPaneSnapshot(tabPaths: [documents], activeTabIndex: 0, viewModeRaw: "list", sortKeyRaw: "name", sortAscending: true),
                        SavedPaneSnapshot(tabPaths: [home], activeTabIndex: 0, viewModeRaw: "list", sortKeyRaw: "name", sortAscending: true)
                    ],
                    activePaneIndex: 0,
                    updatedAt: Date()
                )
            ]
            save()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(workspaces) {
            try? data.write(to: fileURL, options: .atomic)
        }
        NotificationCenter.default.post(name: .xspaceWorkspacesChanged, object: nil)
    }

    @discardableResult
    func saveNew(name: String, layout: PaneLayout, panes: [SavedPaneSnapshot], activePaneIndex: Int) -> SavedWorkspace {
        let ws = SavedWorkspace(
            id: UUID().uuidString,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            layout: layout,
            panes: panes,
            activePaneIndex: activePaneIndex,
            updatedAt: Date()
        )
        workspaces.insert(ws, at: 0)
        AppSettings.activeWorkspaceID = ws.id
        save()
        return ws
    }

    func update(id: String, layout: PaneLayout, panes: [SavedPaneSnapshot], activePaneIndex: Int) {
        guard let idx = workspaces.firstIndex(where: { $0.id == id }) else { return }
        workspaces[idx].layout = layout
        workspaces[idx].panes = panes
        workspaces[idx].activePaneIndex = activePaneIndex
        workspaces[idx].updatedAt = Date()
        save()
    }

    func rename(id: String, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = workspaces.firstIndex(where: { $0.id == id }) else { return }
        workspaces[idx].name = trimmed
        save()
    }

    func delete(id: String) {
        workspaces.removeAll { $0.id == id }
        if AppSettings.activeWorkspaceID == id {
            AppSettings.activeWorkspaceID = nil
        }
        save()
    }
}

/// 仿 QSpace Pro `JHSWorkspacesPopViewController` 的工作区快速切换弹窗
final class WorkspacePopoverController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    var onSelectWorkspace: ((SavedWorkspace) -> Void)?
    var onSaveCurrent: (() -> Void)?
    var onUpdateWorkspace: ((SavedWorkspace) -> Void)?
    var onRenameWorkspace: ((SavedWorkspace) -> Void)?
    var onDeleteWorkspace: ((SavedWorkspace) -> Void)?

    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let emptyLabel = NSTextField(labelWithString: L("暂无已保存的工作区"))
    private var workspaces: [SavedWorkspace] { WorkspaceManager.shared.workspaces }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 340))

        let titleLabel = NSTextField(labelWithString: L("工作区"))
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.frame = NSRect(x: 14, y: 306, width: 120, height: 20)
        root.addSubview(titleLabel)

        let saveBtn = NSButton(title: L("保存当前…"), target: self, action: #selector(saveCurrentTapped))
        saveBtn.bezelStyle = .rounded
        saveBtn.controlSize = .small
        saveBtn.frame = NSRect(x: 218, y: 304, width: 88, height: 24)
        root.addSubview(saveBtn)

        let sep = NSBox(frame: NSRect(x: 0, y: 294, width: 320, height: 1))
        sep.boxType = .separator
        root.addSubview(sep)

        scrollView.frame = NSRect(x: 0, y: 40, width: 320, height: 254)
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("workspace"))
        col.width = 304
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.rowHeight = 46
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .regular
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)
        scrollView.documentView = tableView
        root.addSubview(scrollView)

        emptyLabel.font = NSFont.systemFont(ofSize: 12)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.frame = NSRect(x: 20, y: 150, width: 280, height: 20)
        root.addSubview(emptyLabel)

        let bottomSep = NSBox(frame: NSRect(x: 0, y: 39, width: 320, height: 1))
        bottomSep.boxType = .separator
        root.addSubview(bottomSep)

        let tipLabel = NSTextField(labelWithString: L("单击切换布局与全部标签页 · 右键可重命名或更新"))
        tipLabel.font = NSFont.systemFont(ofSize: 10.5)
        tipLabel.textColor = .tertiaryLabelColor
        tipLabel.frame = NSRect(x: 12, y: 12, width: 296, height: 16)
        root.addSubview(tipLabel)

        view = root
        reloadData()
    }

    func reloadData() {
        emptyLabel.isHidden = !workspaces.isEmpty
        tableView.reloadData()
    }

    @objc private func saveCurrentTapped() {
        onSaveCurrent?()
    }

    @objc private func rowClicked() {
        let row = tableView.clickedRow
        guard row >= 0, row < workspaces.count else { return }
        onSelectWorkspace?(workspaces[row])
    }

    func numberOfRows(in tableView: NSTableView) -> Int { workspaces.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let ws = workspaces[row]
        let isActive = ws.id == WorkspaceManager.shared.activeWorkspaceID

        let cell = WorkspaceRowCellView(frame: NSRect(x: 0, y: 0, width: 304, height: 46))
        cell.configure(workspace: ws, isActive: isActive)
        cell.onUpdate = { [weak self] in self?.onUpdateWorkspace?(ws) }
        cell.onRename = { [weak self] in self?.onRenameWorkspace?(ws) }
        cell.onDelete = { [weak self] in self?.onDeleteWorkspace?(ws) }
        return cell
    }
}

private final class WorkspaceRowCellView: NSTableCellView {
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let checkView = NSImageView()
    private let menuButton = NSButton()

    var onUpdate: (() -> Void)?
    var onRename: (() -> Void)?
    var onDelete: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        iconView.imageScaling = .scaleProportionallyDown
        addSubview(iconView)

        nameLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        nameLabel.textColor = .labelColor
        nameLabel.lineBreakMode = .byTruncatingTail
        addSubview(nameLabel)

        metaLabel.font = NSFont.systemFont(ofSize: 10.5)
        metaLabel.textColor = .secondaryLabelColor
        metaLabel.lineBreakMode = .byTruncatingTail
        addSubview(metaLabel)

        checkView.image = Symbol.image("checkmark.circle.fill")
        checkView.contentTintColor = .controlAccentColor
        addSubview(checkView)

        menuButton.bezelStyle = .regularSquare
        menuButton.isBordered = false
        menuButton.image = Symbol.image("ellipsis.circle")
        menuButton.imagePosition = .imageOnly
        menuButton.contentTintColor = .secondaryLabelColor
        menuButton.target = self
        menuButton.action = #selector(openRowMenu)
        menuButton.toolTip = L("工作区操作")
        addSubview(menuButton)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(workspace: SavedWorkspace, isActive: Bool) {
        let tint = isActive ? NSColor.controlAccentColor : NSColor.secondaryLabelColor
        iconView.image = PaneLayoutIcon.image(for: workspace.layout, size: NSSize(width: 24, height: 18), template: false, tint: tint)
        nameLabel.stringValue = workspace.name
        metaLabel.stringValue = "\(workspace.layout.title) · \(workspace.totalTabCount) \(L("个标签"))"
        checkView.isHidden = !isActive
    }

    override func layout() {
        super.layout()
        iconView.frame = NSRect(x: 10, y: 14, width: 24, height: 18)
        menuButton.frame = NSRect(x: bounds.width - 28, y: 12, width: 22, height: 22)
        checkView.frame = NSRect(x: bounds.width - 48, y: 15, width: 16, height: 16)
        let textW = max(60, bounds.width - 42 - (checkView.isHidden ? 32 : 52))
        nameLabel.frame = NSRect(x: 42, y: 23, width: textW, height: 17)
        metaLabel.frame = NSRect(x: 42, y: 7, width: textW, height: 14)
    }

    @objc private func openRowMenu() {
        let menu = NSMenu()
        let updateItem = NSMenuItem(title: L("用当前布局覆盖更新"), action: #selector(doUpdate), keyEquivalent: "")
        updateItem.target = self
        menu.addItem(updateItem)

        let renameItem = NSMenuItem(title: L("重命名…"), action: #selector(doRename), keyEquivalent: "")
        renameItem.target = self
        menu.addItem(renameItem)

        menu.addItem(.separator())

        let deleteItem = NSMenuItem(title: L("删除工作区"), action: #selector(doDelete), keyEquivalent: "")
        deleteItem.target = self
        menu.addItem(deleteItem)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: menuButton.bounds.height + 2), in: menuButton)
    }

    @objc private func doUpdate() { onUpdate?() }
    @objc private func doRename() { onRename?() }
    @objc private func doDelete() { onDelete?() }
}

/// 仿 QSpace Pro 顶部工具栏下方横跨内容区的「工作区标签条」（显示各工作区名 + 目录摘要 + 右侧 `+` 按钮）
final class WorkspaceTabStripView: NSView {
    static let barHeight: CGFloat = 26

    var onSelectWorkspace: ((SavedWorkspace) -> Void)?
    var onSaveNewWorkspace: (() -> Void)?
    var onUpdateWorkspace: ((SavedWorkspace) -> Void)?
    var onRenameWorkspace: ((SavedWorkspace) -> Void)?
    var onDeleteWorkspace: ((SavedWorkspace) -> Void)?

    private let bottomHairline = NSView()
    private let plusButton = TooltipButton(frame: .zero)
    private var tabButtons: [WorkspaceStripTabView] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        bottomHairline.wantsLayer = true
        addSubview(bottomHairline)

        plusButton.bezelStyle = .regularSquare
        plusButton.isBordered = false
        plusButton.image = Symbol.image("plus", fallback: "NSAddTemplate")
        plusButton.imagePosition = .imageOnly
        plusButton.contentTintColor = .secondaryLabelColor
        plusButton.tooltipText = L("保存当前布局为新工作区")
        plusButton.target = self
        plusButton.action = #selector(plusTapped)
        addSubview(plusButton)

        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: .xspaceWorkspacesChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appearanceChanged), name: .xspaceAppearanceModeChanged, object: nil)
        reload()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { NotificationCenter.default.removeObserver(self) }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    @objc private func appearanceChanged() { updateColors() }

    private func updateColors() {
        layer?.backgroundColor = QSpaceTheme.cgColor(QSpaceTheme.tabBarBackground(activePane: false, in: self), in: self)
        bottomHairline.layer?.backgroundColor = QSpaceTheme.cgColor(QSpaceTheme.hairlineColor(in: self), in: self)
    }

    @objc func reload() {
        tabButtons.forEach { $0.removeFromSuperview() }
        tabButtons.removeAll()

        let workspaces = WorkspaceManager.shared.workspaces
        let activeID = WorkspaceManager.shared.activeWorkspaceID
        for ws in workspaces {
            let summary = ws.panes.compactMap { snap -> String? in
                guard let path = snap.tabPaths.first else { return nil }
                let name = URL(fileURLWithPath: path).lastPathComponent
                return name.isEmpty ? "/" : name
            }.joined(separator: " | ")
            let labelText = summary.isEmpty ? ws.name : "\(ws.name) - \(summary)"
            let btn = WorkspaceStripTabView(title: labelText, isActive: ws.id == activeID)
            btn.onSelect = { [weak self] in self?.onSelectWorkspace?(ws) }
            btn.onContextMenu = { [weak self] event in self?.showContextMenu(for: ws, event: event) }
            addSubview(btn)
            tabButtons.append(btn)
        }
        updateColors()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        bottomHairline.frame = NSRect(x: 0, y: 0, width: w, height: 1)

        let plusW: CGFloat = 28
        plusButton.frame = NSRect(x: max(0, w - plusW), y: 1, width: plusW, height: h - 2)

        let availW = max(0, w - plusW)
        let count = max(1, tabButtons.count)
        let tabW = floor(availW / CGFloat(count))
        for (idx, btn) in tabButtons.enumerated() {
            let x = CGFloat(idx) * tabW
            let width = (idx == tabButtons.count - 1) ? max(40, availW - x) : tabW
            btn.frame = NSRect(x: x, y: 1, width: width, height: h - 1)
        }
    }

    @objc private func plusTapped() { onSaveNewWorkspace?() }

    private func showContextMenu(for ws: SavedWorkspace, event: NSEvent) {
        let menu = NSMenu()
        let items: [(String, Selector)] = [
            (L("切换到此工作区"), #selector(menuSelect(_:))),
            (L("用当前布局覆盖更新"), #selector(menuUpdate(_:))),
            (L("重命名…"), #selector(menuRename(_:))),
            (L("删除工作区"), #selector(menuDelete(_:)))
        ]
        for (idx, pair) in items.enumerated() {
            if idx == 3 { menu.addItem(.separator()) }
            let item = NSMenuItem(title: pair.0, action: pair.1, keyEquivalent: "")
            item.target = self
            item.representedObject = ws
            menu.addItem(item)
        }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func menuSelect(_ sender: NSMenuItem) {
        if let ws = sender.representedObject as? SavedWorkspace { onSelectWorkspace?(ws) }
    }
    @objc private func menuUpdate(_ sender: NSMenuItem) {
        if let ws = sender.representedObject as? SavedWorkspace { onUpdateWorkspace?(ws) }
    }
    @objc private func menuRename(_ sender: NSMenuItem) {
        if let ws = sender.representedObject as? SavedWorkspace { onRenameWorkspace?(ws) }
    }
    @objc private func menuDelete(_ sender: NSMenuItem) {
        if let ws = sender.representedObject as? SavedWorkspace { onDeleteWorkspace?(ws) }
    }
}

private final class WorkspaceStripTabView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let rightSeparator = NSView()
    private let isActive: Bool
    private var isHovered = false { didSet { updateColors() } }
    private var tracking: NSTrackingArea?
    var onSelect: (() -> Void)?
    var onContextMenu: ((NSEvent) -> Void)?

    init(title: String, isActive: Bool) {
        self.isActive = isActive
        super.init(frame: .zero)
        wantsLayer = true

        titleLabel.stringValue = title
        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: isActive ? .medium : .regular)
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        addSubview(titleLabel)

        rightSeparator.wantsLayer = true
        addSubview(rightSeparator)

        toolTip = title
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        let bg: NSColor
        if isActive {
            bg = QSpaceTheme.activeTabFill(activePane: true, in: self)
        } else if isHovered {
            bg = QSpaceTheme.hoverTabFill(in: self)
        } else {
            bg = .clear
        }
        layer?.backgroundColor = QSpaceTheme.cgColor(bg, in: self)
        titleLabel.textColor = isActive ? .labelColor : .secondaryLabelColor
        rightSeparator.layer?.backgroundColor = QSpaceTheme.cgColor(QSpaceTheme.hairlineColor(in: self), in: self)
    }

    override func layout() {
        super.layout()
        titleLabel.frame = NSRect(x: 10, y: floor((bounds.height - 15) / 2), width: max(20, bounds.width - 20), height: 15)
        rightSeparator.frame = NSRect(x: bounds.width - 1, y: 4, width: 1, height: max(0, bounds.height - 8))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func mouseDown(with event: NSEvent) { onSelect?() }
    override func rightMouseDown(with event: NSEvent) { onContextMenu?(event) }
}
