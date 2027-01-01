import AppKit

/// 单个窗格内的一个独立标签页状态
final class PaneTab {
    let id = UUID()
    var url: URL
    var historyStack: [URL]
    var historyIndex: Int
    var viewMode: PaneViewMode
    var sortKey: PaneSortKey
    var sortAscending: Bool
    var searchText: String = ""

    init(url: URL, viewMode: PaneViewMode, sortKey: PaneSortKey, sortAscending: Bool = true) {
        self.url = url
        self.historyStack = [url]
        self.historyIndex = 0
        self.viewMode = viewMode
        self.sortKey = sortKey
        self.sortAscending = sortAscending
    }

    var title: String {
        QuickAccessItem.localizedDisplayName(for: url)
    }
}

protocol PaneTabBarDelegate: AnyObject {
    func tabBar(_ bar: PaneTabBarView, didSelectTabAt index: Int)
    func tabBar(_ bar: PaneTabBarView, didCloseTabAt index: Int)
    func tabBarDidRequestNewTab(_ bar: PaneTabBarView)
    func tabBar(_ bar: PaneTabBarView, didDuplicateTabAt index: Int)
    func tabBar(_ bar: PaneTabBarView, didCloseOtherTabsExcept index: Int)
    func tabBar(_ bar: PaneTabBarView, didOpenTabInOtherPaneAt index: Int)
    func tabBar(_ bar: PaneTabBarView, didDropFiles urls: [URL], ontoTabAt index: Int, isCopy: Bool) -> Bool
    func tabBarDidActivatePane(_ bar: PaneTabBarView)
    func tabBar(_ bar: PaneTabBarView, didMoveTabFrom fromIndex: Int, to toIndex: Int)
    func tabBar(_ bar: PaneTabBarView, didTransferTabAt index: Int, to targetBar: PaneTabBarView, at targetIndex: Int)
}

/// 单个标签页胶囊视图
private final class PaneTabItemView: NSView {
    let index: Int
    let tab: PaneTab
    let isSelected: Bool
    let isActivePane: Bool
    let showClose: Bool

    var onMouseDown: ((NSEvent) -> Void)?
    var onClose: (() -> Void)?
    var onContextMenu: ((NSEvent) -> Void)?
    var onDropFiles: (([URL], Bool) -> Bool)?

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let closeButton = NSButton()
    private var isHovered = false { didSet { updateVisuals() } }
    private var isDropHighlighted = false { didSet { updateVisuals() } }
    private var trackingArea: NSTrackingArea?

    init(index: Int, tab: PaneTab, isSelected: Bool, isActivePane: Bool, showClose: Bool) {
        self.index = index
        self.tab = tab
        self.isSelected = isSelected
        self.isActivePane = isActivePane
        self.showClose = showClose
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        registerForDraggedTypes([.fileURL])

        let folderIcon: NSImage
        if FileOperations.isInTrash(tab.url) {
            folderIcon = NSWorkspace.shared.icon(forFileType: NSFileTypeForHFSTypeCode(OSType(kTrashIcon)))
        } else if NASManager.shared.isNetworkPath(tab.url.path) {
            folderIcon = NSWorkspace.shared.icon(forFileType: NSFileTypeForHFSTypeCode(OSType(kGenericFileServerIcon)))
        } else {
            let base = NSWorkspace.shared.icon(forFile: tab.url.path)
            if let primary = FinderTags.primaryColor(for: FinderTags.readTags(for: tab.url)) {
                folderIcon = FinderTags.tintedFolderIcon(base: base, color: primary)
            } else {
                folderIcon = base
            }
        }
        folderIcon.size = NSSize(width: 14, height: 14)
        iconView.image = folderIcon
        iconView.imageScaling = .scaleProportionallyDown
        addSubview(iconView)

        titleLabel.stringValue = tab.title
        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: isSelected ? .medium : .regular)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        titleLabel.drawsBackground = false
        titleLabel.isBezeled = false
        addSubview(titleLabel)

