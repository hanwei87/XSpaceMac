import AppKit

/// 原生 macOS 统一工具栏（NSToolbar）：
/// 左侧：侧边栏开关 · 后退/前进 · 工作区切换胶囊
/// 右侧：视图模式 · 布局选择器 · 新建标签页 · 暂存架(带计数徽章) · 更多操作 · 深浅色外观 · 设置
final class WorkspaceToolbarController: NSObject, NSToolbarDelegate {
    private enum ItemID {
        static let sidebar = NSToolbarItem.Identifier("xspace.sidebar")
        static let nav = NSToolbarItem.Identifier("xspace.nav")
        static let workspace = NSToolbarItem.Identifier("xspace.workspace")
        static let viewMode = NSToolbarItem.Identifier("xspace.viewMode")
        static let layout = NSToolbarItem.Identifier("xspace.layout")
        static let newTab = NSToolbarItem.Identifier("xspace.newTab")
        static let stash = NSToolbarItem.Identifier("xspace.stash")
        static let actions = NSToolbarItem.Identifier("xspace.actions")
        static let appearance = NSToolbarItem.Identifier("xspace.appearance")
        static let settings = NSToolbarItem.Identifier("xspace.settings")
    }

    weak var mainController: MainViewController?
    let toolbar: NSToolbar

    private var navSegment: NSSegmentedControl?
    private var workspaceButton: NSButton?
    private var viewModeSegment: NSSegmentedControl?
    private var layoutButton: NSButton?
    private var stashButton: StashToolbarButton?
    private var appearanceButton: NSButton?

    private var activePopover: NSPopover?

