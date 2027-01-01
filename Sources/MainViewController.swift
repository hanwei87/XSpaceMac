import Foundation
import AppKit
import QuickLookUI

/// 使用 macOS 语义细分隔线的分栏视图（自动适配浅色 / 深色外观）
final class BorderedSplitView: NSSplitView {
    override func drawDivider(in rect: NSRect) {
        QSpaceTheme.hairlineColor(in: self).setFill()
        rect.fill()
    }
}

final class MainViewController: NSViewController, PaneDelegate, SidebarDelegate, NSSplitViewDelegate, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    private(set) var panes: [PaneViewController] = []
    private(set) var activePane: PaneViewController!

    /// 固定布局：「新窗口打开」弹出的独立单窗口使用；nil 表示跟随全局设置
    private let forcedLayout: PaneLayout?
    /// 初始打开目录（仅作用于第一个窗格）
    private let initialURL: URL?
    /// 是否为独立弹出窗口（关闭后释放，不影响主程序）
    let isStandalone: Bool
    /// 请求用独立单窗口打开某个目录（由 AppDelegate 接线）
    var onOpenInNewWindow: ((URL) -> Void)?
    /// 窗口顶部统一工具栏控制器（由 AppDelegate 在创建窗口时绑定）
    weak var toolbarController: WorkspaceToolbarController?

    private let sidebar = SidebarViewController()
    private let outerSplit = BorderedSplitView()
    /// 右侧主区域：顶部「工作区标签条」+ 下方多窗格内容区
    private let rightAreaView = NSView()
    private let workspaceTabStrip = WorkspaceTabStripView()
    /// 内容区容器：内部按布局动态挂载 split 树
    private let contentContainer = NSView()
    private var contentSplits: [BorderedSplitView] = []

    /// 整窗共享壁纸：仅在用户手动选择全局壁纸时显示
    private let wallpaperView = NSImageView()
    /// 固定在主窗口底部的横向文件暂存架栏
    private let stashBarView = StashBarView()
    /// 批量重命名窗口（每个窗口各自一份，关闭后释放）
    private var bulkRenameController: BulkRenameWindowController?
    /// macOS 快速查看（空格预览）当前预览的文件列表
    private var quickLookURLs: [URL] = []
    private weak var quickLookPanel: QLPreviewPanel?

    /// 内容重建后需要按比例分配一次分割位置
    private var pendingSplitSetup = true
    /// 正在从上次会话恢复窗格与标签，期间暂停回写，避免覆盖尚未恢复完的快照
    private var isRestoringSession = false
    /// 上次会话记录的侧边栏宽度与各分割条比例（首次布局时还原一次）
    private var restoredSidebarWidth: CGFloat?
    private var restoredSplitRatios: [[CGFloat]]?
    /// 拖动分割线/调整窗口时的防抖保存任务
    private var sessionSaveWorkItem: DispatchWorkItem?

    init(layout: PaneLayout? = nil, initialURL: URL? = nil, standalone: Bool = false) {
        self.forcedLayout = layout
        self.initialURL = initialURL
        self.isStandalone = standalone
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 当前生效的布局
    var currentLayout: PaneLayout {
        forcedLayout ?? AppSettings.paneLayout
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 1320, height: 800))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        sidebar.delegate = self

        outerSplit.isVertical = true
        outerSplit.dividerStyle = .thin
        outerSplit.delegate = self
        outerSplit.addArrangedSubview(sidebar.view)
        outerSplit.addArrangedSubview(rightAreaView)

        rightAreaView.wantsLayer = true
        rightAreaView.layer?.backgroundColor = NSColor.clear.cgColor
        // 右侧直接展示多窗格与各窗格独立多标签栏，不再额外叠一层顶部工作区标签条
        workspaceTabStrip.isHidden = true
        rightAreaView.addSubview(contentContainer)

        view.addSubview(outerSplit)
        outerSplit.frame = view.bounds
        outerSplit.autoresizingMask = []

        // 整窗壁纸放在最底层，位于侧栏与窗格之下
        wallpaperView.imageScaling = .scaleAxesIndependently
        wallpaperView.imageFrameStyle = .none
        wallpaperView.isHidden = true
        view.addSubview(wallpaperView, positioned: .below, relativeTo: outerSplit)

        // 分栏容器透明，便于透出底层壁纸或原生材质
        outerSplit.wantsLayer = true
        outerSplit.layer?.backgroundColor = NSColor.clear.cgColor
        contentContainer.wantsLayer = true
        contentContainer.layer?.backgroundColor = NSColor.clear.cgColor

        // 底部可停靠文件暂存架栏
        stashBarView.isHidden = isStandalone || !AppSettings.stashBarPinned
        stashBarView.onCopyAll = { [weak self] urls in
            self?.copyStashedItemsToActivePane(urls, move: false)
        }
        stashBarView.onMoveAll = { [weak self] urls in
            self?.copyStashedItemsToActivePane(urls, move: true)
        }
        stashBarView.onCloseBar = { [weak self] in
            self?.setPinnedStashBar(false)
        }
        view.addSubview(stashBarView)

        let configuredStartupURL = (!isStandalone && forcedLayout == nil && initialURL == nil)
            ? AppSettings.resolvedNewWindowURL()
            : nil
        let restoredSession: LastSessionState? = (!isStandalone && forcedLayout == nil && initialURL == nil && configuredStartupURL == nil)
            ? AppSettings.lastSession
            : nil

        if let session = restoredSession {
            AppSettings.paneLayout = session.layout
            AppSettings.sidebarVisible = session.sidebarVisible
            restoredSidebarWidth = session.sidebarWidth
            restoredSplitRatios = session.splitRatios
            sidebar.view.isHidden = !session.sidebarVisible

            isRestoringSession = true
            buildPanes(for: session.layout, snapshots: session.panes, preferredActiveIndex: session.activePaneIndex)
            isRestoringSession = false
        } else {
            let visible = AppSettings.sidebarVisible
            sidebar.view.isHidden = !visible
            buildPanes(for: currentLayout)
        }
        updatePaneBorders()

        NotificationCenter.default.addObserver(
            self, selector: #selector(updateGlobalWallpaper),
            name: .xspaceAppearanceChanged, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(layoutSettingChanged),
            name: .xspaceLayoutChanged, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(syncToolbarState),
            name: .xspaceStashChanged, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(syncToolbarState),
            name: .xspaceWorkspacesChanged, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(appearanceModeChanged),
            name: .xspaceAppearanceModeChanged, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleOpenNASNotification(_:)),
            name: .xspaceOpenNASRequested, object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.title = windowTitle()
        activePane.activate()
        toolbarController?.syncState()
        DispatchQueue.main.async { [weak self] in self?.applySplitPositionsIfNeeded() }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let w = view.bounds.width
        let h = view.bounds.height
        let showStashBar = !isStandalone && !stashBarView.isHidden
        let bottomH: CGFloat = showStashBar ? StashBarView.barHeight : 0

        if showStashBar {
            stashBarView.frame = NSRect(x: 0, y: 0, width: w, height: bottomH)
        }
        let usableH = max(0, h - bottomH)
        outerSplit.frame = NSRect(x: 0, y: bottomH, width: w, height: usableH)
        wallpaperView.frame = outerSplit.frame

        layoutRightArea()
        applySplitPositionsIfNeeded()
        updateGlobalWallpaper()
    }

    private func layoutRightArea() {
        contentContainer.frame = rightAreaView.bounds
        contentContainer.subviews.first?.frame = contentContainer.bounds
    }

    // MARK: - 窗格与布局构建

    /// 按布局创建窗格并重建内容区分割树（保留原有各窗格已打开的标签页）
    private func buildPanes(for layout: PaneLayout, snapshots: [SavedPaneSnapshot]? = nil, preferredActiveIndex: Int? = nil) {
        let count = layout.paneCount
        let previousSnapshots = panes.map { $0.snapshotState() }
        let previousActiveIndex = preferredActiveIndex ?? (panes.firstIndex { $0 === activePane } ?? 0)
        let savedURLs = AppSettings.paneURLs(count: count)

        var newPanes: [PaneViewController] = []
        for index in 0..<count {
            let snap: SavedPaneSnapshot? = (snapshots != nil && snapshots!.indices.contains(index)) ? snapshots![index] : nil
            let prev: SavedPaneSnapshot? = previousSnapshots.indices.contains(index) ? previousSnapshots[index] : nil
            let initialDir: URL
            if let snap {
                let targetPath = snap.tabPaths.indices.contains(snap.activeTabIndex)
                    ? snap.tabPaths[snap.activeTabIndex]
                    : snap.tabPaths.first
                if let targetPath {
                    if NASManager.shared.mount(matchingPath: targetPath) != nil || NASManager.shared.isNetworkPath(targetPath) {
                        // 网络路径交由 pane.restore(from:) 在后台异步挂载并切回，避免主线程启动时阻塞
                        initialDir = FileManager.default.homeDirectoryForCurrentUser
                    } else {
                        let candidate = URL(fileURLWithPath: targetPath, isDirectory: true)
                        var isDir: ObjCBool = false
                        if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue {
                            initialDir = candidate
                        } else {
                            initialDir = FileManager.default.homeDirectoryForCurrentUser
                        }
                    }
                } else {
                    initialDir = FileManager.default.homeDirectoryForCurrentUser
                }
            } else if index == 0, let initialURL, previousSnapshots.isEmpty {
                initialDir = initialURL
            } else if index == 0, let configured = AppSettings.resolvedNewWindowURL(), previousSnapshots.isEmpty {
                initialDir = configured
            } else if let prev,
                      let first = (prev.tabPaths.indices.contains(prev.activeTabIndex) ? prev.tabPaths[prev.activeTabIndex] : prev.tabPaths.first) {
                initialDir = URL(fileURLWithPath: first)
            } else if index < savedURLs.count {
                initialDir = savedURLs[index]
            } else {
                initialDir = FileManager.default.homeDirectoryForCurrentUser
            }

            let pane = PaneViewController(index: index, url: initialDir)
            pane.delegate = self
            _ = pane.view // 确保 viewDidLoad 已执行

            if let snap {
                pane.restore(from: snap)
            } else if let prev {
                pane.restore(from: prev)
            }
            newPanes.append(pane)
        }

        panes = newPanes
        activePane = panes[min(max(0, previousActiveIndex), panes.count - 1)]

        rebuildContentArea(for: layout)
        updatePaneBorders()
        view.window?.title = windowTitle()
        pendingSplitSetup = true
        view.layoutSubtreeIfNeeded()
        applySplitPositionsIfNeeded()
        toolbarController?.syncState()
    }

    /// 按布局搭建嵌套 split 树，完整支持 9 种 QSpace Pro 多窗格布局
    private func rebuildContentArea(for layout: PaneLayout) {
        contentContainer.subviews.forEach { $0.removeFromSuperview() }
        contentSplits.removeAll()

        let root: NSView
        switch layout {
        case .single:
            root = panes[0].view
        case .twoColumns:
            let split = makeSplit(vertical: true)
            panes.forEach { split.addArrangedSubview($0.view) }
            root = split
        case .twoRows:
            let split = makeSplit(vertical: false)
            panes.forEach { split.addArrangedSubview($0.view) }
            root = split
        case .threeColumns:
            let split = makeSplit(vertical: true)
            panes.forEach { split.addArrangedSubview($0.view) }
            root = split
        case .threeLeftOne:
            // 左一（整列）| 右侧上下各一
            let horizontal = makeSplit(vertical: true)
            let rightColumn = makeSplit(vertical: false)
            rightColumn.addArrangedSubview(panes[1].view)
            rightColumn.addArrangedSubview(panes[2].view)
            horizontal.addArrangedSubview(panes[0].view)
            horizontal.addArrangedSubview(rightColumn)
            root = horizontal
        case .threeLeftTwo:
            // 左侧上下各一 | 右一（整列）
            let horizontal = makeSplit(vertical: true)
            let leftColumn = makeSplit(vertical: false)
            leftColumn.addArrangedSubview(panes[0].view)
            leftColumn.addArrangedSubview(panes[1].view)
            horizontal.addArrangedSubview(leftColumn)
            horizontal.addArrangedSubview(panes[2].view)
            root = horizontal
        case .threeTopOne:
            // 上一整行 / 下方左右各一
            let vertical = makeSplit(vertical: false)
            let bottomRow = makeSplit(vertical: true)
            bottomRow.addArrangedSubview(panes[1].view)
            bottomRow.addArrangedSubview(panes[2].view)
            vertical.addArrangedSubview(panes[0].view)
            vertical.addArrangedSubview(bottomRow)
            root = vertical
        case .threeBottomOne:
            // 上方左右各一 / 下一整行
            let vertical = makeSplit(vertical: false)
            let topRow = makeSplit(vertical: true)
            topRow.addArrangedSubview(panes[0].view)
            topRow.addArrangedSubview(panes[1].view)
            vertical.addArrangedSubview(topRow)
            vertical.addArrangedSubview(panes[2].view)
            root = vertical
        case .four:
            // 左右各一列，每列上下各一（2×2 四宫格）
            let horizontal = makeSplit(vertical: true)
            let leftColumn = makeSplit(vertical: false)
            let rightColumn = makeSplit(vertical: false)
            leftColumn.addArrangedSubview(panes[0].view)
            leftColumn.addArrangedSubview(panes[1].view)
            rightColumn.addArrangedSubview(panes[2].view)
            rightColumn.addArrangedSubview(panes[3].view)
            horizontal.addArrangedSubview(leftColumn)
            horizontal.addArrangedSubview(rightColumn)
            root = horizontal
        }

        contentContainer.addSubview(root)
        root.frame = contentContainer.bounds
        root.autoresizingMask = [.width, .height]
    }

    private func makeSplit(vertical: Bool) -> BorderedSplitView {
        let split = BorderedSplitView()
        split.isVertical = vertical
        split.dividerStyle = .thin
        split.delegate = self
        split.wantsLayer = true
        split.layer?.backgroundColor = NSColor.clear.cgColor
        split.autoresizingMask = [.width, .height]
        contentSplits.append(split)
        return split
    }

    /// 工具栏或快捷键直接切换布局
    func applyLayout(_ layout: PaneLayout) {
        guard forcedLayout == nil else { return }
        if AppSettings.paneLayout != layout {
            AppSettings.paneLayout = layout
            NotificationCenter.default.post(name: .xspaceLayoutChanged, object: nil)
        }
    }

    @objc private func layoutSettingChanged() {
        guard forcedLayout == nil else { return }
        restoredSplitRatios = nil
        buildPanes(for: AppSettings.paneLayout)
        persistSession()
    }

    @objc private func syncToolbarState() {
        toolbarController?.syncState()
    }

    @objc private func appearanceModeChanged() {
        outerSplit.needsDisplay = true
        contentSplits.forEach { $0.needsDisplay = true }
        panes.forEach { $0.refreshThemeColors() }
        toolbarController?.syncState()
    }

    // MARK: - 工作区（Workspaces）

    func loadWorkspace(_ workspace: SavedWorkspace) {
        guard forcedLayout == nil else { return }
        AppSettings.paneLayout = workspace.layout
        WorkspaceManager.shared.activeWorkspaceID = workspace.id
        restoredSplitRatios = nil
        isRestoringSession = true
        buildPanes(for: workspace.layout, snapshots: workspace.panes, preferredActiveIndex: workspace.activePaneIndex)
        isRestoringSession = false
        persistSession()
        activePane.showTransientStatus(L("已切换到工作区「\(workspace.name)」"))
    }

    func promptSaveWorkspace() {
        let defaultName = "\(currentLayout.title) \(WorkspaceManager.shared.workspaces.count + 1)"
        guard let name = Dialog.textInput(
            title: L("保存工作区"),
            message: L("将当前多窗格布局与全部标签页保存为工作区："),
            defaultValue: defaultName,
            confirmTitle: L("保存"),
            window: view.window
        ), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let activeIdx = panes.firstIndex { $0 === activePane } ?? 0
        let snapshots = panes.map { $0.snapshotState() }
        let saved = WorkspaceManager.shared.saveNew(name: name, layout: currentLayout, panes: snapshots, activePaneIndex: activeIdx)
        toolbarController?.syncState()
        activePane.showTransientStatus(L("已保存工作区「\(saved.name)」"))
    }

    func updateWorkspace(_ workspace: SavedWorkspace) {
        let activeIdx = panes.firstIndex { $0 === activePane } ?? 0
        let snapshots = panes.map { $0.snapshotState() }
        WorkspaceManager.shared.update(id: workspace.id, layout: currentLayout, panes: snapshots, activePaneIndex: activeIdx)
        activePane.showTransientStatus(L("已更新工作区「\(workspace.name)」"))
    }

    func promptRenameWorkspace(_ workspace: SavedWorkspace) {
        guard let name = Dialog.textInput(
            title: L("重命名工作区"),
            message: L("输入新的工作区名称："),
            defaultValue: workspace.name,
            confirmTitle: L("确定"),
            window: view.window
        ), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        WorkspaceManager.shared.rename(id: workspace.id, newName: name)
        toolbarController?.syncState()
    }

    // MARK: - 文件暂存架（Stash Shelf）

    @objc func addSelectedToStash() {
        activePane.addSelectedToStash()
    }

    func copyStashedItemsToActivePane(_ urls: [URL], move: Bool) {
        let dest = activePane.currentURL
        let valid = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !valid.isEmpty else { return }
        let transferred = FileOperations.copyItems(valid, into: dest, move: move)
        if move {
            valid.forEach { StashManager.shared.remove($0) }
        }
        panes.forEach { $0.refresh() }
        if !transferred.isEmpty {
            activePane.showTransientStatus(move ? L("已从暂存架移动 \(transferred.count) 项") : L("已从暂存架复制 \(transferred.count) 项"))
        }
    }

    @objc func togglePinnedStashBar() {
        setPinnedStashBar(!AppSettings.stashBarPinned)
    }

    func setPinnedStashBar(_ pinned: Bool) {
        guard !isStandalone else { return }
        AppSettings.stashBarPinned = pinned
        stashBarView.isHidden = !pinned
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()
    }

    // MARK: - 窗格标签页快捷键转发

    func newTabInActivePane() {
        activePane.newTab()
        toolbarController?.syncState()
    }

    @discardableResult
    func closeActiveTab() -> Bool {
        let closed = activePane.closeActiveTab()
        if closed { toolbarController?.syncState() }
        return closed
    }

    func selectNextTab() { activePane.selectNextTab() }
    func selectPreviousTab() { activePane.selectPreviousTab() }

    // MARK: - 壁纸

    @objc private func updateGlobalWallpaper() {
        guard let path = AppSettings.globalWallpaperPath, !path.isEmpty else {
            wallpaperView.image = nil
            wallpaperView.isHidden = true
            panes.forEach { $0.setWorkspaceWallpaperActive(false) }
            sidebar.setWorkspaceWallpaper(nil, canvasSize: .zero)
            return
        }
        let area = outerSplit.bounds.size
        guard area.width > 1, area.height > 1 else { return }
        let image = WallpaperRenderer.image(
            path: path,
            blur: AppSettings.globalWallpaperBlur,
            mode: AppSettings.globalWallpaperMode,
            size: area
        )
        wallpaperView.image = image
        wallpaperView.isHidden = image == nil
        panes.forEach { $0.setWorkspaceWallpaperActive(image != nil) }
        sidebar.setWorkspaceWallpaper(image, canvasSize: outerSplit.bounds.size)
    }

    @objc func goToDefaults() {
        let paths = AppSettings.defaultPaths()
        for (index, url) in paths.enumerated() where index < panes.count {
            panes[index].navigate(to: url)
        }
        activePane = panes[0]
        updatePaneBorders()
        view.window?.title = windowTitle()
    }

    @objc func openBulkRename() {
        let candidates = activePane.selectedURLs()
        if let existing = bulkRenameController {
            existing.appendFiles(candidates)
            existing.showWindow(nil)
            existing.window?.makeKeyAndOrderFront(nil)
            return
        }
        let controller = BulkRenameWindowController(files: candidates)
        controller.onClose = { [weak self] in self?.bulkRenameController = nil }
        controller.window?.center()
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        controller.window?.makeKeyAndOrderFront(nil)
        bulkRenameController = controller
    }

    @objc func newFolderAction() { newFolder() }
    @objc func openActiveInTerminal() { activePane.openInTerminal() }
    @objc func toggleHiddenFilesAction() { toggleHiddenFiles() }
    @objc func refreshAllPanes() { panes.forEach { $0.refresh() } }

    @objc func toggleHideExtensionsAction() {
        AppSettings.hideKnownExtensions.toggle()
        NotificationCenter.default.post(name: .xspaceAppearanceChanged, object: nil)
    }

    /// 首次布局后按上次保存的比例（或等分）划分各层 split；用户后续拖动不会被反复重置
    private func applySplitPositionsIfNeeded() {
        guard pendingSplitSetup, rightAreaView.bounds.width > 180 else { return }
        pendingSplitSetup = false
        let targetSidebarW: CGFloat
        if AppSettings.sidebarVisible {
            if let savedW = restoredSidebarWidth, savedW >= 148, savedW <= 250 {
                targetSidebarW = savedW
            } else {
                targetSidebarW = 168
            }
        } else {
            targetSidebarW = 0
        }
        outerSplit.setPosition(targetSidebarW, ofDividerAt: 0)
        layoutRightArea()

        let savedRatios = restoredSplitRatios
        for (splitIdx, split) in contentSplits.enumerated() {
            split.layoutSubtreeIfNeeded()
            let count = split.arrangedSubviews.count
            guard count > 1 else { continue }
            let total = split.isVertical ? split.bounds.width : split.bounds.height
            guard total > 100 else { continue }
            if let ratios = savedRatios,
               ratios.indices.contains(splitIdx),
               ratios[splitIdx].count == count - 1 {
                for dividerIdx in 0..<(count - 1) {
                    let ratio = min(0.85, max(0.15, ratios[splitIdx][dividerIdx]))
                    split.setPosition(total * ratio, ofDividerAt: dividerIdx)
                }
            } else {
                for index in 1..<count {
                    split.setPosition(total * CGFloat(index) / CGFloat(count), ofDividerAt: index - 1)
                }
            }
        }
        restoredSidebarWidth = nil
        restoredSplitRatios = nil
        if AppSettings.lastSession == nil {
            persistSession()
        }
    }

    // MARK: - 会话自动持久化

    /// 防抖保存（拖动分割线 / 缩放窗口时使用）
    func schedulePersistSession() {
        guard !isStandalone, !isRestoringSession, !pendingSplitSetup else { return }
        sessionSaveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.persistSession()
        }
        sessionSaveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
    }

    /// 立即把主窗口的完整布局、窗格、全部标签页、分割比例与窗口位置写入磁盘
    func persistSession(windowFrame explicitFrame: NSRect? = nil) {
        guard !isStandalone, !isRestoringSession, !panes.isEmpty else { return }
        sessionSaveWorkItem?.cancel()
        sessionSaveWorkItem = nil

        let previous = AppSettings.lastSession
        let activeIdx = panes.firstIndex { $0 === activePane } ?? 0
        let snapshots = panes.map { $0.snapshotState() }

        let sidebarW: CGFloat? = {
            if AppSettings.sidebarVisible, !pendingSplitSetup {
                let w = sidebar.view.frame.width
                if w >= 140, w <= 260 { return w }
            }
            return previous?.sidebarWidth
        }()

        let splitRatios: [[CGFloat]]? = {
            if pendingSplitSetup { return previous?.splitRatios }
            var all: [[CGFloat]] = []
            for split in contentSplits {
                let subviews = split.arrangedSubviews
                guard subviews.count > 1 else {
                    all.append([])
                    continue
                }
                let total = split.isVertical ? split.bounds.width : split.bounds.height
                guard total > 100 else { return previous?.splitRatios }
                var ratios: [CGFloat] = []
                var acc: CGFloat = 0
                for idx in 0..<(subviews.count - 1) {
                    let sub = subviews[idx]
                    acc += split.isVertical ? sub.frame.width : sub.frame.height
                    ratios.append(min(0.85, max(0.15, acc / total)))
                    acc += split.dividerThickness
                }
                all.append(ratios)
            }
            return all
        }()

        let frameString: String? = {
            if let f = explicitFrame ?? view.window?.frame, f.width >= 900, f.height >= 500 {
                return NSStringFromRect(f)
            }
            return previous?.windowFrame
        }()

        AppSettings.lastSession = LastSessionState(
            layout: currentLayout,
            panes: snapshots,
            activePaneIndex: activeIdx,
            sidebarVisible: AppSettings.sidebarVisible,
            sidebarWidth: sidebarW,
            splitRatios: splitRatios,
            windowFrame: frameString
        )
    }

    // MARK: - NSSplitViewDelegate

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        if splitView === outerSplit {
            return sidebar.view.isHidden ? 0 : 148
        }
        return 180
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        if splitView === outerSplit {
            return sidebar.view.isHidden ? 0 : 250
        }
        let total = splitView.isVertical ? splitView.bounds.width : splitView.bounds.height
        return max(180, total - 180)
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        layoutRightArea()
        updateGlobalWallpaper()
        if !pendingSplitSetup && !isRestoringSession && view.window != nil {
            schedulePersistSession()
        }
    }

    // MARK: - PaneDelegate / SidebarDelegate

    func paneDidBecomeActive(_ pane: PaneViewController) {
        if activePane === pane { return }
        activePane = pane
        updatePaneBorders()
        view.window?.title = windowTitle()
        toolbarController?.syncState()
        refreshQuickLookIfVisible()
        persistSession()
    }

    func paneDidChangeState(_ pane: PaneViewController) {
        if isRestoringSession { return }
        AppSettings.savePaneURLs(panes.map(\.currentURL))
        AppSettings.saveViewModes(panes.map(\.paneViewMode))
        AppSettings.saveSortKeys(panes.map(\.paneSortKey))
        persistSession()
        if pane === activePane {
            view.window?.title = windowTitle()
            toolbarController?.syncState()
            refreshQuickLookIfVisible()
        }
    }

    func paneSelectionDidChange(_ pane: PaneViewController) {
        if pane === activePane {
            refreshQuickLookIfVisible()
        }
    }

    // MARK: - macOS 快速查看（Quick Look 空格预览）

    @discardableResult
    func toggleQuickLook() -> Bool {
        if QLPreviewPanel.sharedPreviewPanelExists(),
           let panel = QLPreviewPanel.shared(),
           panel.isVisible {
            panel.orderOut(nil)
            return true
        }
        let urls = activePane.selectedURLs()
        guard !urls.isEmpty, let panel = QLPreviewPanel.shared() else { return false }
        quickLookURLs = urls
        panel.updateController()
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
        return true
    }

    func refreshQuickLookIfVisible() {
        guard QLPreviewPanel.sharedPreviewPanelExists(),
              let panel = QLPreviewPanel.shared(),
              panel.isVisible else { return }
        let urls = activePane.selectedURLs()
        guard !urls.isEmpty else { return }
        quickLookURLs = urls
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        true
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        quickLookPanel = panel
        let urls = activePane.selectedURLs()
        if !urls.isEmpty { quickLookURLs = urls }
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        if panel.dataSource === self { panel.dataSource = nil }
        if panel.delegate === self { panel.delegate = nil }
        quickLookPanel = nil
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        quickLookURLs.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        guard quickLookURLs.indices.contains(index) else { return nil }
        return quickLookURLs[index] as NSURL
    }

    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard let event, event.type == .keyDown else { return false }
        // 空格键再次按下：关闭快速查看
        if event.keyCode == 49 {
            panel.orderOut(nil)
            return true
        }
        // 上下左右方向键：单选文件时直接在活动窗格中切换选中项并同步更新预览；
        // 多选文件时左右键交给 Quick Look 原生在已选多图间翻页。
        let arrowKeys: Set<UInt16> = [123, 124, 125, 126]
        if arrowKeys.contains(event.keyCode) {
            if quickLookURLs.count > 1 && (event.keyCode == 123 || event.keyCode == 124) {
                return false
            }
            if activePane.handleQuickLookNavigationKey(event) {
                refreshQuickLookIfVisible()
                return true
            }
        }
        return false
    }

    func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: (any QLPreviewItem)!) -> NSRect {
        guard let url = item?.previewItemURL else { return .zero }
        return activePane.screenRect(for: url)
    }

    func pane(_ pane: PaneViewController, openInOtherPane url: URL) {
        let target = panes.first { $0 !== pane } ?? pane
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
            target.navigate(to: url)
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    func pane(_ pane: PaneViewController, openInNewWindow url: URL) {
        onOpenInNewWindow?(url)
    }

    func pane(_ pane: PaneViewController, transferTabAt index: Int, toTabBar targetBar: PaneTabBarView, at targetIndex: Int) {
        guard let targetPane = panes.first(where: { $0.ownsTabBar(targetBar) }),
              targetPane !== pane,
              let transferred = pane.detachOrCopyTab(at: index) else { return }
        targetPane.insertTab(transferred, at: targetIndex)
        targetPane.activate()
        persistSession()
    }

    func sidebar(_ sidebar: SidebarViewController, didSelect url: URL) {
        activePane.navigate(to: url)
        activePane.activate()
    }

    func sidebarDidSelectRecents(_ sidebar: SidebarViewController) {
        activePane.showRecents()
        activePane.activate()
    }

    func sidebar(_ sidebar: SidebarViewController, didSelectTag tag: FinderTagItem) {
        activePane.showTag(tag)
        activePane.activate()
    }

    func sidebar(_ sidebar: SidebarViewController, didRequestOpenNAS mount: NASMount, inNewTab: Bool, inOtherPane: Bool) {
        openNAS(mount, inNewTab: inNewTab, inOtherPane: inOtherPane)
    }

    func sidebar(_ sidebar: SidebarViewController, didSelectWorkspace workspace: SavedWorkspace) {
        loadWorkspace(workspace)
    }

    func sidebarDidRequestSaveWorkspace(_ sidebar: SidebarViewController) {
        promptSaveWorkspace()
    }

    func sidebar(_ sidebar: SidebarViewController, didUpdateWorkspace workspace: SavedWorkspace) {
        updateWorkspace(workspace)
    }

    func sidebar(_ sidebar: SidebarViewController, didRenameWorkspace workspace: SavedWorkspace) {
        promptRenameWorkspace(workspace)
    }

    func sidebar(_ sidebar: SidebarViewController, didCopyStashedURLs urls: [URL], move: Bool) {
        copyStashedItemsToActivePane(urls, move: move)
    }

    @objc private func handleOpenNASNotification(_ note: Notification) {
        guard !isStandalone, let mount = note.object as? NASMount else { return }
        openNAS(mount, inNewTab: true, inOtherPane: false)
        view.window?.makeKeyAndOrderFront(nil)
    }

    func openNAS(_ mount: NASMount, inNewTab: Bool, inOtherPane: Bool) {
        let targetPane: PaneViewController = inOtherPane ? (panes.first { $0 !== activePane } ?? activePane) : activePane
        let openAt: (URL) -> Void = { url in
            if inNewTab {
                targetPane.newTab(url: url)
            } else {
                targetPane.navigate(to: url)
            }
            targetPane.activate()
        }

        let url = NASManager.shared.effectiveURL(for: mount)
        if NASManager.shared.isMounted(mount) || NASManager.shared.isSMBMounted(at: url.path) {
            openAt(url)
            return
        }

        targetPane.showTransientStatus(L("正在连接 NAS「\(mount.displayName)」…"))
        NASManager.shared.mountAsync(mount) { ok, mountedURL, errorMessage in
            if ok {
                openAt(mountedURL)
                targetPane.showTransientStatus(L("已连接 NAS「\(mount.displayName)」"))
            } else {
                let reason = errorMessage ?? L("未知错误")
                targetPane.showTransientStatus(L("连接 NAS 失败：\(reason)"))
                Dialog.alert(
                    title: L("无法连接 NAS「\(mount.displayName)」"),
                    message: "\(reason)\n\n\(L("建议：请确认系统「设置 → 隐私与安全性 → 本地网络」已允许 XSpace，或在偏好设置移除该 NAS 后重新添加。"))",
                    window: self.view.window
                )
            }
        }
    }

    func sidebarCurrentURL(_ sidebar: SidebarViewController) -> URL { activePane.currentURL }

    func sidebarDidRequestAddBookmark(_ sidebar: SidebarViewController) {
        AppSettings.addBookmark(activePane.currentURL)
    }

    func sidebarDidDropFiles(_ sidebar: SidebarViewController) {
        panes.forEach { $0.refresh() }
    }

    private func windowTitle() -> String {
        let name = QuickAccessItem.localizedDisplayName(for: activePane.currentURL)
        return "XSpaceMac — \(name.isEmpty ? "/" : name)"
    }

    /// 清爽窗格焦点：由各窗格顶部标签栏的 2pt 强调条与路径胶囊状态标识活动窗格
    private func updatePaneBorders() {
        for pane in panes {
            let active = pane === activePane
            pane.view.wantsLayer = true
            pane.view.layer?.cornerRadius = 0
            pane.view.layer?.borderWidth = 0
            pane.view.layer?.borderColor = nil
            pane.setActive(active)
        }
    }

    // MARK: - 菜单转发

    func goBack() { activePane.goBack() }
    func goForward() { activePane.goForward() }
    func goUp() { activePane.goUp() }
    func refresh() { activePane.refresh() }

    func undo() {
        guard let title = FileUndoStack.shared.undo() else {
            activePane.showTransientStatus(L("没有可撤销的操作"))
            return
        }
        panes.forEach { $0.refresh() }
        activePane.showTransientStatus(L("已撤销：\(title)"))
    }

    func newFolder() { activePane.newFolder() }
    func openSelected() { activePane.openSelected() }
    func renameSelected() { activePane.renameSelected() }
    func copySelected() { activePane.copySelected() }
    func cutSelected() { activePane.cutSelected() }
    func pasteHere() { activePane.pasteHere() }
    func pasteMoveHere() {
        activePane.pasteMoveHere()
        panes.forEach { if $0 !== activePane { $0.refresh() } }
    }
    func duplicateSelected() { activePane.duplicateSelected() }
    func copyPath() { activePane.copyPath() }
    func trashSelected() { activePane.trashSelected() }
    func trashSelectedWithoutConfirm() { activePane.trashSelectedItems(confirm: false) }
    func deleteSelectedPermanently() { activePane.deleteSelectedPermanently() }

    func emptyTrash(confirm: Bool = true) {
        let trashURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
        let count = (try? FileManager.default.contentsOfDirectory(at: trashURL, includingPropertiesForKeys: nil, options: []).count) ?? 0
        guard count > 0 else {
            activePane.showTransientStatus(L("废纸篓已经是空的"))
            return
        }
        if confirm && AppSettings.warnBeforeEmptyingTrash {
            let msg = L("确定要永久抹掉废纸篓中的 \(count) 个项目吗？此操作无法撤销。")
            guard Dialog.confirm(title: L("清倒废纸篓"), message: msg, confirmTitle: L("清倒废纸篓"), window: view.window) else { return }
        }
        let result = FileOperations.emptyUserTrash()
        panes.forEach { $0.refresh() }
        if !result.failures.isEmpty {
            Dialog.alert(title: L("部分项目未能删除"), message: result.failures.joined(separator: "\n"), window: view.window)
        } else if result.removed > 0 {
            activePane.showTransientStatus(L("已清倒废纸篓（\(result.removed) 个项目）"))
        }
    }
    func selectAll() { activePane.selectAllItems() }
    func invertSelection() { activePane.invertSelection() }
    func toggleViewMode() { activePane.toggleViewMode() }
    func toggleHiddenFiles() { activePane.toggleHiddenFiles() }
    func sortByName() { activePane.sortByName() }
    func sortByModified() { activePane.sortByModified() }
    func sortBySize() { activePane.sortBySize() }
    func sortByKind() { activePane.sortByKind() }
    func sortAscendingOrder() { activePane.sortAscendingOrder() }
    func sortDescendingOrder() { activePane.sortDescendingOrder() }

    func toggleSidebar() {
        let visible = !AppSettings.sidebarVisible
        AppSettings.sidebarVisible = visible
        sidebar.view.isHidden = !visible
        outerSplit.setPosition(visible ? 168 : 0, ofDividerAt: 0)
        layoutRightArea()
        persistSession()
    }

    func focusSearch() {
        activePane.focusSearchField()
    }

    func goToPath() {
        activePane.showBashPath()
    }

    func goHome() { activePane.navigate(to: FileManager.default.homeDirectoryForCurrentUser) }
    func goDesktop() { activePane.navigate(to: FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser) }
    func goDocuments() { activePane.navigate(to: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser) }
    func goDownloads() { activePane.navigate(to: FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser) }
    func goApplications() { activePane.navigate(to: URL(fileURLWithPath: "/Applications")) }
    func goRoot() { activePane.navigate(to: URL(fileURLWithPath: "/")) }

    func focusPane(at index: Int) {
        guard index >= 0, index < panes.count else { return }
        panes[index].activate()
    }

    func addBookmark() { sidebarDidRequestAddBookmark(sidebar) }

    func resetPanes() {
        let defaults = AppSettings.defaultPaths()
        for (index, url) in defaults.enumerated() where index < panes.count {
            panes[index].navigate(to: url, addToHistory: false)
        }
        sidebar.rebuild()
        persistSession()
    }
}