        closeButton.bezelStyle = .regularSquare
        closeButton.isBordered = false
        closeButton.image = Symbol.image("xmark", fallback: "NSStopProgressTemplate")
        closeButton.imagePosition = .imageOnly
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.wantsLayer = true
        closeButton.layer?.cornerRadius = 4
        addSubview(closeButton)

        toolTip = tab.url.path
        updateVisuals()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let w = bounds.width
        iconView.frame = NSRect(x: 7, y: floor((h - 14) / 2), width: 14, height: 14)
        let closeW: CGFloat = (showClose && (isHovered || isSelected)) ? 16 : 0
        closeButton.isHidden = closeW == 0
        closeButton.frame = NSRect(x: w - 20, y: floor((h - 15) / 2), width: 15, height: 15)
        let textX: CGFloat = 25
        let rightPad: CGFloat = closeW > 0 ? 22 : 7
        titleLabel.frame = NSRect(x: textX, y: floor((h - 15) / 2), width: max(16, w - textX - rightPad), height: 15)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateVisuals()
    }

    private func updateVisuals() {
        let fillColor: NSColor
        if isDropHighlighted {
            fillColor = NSColor.controlAccentColor.withAlphaComponent(0.22)
        } else if isSelected {
            fillColor = QSpaceTheme.activeTabFill(activePane: isActivePane, in: self)
        } else if isHovered {
            fillColor = QSpaceTheme.hoverTabFill(in: self)
        } else {
            fillColor = .clear
        }
        layer?.backgroundColor = QSpaceTheme.cgColor(fillColor, in: self)

        if isDropHighlighted {
            layer?.borderWidth = 1.2
            layer?.borderColor = QSpaceTheme.cgColor(NSColor.controlAccentColor, in: self)
        } else if isSelected {
            layer?.borderWidth = 0.75
            let border = isActivePane
                ? NSColor.controlAccentColor.withAlphaComponent(0.32)
                : QSpaceTheme.hairlineColor(in: self)
            layer?.borderColor = QSpaceTheme.cgColor(border, in: self)
        } else {
            layer?.borderWidth = 0
            layer?.borderColor = nil
        }

        titleLabel.textColor = isSelected ? .labelColor : .secondaryLabelColor
        needsLayout = true
    }

    @objc private func closeTapped() { onClose?() }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func mouseDown(with event: NSEvent) {
        let localPoint = convert(event.locationInWindow, from: nil)
        if !closeButton.isHidden, closeButton.frame.contains(localPoint) {
            return
        }
        onMouseDown?(event)
    }

    func setDraggingVisual(_ dragging: Bool) {
        if dragging {
            shadow = NSShadow()
            layer?.masksToBounds = false
            layer?.shadowColor = NSColor.black.cgColor
            layer?.shadowOpacity = 0.24
            layer?.shadowRadius = 5
            layer?.shadowOffset = CGSize(width: 0, height: -1)
        } else {
            layer?.shadowOpacity = 0
            layer?.shadowRadius = 0
            shadow = nil
            alphaValue = 1.0
        }
    }

    override func otherMouseDown(with event: NSEvent) {
        if event.buttonNumber == 2, showClose {
            onClose?()
        } else {
            super.otherMouseDown(with: event)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onContextMenu?(event)
    }

    // 支持将文件直接拖拽到某个标签页上，移动到该标签页目录
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard extractedURLs(from: sender) != nil else { return [] }
        isDropHighlighted = true
        return sender.draggingSourceOperationMask.contains(.move) && !NSEvent.modifierFlags.contains(.option) ? .move : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard extractedURLs(from: sender) != nil else { return [] }
        return NSEvent.modifierFlags.contains(.option) ? .copy : .move
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isDropHighlighted = false
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDropHighlighted = false
        guard let urls = extractedURLs(from: sender) else { return false }
        let isCopy = NSEvent.modifierFlags.contains(.option)
        return onDropFiles?(urls, isCopy) ?? false
    }

    private func extractedURLs(from info: NSDraggingInfo) -> [URL]? {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              !urls.isEmpty else { return nil }
        return urls
    }
}