    init(mainController: MainViewController, isStandalone: Bool) {
        self.mainController = mainController
        self.toolbar = NSToolbar(identifier: isStandalone ? "XSpaceStandaloneToolbar" : "XSpaceMainToolbar")
        super.init()
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        toolbar.autosavesConfiguration = false
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        var items: [NSToolbarItem.Identifier] = [
            ItemID.sidebar,
            ItemID.nav,
        ]
        if mainController?.isStandalone != true {
            items.append(ItemID.workspace)
        }
        items.append(.flexibleSpace)
        items.append(ItemID.viewMode)
        if mainController?.isStandalone != true {
            items.append(ItemID.layout)
        }
        items.append(contentsOf: [
            ItemID.newTab,
            ItemID.stash,
            ItemID.actions,
            ItemID.appearance,
            ItemID.settings
        ])
        return items
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        switch itemIdentifier {
        case ItemID.sidebar:
            item.label = L("侧边栏")
            item.toolTip = L("显示/隐藏侧边栏 (⌥⌘S)")
            item.view = makeToolbarIconButton(symbol: "sidebar.left", action: #selector(toggleSidebar))
        case ItemID.nav:
            item.label = L("导航")
            item.toolTip = L("后退 / 前进")
            let seg = NSSegmentedControl(
                images: [
                    Symbol.image("chevron.left") ?? NSImage(),
                    Symbol.image("chevron.right") ?? NSImage()
                ],
                trackingMode: .momentary,
                target: self,
                action: #selector(navSegmentClicked(_:))
            )
            seg.segmentStyle = .texturedRounded
            seg.frame = NSRect(x: 0, y: 0, width: 58, height: 26)
            navSegment = seg
            item.view = seg
        case ItemID.workspace:
            item.label = L("工作区")
            item.toolTip = L("切换或保存工作区")
            let btn = NSButton(frame: NSRect(x: 0, y: 0, width: 132, height: 26))
            btn.bezelStyle = .texturedRounded
            btn.image = Symbol.image("square.stack.3d.up")
            btn.imagePosition = .imageLeading
            btn.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            btn.lineBreakMode = .byTruncatingTail
            btn.target = self
            btn.action = #selector(openWorkspacePopover(_:))
            workspaceButton = btn
            item.view = btn
        case ItemID.viewMode:
            item.label = L("视图")
            item.toolTip = L("切换图标 / 列表视图")
            let seg = NSSegmentedControl(
                images: [
                    Symbol.image("square.grid.2x2") ?? NSImage(),
                    Symbol.image("list.bullet") ?? NSImage()
                ],
                trackingMode: .selectOne,
                target: self,
                action: #selector(viewModeSegmentClicked(_:))
            )
            seg.segmentStyle = .texturedRounded
            seg.frame = NSRect(x: 0, y: 0, width: 62, height: 26)
            viewModeSegment = seg
            item.view = seg
        case ItemID.layout:
            item.label = L("布局")
            item.toolTip = L("切换多窗格布局")
            let btn = NSButton(frame: NSRect(x: 0, y: 0, width: 34, height: 26))
            btn.bezelStyle = .texturedRounded
            btn.imagePosition = .imageOnly
            btn.target = self
            btn.action = #selector(openLayoutPopover(_:))
            layoutButton = btn
            item.view = btn
        case ItemID.newTab:
            item.label = L("新建标签页")
            item.toolTip = L("在当前窗格新建标签页 (⌘T)")
            item.view = makeToolbarIconButton(symbol: "plus.square.on.square", action: #selector(newTabClicked))
        case ItemID.stash:
            item.label = L("暂存架")
            item.toolTip = L("文件暂存架（拖拽或右键添加文件，跨目录移动/复制）")
            let btn = StashToolbarButton(frame: NSRect(x: 0, y: 0, width: 38, height: 26))
            btn.target = self
            btn.action = #selector(openStashPopover(_:))
            stashButton = btn
            item.view = btn
        case ItemID.actions:
            item.label = L("操作")
            item.toolTip = L("排序、隐藏文件、批量重命名与快捷操作")
            item.view = makeToolbarIconButton(symbol: "ellipsis.circle", action: #selector(openActionsMenu(_:)))
        case ItemID.appearance:
            item.label = L("外观")
            item.toolTip = L("切换深浅色外观（跟随系统 / 浅色 / 深色）")
            let btn = makeToolbarIconButton(symbol: AppearanceManager.mode.symbolName, action: #selector(openAppearanceMenu(_:)))
            appearanceButton = btn
            item.view = btn
        case ItemID.settings:
            item.label = L("设置")
            item.toolTip = L("偏好设置 (⌘,)")
            item.view = makeToolbarIconButton(symbol: "gearshape", action: #selector(openPreferences))
        default:
            return nil
        }
        syncState()
        return item
    }

    private func makeToolbarIconButton(symbol: String, action: Selector) -> NSButton {
        let btn = NSButton(frame: NSRect(x: 0, y: 0, width: 32, height: 26))
        btn.bezelStyle = .texturedRounded
        btn.image = Symbol.image(symbol)
        btn.imagePosition = .imageOnly
        btn.target = self
        btn.action = action
        return btn
    }

    func syncState() {
        guard let mc = mainController else { return }
        if let pane = mc.activePane {
            navSegment?.setEnabled(pane.canGoBack(), forSegment: 0)
            navSegment?.setEnabled(pane.canGoForward(), forSegment: 1)
            viewModeSegment?.selectedSegment = (pane.paneViewMode == .icon) ? 0 : 1
        }
        let wsName = WorkspaceManager.shared.activeWorkspace?.name ?? L("工作区")
        workspaceButton?.title = " \(wsName)"
        layoutButton?.image = PaneLayoutIcon.image(for: mc.currentLayout, size: NSSize(width: 18, height: 14), template: true)
        stashButton?.badgeCount = StashManager.shared.count
        appearanceButton?.image = Symbol.image(AppearanceManager.mode.symbolName)
        appearanceButton?.toolTip = "\(L("外观"))：\(AppearanceManager.mode.title)"
    }

    private func showPopover(_ controller: NSViewController, relativeTo view: NSView) {
        if let existing = activePopover, existing.isShown {
            existing.performClose(nil)
            if type(of: existing.contentViewController) == type(of: controller) {
                activePopover = nil
                return
            }
        }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = controller
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        activePopover = popover
    }

    @objc private func toggleSidebar() { mainController?.toggleSidebar() }

    @objc private func navSegmentClicked(_ sender: NSSegmentedControl) {
        if sender.selectedSegment == 0 { mainController?.goBack() } else { mainController?.goForward() }
        syncState()
    }

    @objc private func viewModeSegmentClicked(_ sender: NSSegmentedControl) {
        let mode: PaneViewMode = (sender.selectedSegment == 0) ? .icon : .list
        mainController?.activePane.setViewModeExternal(mode)
        syncState()
    }

    @objc private func newTabClicked() { mainController?.newTabInActivePane() }

    @objc private func openLayoutPopover(_ sender: NSButton) {
        guard let mc = mainController else { return }
        let picker = LayoutPickerPopoverController(currentLayout: mc.currentLayout)
        picker.onSelectLayout = { [weak self, weak mc] layout in
            mc?.applyLayout(layout)
            self?.activePopover?.performClose(nil)
            self?.syncState()
        }
        showPopover(picker, relativeTo: sender)
    }

    @objc private func openWorkspacePopover(_ sender: NSButton) {
        guard let mc = mainController else { return }
        let pop = WorkspacePopoverController()
        pop.onSelectWorkspace = { [weak self, weak mc] ws in
            mc?.loadWorkspace(ws)
            self?.activePopover?.performClose(nil)
            self?.syncState()
        }
        pop.onSaveCurrent = { [weak self, weak mc] in
            self?.activePopover?.performClose(nil)
            mc?.promptSaveWorkspace()
        }
        pop.onUpdateWorkspace = { [weak self, weak mc] ws in
            mc?.updateWorkspace(ws)
            pop.reloadData()
            self?.syncState()
        }
        pop.onRenameWorkspace = { [weak self, weak mc] ws in
            self?.activePopover?.performClose(nil)
            mc?.promptRenameWorkspace(ws)
        }
        pop.onDeleteWorkspace = { [weak self] ws in
            WorkspaceManager.shared.delete(id: ws.id)
            pop.reloadData()
            self?.syncState()
        }
        showPopover(pop, relativeTo: sender)
    }

    @objc private func openStashPopover(_ sender: NSButton) {
        guard let mc = mainController else { return }
        let pop = StashPopoverController()
        pop.onCopyToActivePane = { [weak self, weak mc] urls in
            mc?.copyStashedItemsToActivePane(urls, move: false)
            self?.activePopover?.performClose(nil)
        }
        pop.onMoveToActivePane = { [weak self, weak mc] urls in
            mc?.copyStashedItemsToActivePane(urls, move: true)
            self?.activePopover?.performClose(nil)
        }
        pop.onTogglePinBar = { [weak mc] in
            mc?.togglePinnedStashBar()
        }
        pop.onRevealInPane = { [weak self, weak mc] dirURL in
            mc?.activePane.navigate(to: dirURL)
            self?.activePopover?.performClose(nil)
        }
        showPopover(pop, relativeTo: sender)
    }

    @objc private func openActionsMenu(_ sender: NSButton) {
        guard let mc = mainController else { return }
        let menu = NSMenu()
        menu.addItem(withTitle: L("新建文件夹"), action: #selector(MainViewController.newFolderAction), keyEquivalent: "").target = mc
        menu.addItem(withTitle: L("在终端打开"), action: #selector(MainViewController.openActiveInTerminal), keyEquivalent: "").target = mc
        menu.addItem(withTitle: L("批量重命名…"), action: #selector(MainViewController.openBulkRename), keyEquivalent: "").target = mc
        menu.addItem(withTitle: L("将选中项添加到暂存架"), action: #selector(MainViewController.addSelectedToStash), keyEquivalent: "").target = mc
        menu.addItem(.separator())

        let hiddenItem = NSMenuItem(
            title: AppSettings.showHiddenFiles ? L("隐藏隐藏文件") : L("显示隐藏文件"),
            action: #selector(MainViewController.toggleHiddenFilesAction),
            keyEquivalent: ""
        )
        hiddenItem.target = mc
        menu.addItem(hiddenItem)

        let extItem = NSMenuItem(
            title: L("显示文件后缀名"),
            action: #selector(MainViewController.toggleHideExtensionsAction),
            keyEquivalent: ""
        )
        extItem.target = mc
        extItem.state = !AppSettings.hideKnownExtensions ? .on : .off
        menu.addItem(extItem)

        let stashPinItem = NSMenuItem(
            title: L("底部固定暂存架栏"),
            action: #selector(MainViewController.togglePinnedStashBar),
            keyEquivalent: ""
        )
        stashPinItem.target = mc
        stashPinItem.state = AppSettings.stashBarPinned ? .on : .off
        menu.addItem(stashPinItem)

        menu.addItem(.separator())
        menu.addItem(withTitle: L("回到默认目录"), action: #selector(MainViewController.goToDefaults), keyEquivalent: "").target = mc
        menu.addItem(withTitle: L("刷新全部窗格"), action: #selector(MainViewController.refreshAllPanes), keyEquivalent: "").target = mc

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func openAppearanceMenu(_ sender: NSButton) {
        let menu = AppearanceManager.makeMenu { [weak self] _ in
            self?.syncState()
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func openPreferences() {
        appDelegate.showPreferences()
    }
}

/// 带实时数字徽章的暂存架工具栏按钮
private final class StashToolbarButton: NSButton {
    var badgeCount: Int = 0 {
        didSet {
            badgeLabel.isHidden = badgeCount <= 0
            badgeLabel.stringValue = badgeCount > 99 ? "99+" : "\(badgeCount)"
            needsLayout = true
        }
    }

    private let badgeLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        bezelStyle = .texturedRounded
        image = Symbol.image("tray.and.arrow.down")
        imagePosition = .imageOnly

        badgeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .bold)
        badgeLabel.textColor = .white
        badgeLabel.alignment = .center
        badgeLabel.wantsLayer = true
        badgeLabel.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        badgeLabel.layer?.cornerRadius = 6.5
        badgeLabel.isHidden = true
        addSubview(badgeLabel)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let textW = max(13, badgeLabel.attributedStringValue.size().width + 6)
        badgeLabel.frame = NSRect(x: bounds.width - textW - 2, y: bounds.height - 14, width: textW, height: 13)
    }
}