/// 仿 QSpace Pro 的窗格独立标签栏（位于每个窗格最顶部）
final class PaneTabBarView: NSView {
    static let barHeight: CGFloat = 28

    weak var delegate: PaneTabBarDelegate?
    private var tabs: [PaneTab] = []
    private var activeIndex: Int = 0
    private var isActivePane: Bool = false

    private let topAccentLine = NSView()
    private let bottomHairline = NSView()
    private let newTabButton = TooltipButton(frame: .zero)
    private let dropIndicator = NSView()
    private var itemViews: [PaneTabItemView] = []
    private var isDraggingTab = false
    private weak var activeDraggedView: PaneTabItemView?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        topAccentLine.wantsLayer = true
        addSubview(topAccentLine)

        bottomHairline.wantsLayer = true
        addSubview(bottomHairline)

        newTabButton.bezelStyle = .regularSquare
        newTabButton.isBordered = false
        newTabButton.image = Symbol.image("plus", fallback: "NSAddTemplate")
        newTabButton.imagePosition = .imageOnly
        newTabButton.contentTintColor = .secondaryLabelColor
        newTabButton.tooltipText = L("新建标签页 (⌘T)")
        newTabButton.target = self
        newTabButton.action = #selector(newTabTapped)
        newTabButton.wantsLayer = true
        newTabButton.layer?.cornerRadius = 5
        addSubview(newTabButton)

        dropIndicator.wantsLayer = true
        dropIndicator.layer?.cornerRadius = 1
        dropIndicator.isHidden = true
        addSubview(dropIndicator)

        updateColors()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func reload(tabs: [PaneTab], activeIndex: Int, isActivePane: Bool) {
        self.tabs = tabs
        self.activeIndex = activeIndex
        self.isActivePane = isActivePane
        if isDraggingTab { return }

        itemViews.forEach { $0.removeFromSuperview() }
        itemViews.removeAll()

        let showClose = tabs.count > 1
        for (idx, tab) in tabs.enumerated() {
            let item = PaneTabItemView(
                index: idx,
                tab: tab,
                isSelected: idx == activeIndex,
                isActivePane: isActivePane,
                showClose: showClose
            )
            item.onMouseDown = { [weak self] event in
                self?.handleTabMouseDown(at: idx, event: event)
            }
            item.onClose = { [weak self] in
                guard let self else { return }
                self.delegate?.tabBarDidActivatePane(self)
                self.delegate?.tabBar(self, didCloseTabAt: idx)
            }
            item.onContextMenu = { [weak self] event in
                self?.showTabMenu(for: idx, event: event)
            }
            item.onDropFiles = { [weak self] urls, isCopy in
                guard let self else { return false }
                return self.delegate?.tabBar(self, didDropFiles: urls, ontoTabAt: idx, isCopy: isCopy) ?? false
            }
            addSubview(item)
            itemViews.append(item)
        }
        updateColors()
        needsLayout = true
    }

    func setActivePane(_ active: Bool) {
        guard isActivePane != active else { return }
        reload(tabs: tabs, activeIndex: activeIndex, isActivePane: active)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        layer?.backgroundColor = QSpaceTheme.cgColor(
            QSpaceTheme.tabBarBackground(activePane: isActivePane, in: self),
            in: self
        )
        topAccentLine.layer?.backgroundColor = QSpaceTheme.cgColor(
            isActivePane ? NSColor.controlAccentColor : NSColor.clear,
            in: self
        )
        bottomHairline.layer?.backgroundColor = QSpaceTheme.cgColor(
            QSpaceTheme.hairlineColor(in: self),
            in: self
        )
        dropIndicator.layer?.backgroundColor = QSpaceTheme.cgColor(
            NSColor.controlAccentColor,
            in: self
        )
    }

    private func computeTabSlots() -> (slots: [NSRect], plusX: CGFloat, maxTabRightX: CGFloat) {
        let w = bounds.width
        let h = bounds.height
        let plusSize: CGFloat = 22
        let rightPad: CGFloat = 6
        let leftPad: CGFloat = 6
        let gap: CGFloat = 4
        let availableW = max(40, w - leftPad - rightPad - plusSize - gap)
        let count = max(1, itemViews.count)
        let idealW: CGFloat = min(168, max(54, floor((availableW - CGFloat(count - 1) * gap) / CGFloat(count))))

        var x = leftPad
        let tabH: CGFloat = h - 6
        let tabY: CGFloat = 3
        var slots: [NSRect] = []
        slots.reserveCapacity(itemViews.count)
        for _ in itemViews {
            let width = min(idealW, max(44, availableW - (x - leftPad)))
            slots.append(NSRect(x: x, y: tabY, width: width, height: tabH))
            x += width + gap
        }
        let plusX = min(w - plusSize - rightPad, max(leftPad, x))
        let maxRight = slots.last?.maxX ?? (leftPad + availableW)
        return (slots, plusX, maxRight)
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height

        topAccentLine.frame = NSRect(x: 0, y: h - 2, width: w, height: 2)
        bottomHairline.frame = NSRect(x: 0, y: 0, width: w, height: 1)

        let plusSize: CGFloat = 22
        let result = computeTabSlots()
        for (idx, item) in itemViews.enumerated() where idx < result.slots.count {
            if isDraggingTab && item === activeDraggedView { continue }
            item.frame = result.slots[idx]
        }
        newTabButton.frame = NSRect(x: result.plusX, y: floor((h - plusSize) / 2), width: plusSize, height: plusSize)
    }

    // MARK: - 标签页拖拽排序（同窗格实时滑动 + 跨窗格拖放）

    private func handleTabMouseDown(at initialIndex: Int, event downEvent: NSEvent) {
        delegate?.tabBarDidActivatePane(self)
        delegate?.tabBar(self, didSelectTabAt: initialIndex)
        layout()

        guard let window, itemViews.indices.contains(initialIndex) else { return }
        let draggedView = itemViews[initialIndex]
        let slots = computeTabSlots().slots
        guard slots.indices.contains(initialIndex) else { return }
        if draggedView.frame.width < 1 {
            draggedView.frame = slots[initialIndex]
        }

        let startPoint = convert(downEvent.locationInWindow, from: nil)
        let dragOffsetX = startPoint.x - draggedView.frame.minX

        var currentIndex = initialIndex
        var didStartDrag = false
        var hoveredExternalBar: PaneTabBarView?
        var externalInsertIndex: Int = 0
        let minX = slots.first?.minX ?? 6
        let maxX = max(minX, (slots.last?.maxX ?? bounds.width) - draggedView.frame.width)

        window.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], timeout: .infinity, mode: .eventTracking) { [weak self] event, stop in
            guard let self, let event else {
                stop.pointee = true
                return
            }

            switch event.type {
            case .leftMouseDragged:
                let localPt = self.convert(event.locationInWindow, from: nil)
                let dist = hypot(localPt.x - startPoint.x, localPt.y - startPoint.y)
                if !didStartDrag {
                    guard dist > 5 else { return }
                    didStartDrag = true
                    self.isDraggingTab = true
                    self.activeDraggedView = draggedView
                    self.addSubview(draggedView, positioned: .above, relativeTo: nil)
                    draggedView.setDraggingVisual(true)
                }

                // 检测是否拖到同一窗口中其他窗格的标签栏上
                let outsideSelfBand = localPt.y < -18 || localPt.y > self.bounds.height + 18 || localPt.x < -20 || localPt.x > self.bounds.width + 20
                let externalTarget: PaneTabBarView? = outsideSelfBand ? self.findOtherTabBar(at: event.locationInWindow, in: window) : nil

                if let targetBar = externalTarget {
                    if hoveredExternalBar !== targetBar {
                        hoveredExternalBar?.hideExternalDropIndicator()
                        hoveredExternalBar = targetBar
                    }
                    // 拖出到其他窗格时，把原窗格内临时让位的标签归位，保持索引与视觉一致
                    if currentIndex != initialIndex, self.itemViews.indices.contains(currentIndex) {
                        let moved = self.itemViews.remove(at: currentIndex)
                        self.itemViews.insert(moved, at: initialIndex)
                        currentIndex = initialIndex
                        NSAnimationContext.runAnimationGroup { ctx in
                            ctx.duration = 0.14
                            for (idx, item) in self.itemViews.enumerated() where idx < slots.count {
                                item.animator().frame = slots[idx]
                            }
                        }
                    }
                    externalInsertIndex = targetBar.showExternalDropIndicator(at: event.locationInWindow)
                    draggedView.alphaValue = 0.45
                } else {
                    if let prev = hoveredExternalBar {
                        prev.hideExternalDropIndicator()
                        hoveredExternalBar = nil
                    }
                    draggedView.alphaValue = 1.0

                    // 同窗格内水平实时拖拽重排：
                    // 用相邻槽位中点作为切换阈值（跨过相邻槽位一半即换位），并加轻微迟滞避免边界抖动
                    if self.itemViews.count > 1 {
                        let clampedX = min(maxX, max(minX, localPt.x - dragOffsetX))
                        var f = draggedView.frame
                        f.origin.x = clampedX
                        draggedView.frame = f

                        let midX = f.midX
                        let hysteresis: CGFloat = 6
                        var targetIdx = currentIndex

                        // 向右跨过后续槽位
                        while targetIdx < slots.count - 1 {
                            let boundary = (slots[targetIdx].midX + slots[targetIdx + 1].midX) * 0.5
                            if midX >= boundary + hysteresis {
                                targetIdx += 1
                            } else {
                                break
                            }
                        }
                        // 向左跨过前面槽位
                        while targetIdx > 0 {
                            let boundary = (slots[targetIdx - 1].midX + slots[targetIdx].midX) * 0.5
                            if midX <= boundary - hysteresis {
                                targetIdx -= 1
                            } else {
                                break
                            }
                        }

                        if targetIdx != currentIndex, self.itemViews.indices.contains(currentIndex) {
                            let moved = self.itemViews.remove(at: currentIndex)
                            self.itemViews.insert(moved, at: targetIdx)
                            currentIndex = targetIdx

                            NSAnimationContext.runAnimationGroup { ctx in
                                ctx.duration = 0.14
                                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                                for (idx, item) in self.itemViews.enumerated() where item !== draggedView && idx < slots.count {
                                    item.animator().frame = slots[idx]
                                }
                            }
                        }
                    }
                }

            case .leftMouseUp:
                stop.pointee = true
                let finalExternalBar = hoveredExternalBar
                finalExternalBar?.hideExternalDropIndicator()
                hoveredExternalBar = nil

                guard didStartDrag else { return }
                draggedView.setDraggingVisual(false)
                self.isDraggingTab = false
                self.activeDraggedView = nil

                if let targetBar = finalExternalBar {
                    // 跨窗格移动标签页
                    self.delegate?.tabBar(self, didTransferTabAt: initialIndex, to: targetBar, at: externalInsertIndex)
                } else if currentIndex != initialIndex {
                    // 同窗格完成排序，通知控制器更新 tabs 数组并自动持久化会话
                    self.delegate?.tabBar(self, didMoveTabFrom: initialIndex, to: currentIndex)
                } else if slots.indices.contains(currentIndex) {
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0.12
                        ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        draggedView.animator().frame = slots[currentIndex]
                    }
                }

            default:
                break
            }
        }
    }

    private func findOtherTabBar(at windowPoint: NSPoint, in window: NSWindow) -> PaneTabBarView? {
        guard let contentView = window.contentView else { return nil }
        let pt = contentView.convert(windowPoint, from: nil)
        var hit = contentView.hitTest(pt)
        while let view = hit {
            if let bar = view as? PaneTabBarView, bar !== self {
                return bar
            }
            hit = view.superview
        }
        return nil
    }

    /// 跨窗格拖入时显示蓝色插入竖线，并返回目标插入位置索引
    func showExternalDropIndicator(at windowPoint: NSPoint) -> Int {
        let localPt = convert(windowPoint, from: nil)
        let slots = computeTabSlots().slots
        var insertIndex = slots.count
        var indicatorX: CGFloat = (slots.last?.maxX ?? 6) + 2

        for (idx, slot) in slots.enumerated() {
            if localPt.x < slot.midX {
                insertIndex = idx
                indicatorX = idx == 0 ? max(2, slot.minX - 2) : (slots[idx - 1].maxX + slot.minX) / 2
                break
            }
        }

        dropIndicator.frame = NSRect(x: floor(indicatorX) - 1, y: 4, width: 2, height: max(8, bounds.height - 8))
        addSubview(dropIndicator, positioned: .above, relativeTo: nil)
        dropIndicator.isHidden = false
        return insertIndex
    }

    func hideExternalDropIndicator() {
        dropIndicator.isHidden = true
    }

    override func mouseDown(with event: NSEvent) {
        delegate?.tabBarDidActivatePane(self)
        if event.clickCount == 2 {
            delegate?.tabBarDidRequestNewTab(self)
        }
    }

    @objc private func newTabTapped() {
        delegate?.tabBarDidActivatePane(self)
        delegate?.tabBarDidRequestNewTab(self)
    }

    private func showTabMenu(for index: Int, event: NSEvent) {
        delegate?.tabBarDidActivatePane(self)
        let menu = NSMenu()
        let newItem = NSMenuItem(title: L("新建标签页"), action: #selector(menuNewTab), keyEquivalent: "")
        newItem.target = self
        menu.addItem(newItem)

        let dupItem = NSMenuItem(title: L("复制标签页"), action: #selector(menuDuplicateTab(_:)), keyEquivalent: "")
        dupItem.target = self
        dupItem.tag = index
        menu.addItem(dupItem)

        let otherPaneItem = NSMenuItem(title: L("在其他窗格中打开"), action: #selector(menuOpenInOtherPane(_:)), keyEquivalent: "")
        otherPaneItem.target = self
        otherPaneItem.tag = index
        menu.addItem(otherPaneItem)

        menu.addItem(.separator())

        let closeItem = NSMenuItem(title: L("关闭标签页"), action: #selector(menuCloseTab(_:)), keyEquivalent: "")
        closeItem.target = self
        closeItem.tag = index
        closeItem.isEnabled = tabs.count > 1
        menu.addItem(closeItem)

        let closeOthersItem = NSMenuItem(title: L("关闭其他标签页"), action: #selector(menuCloseOtherTabs(_:)), keyEquivalent: "")
        closeOthersItem.target = self
        closeOthersItem.tag = index
        closeOthersItem.isEnabled = tabs.count > 1
        menu.addItem(closeOthersItem)

        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func menuNewTab() { delegate?.tabBarDidRequestNewTab(self) }
    @objc private func menuDuplicateTab(_ sender: NSMenuItem) { delegate?.tabBar(self, didDuplicateTabAt: sender.tag) }
    @objc private func menuOpenInOtherPane(_ sender: NSMenuItem) { delegate?.tabBar(self, didOpenTabInOtherPaneAt: sender.tag) }
    @objc private func menuCloseTab(_ sender: NSMenuItem) { delegate?.tabBar(self, didCloseTabAt: sender.tag) }
    @objc private func menuCloseOtherTabs(_ sender: NSMenuItem) { delegate?.tabBar(self, didCloseOtherTabsExcept: sender.tag) }
}
