import AppKit

/// QSpace Pro 风格的文件暂存架状态管理（支持跨目录收集、拖拽进出、批量复制/移动）
final class StashManager {
    static let shared = StashManager()

    private(set) var items: [URL] = []

    private init() {
        let saved = AppSettings.stashPaths
        items = saved
            .map { URL(fileURLWithPath: $0).standardizedFileURL }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    var count: Int { items.count }

    func add(_ urls: [URL]) {
        var changed = false
        for raw in urls {
            let url = raw.standardizedFileURL
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            if !items.contains(where: { $0.path == url.path }) {
                items.append(url)
                changed = true
            }
        }
        if changed { persist() }
    }

    func remove(_ url: URL) {
        let before = items.count
        items.removeAll { $0.path == url.standardizedFileURL.path }
        if items.count != before { persist() }
    }

    func removeInvalid() {
        let before = items.count
        items.removeAll { !FileManager.default.fileExists(atPath: $0.path) }
        if items.count != before { persist() }
    }

    func clear() {
        guard !items.isEmpty else { return }
        items.removeAll()
        persist()
    }

    private func persist() {
        AppSettings.stashPaths = items.map(\.path)
        NotificationCenter.default.post(name: .xspaceStashChanged, object: nil)
    }
}

/// 暂存架表格：支持外部拖入以及从暂存架拖出到任意窗格或访达
private final class StashTableView: NSTableView {
    var onDropURLs: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
        setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        setDraggingSourceOperationMask([.copy, .move], forLocal: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        extractURLs(from: sender).isEmpty ? [] : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        extractURLs(from: sender).isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = extractURLs(from: sender)
        guard !urls.isEmpty else { return false }
        onDropURLs?(urls)
        return true
    }

    private func extractURLs(from info: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL]) ?? []
    }
}

/// 工具栏「暂存架」弹窗（仿 QSpace Pro `JHSStashShelfPopViewController`）
final class StashPopoverController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    var onCopyToActivePane: (([URL]) -> Void)?
    var onMoveToActivePane: (([URL]) -> Void)?
    var onTogglePinBar: (() -> Void)?
    var onRevealInPane: ((URL) -> Void)?

    private let tableView = StashTableView()
    private let scrollView = NSScrollView()
    private let emptyHint = NSTextField(labelWithString: L("将文件拖到这里，或右键选择「添加到暂存架」\n切换目录后再一键复制/移动到当前窗格"))
    private let countLabel = NSTextField(labelWithString: "")
    private let copyBtn = NSButton()
    private let moveBtn = NSButton()
    private let clearBtn = NSButton()
    private let pinBtn = NSButton()

    private var items: [URL] { StashManager.shared.items }

    override func loadView() {
        let root = StashDropContainerView(frame: NSRect(x: 0, y: 0, width: 356, height: 392))
        root.onDropURLs = { urls in StashManager.shared.add(urls) }

        let title = NSTextField(labelWithString: L("文件暂存架"))
        title.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        title.textColor = .labelColor
        title.frame = NSRect(x: 14, y: 358, width: 120, height: 20)
        root.addSubview(title)

        countLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        countLabel.textColor = .secondaryLabelColor
        countLabel.frame = NSRect(x: 120, y: 360, width: 80, height: 16)
        root.addSubview(countLabel)

        pinBtn.title = AppSettings.stashBarPinned ? L("取消固定") : L("固定到底部")
        pinBtn.bezelStyle = .rounded
        pinBtn.controlSize = .small
        pinBtn.target = self
        pinBtn.action = #selector(togglePinTapped)
        pinBtn.frame = NSRect(x: 254, y: 356, width: 88, height: 24)
        root.addSubview(pinBtn)

        let topSep = NSBox(frame: NSRect(x: 0, y: 348, width: 356, height: 1))
        topSep.boxType = .separator
        root.addSubview(topSep)

        scrollView.frame = NSRect(x: 0, y: 46, width: 356, height: 302)
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("stash"))
        col.width = 340
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.rowHeight = 44
        tableView.backgroundColor = .clear
        tableView.allowsMultipleSelection = true
        tableView.dataSource = self
        tableView.delegate = self
        tableView.onDropURLs = { urls in StashManager.shared.add(urls) }
        scrollView.documentView = tableView
        root.addSubview(scrollView)

        emptyHint.font = NSFont.systemFont(ofSize: 12)
        emptyHint.textColor = .secondaryLabelColor
        emptyHint.alignment = .center
        emptyHint.maximumNumberOfLines = 3
        emptyHint.frame = NSRect(x: 24, y: 170, width: 308, height: 48)
        root.addSubview(emptyHint)

        let bottomSep = NSBox(frame: NSRect(x: 0, y: 45, width: 356, height: 1))
        bottomSep.boxType = .separator
        root.addSubview(bottomSep)

        copyBtn.title = L("复制到此处")
        copyBtn.bezelStyle = .rounded
        copyBtn.controlSize = .small
        copyBtn.target = self
        copyBtn.action = #selector(copyTapped)
        copyBtn.frame = NSRect(x: 12, y: 10, width: 96, height: 26)
        root.addSubview(copyBtn)

        moveBtn.title = L("移动到此处")
        moveBtn.bezelStyle = .rounded
        moveBtn.controlSize = .small
        moveBtn.target = self
        moveBtn.action = #selector(moveTapped)
        moveBtn.frame = NSRect(x: 114, y: 10, width: 96, height: 26)
        root.addSubview(moveBtn)

        clearBtn.title = L("清空")
        clearBtn.bezelStyle = .rounded
        clearBtn.controlSize = .small
        clearBtn.target = self
        clearBtn.action = #selector(clearTapped)
        clearBtn.frame = NSRect(x: 286, y: 10, width: 58, height: 26)
        root.addSubview(clearBtn)

        view = root
        NotificationCenter.default.addObserver(
            self, selector: #selector(stashChanged),
            name: .xspaceStashChanged, object: nil
        )
        reloadData()
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func stashChanged() { reloadData() }

    func reloadData() {
        StashManager.shared.removeInvalid()
        let empty = items.isEmpty
        emptyHint.isHidden = !empty
        countLabel.stringValue = empty ? "" : "(\(items.count))"
        copyBtn.isEnabled = !empty
        moveBtn.isEnabled = !empty
        clearBtn.isEnabled = !empty
        pinBtn.title = AppSettings.stashBarPinned ? L("取消固定") : L("固定到底部")
        tableView.reloadData()
    }

    private func targetURLs() -> [URL] {
        let selected = tableView.selectedRowIndexes.compactMap { row -> URL? in
            items.indices.contains(row) ? items[row] : nil
        }
        return selected.isEmpty ? items : selected
    }

    @objc private func copyTapped() {
        let urls = targetURLs()
        guard !urls.isEmpty else { return }
        onCopyToActivePane?(urls)
    }

    @objc private func moveTapped() {
        let urls = targetURLs()
        guard !urls.isEmpty else { return }
        onMoveToActivePane?(urls)
    }

    @objc private func clearTapped() {
        StashManager.shared.clear()
    }

    @objc private func togglePinTapped() {
        onTogglePinBar?()
        pinBtn.title = AppSettings.stashBarPinned ? L("取消固定") : L("固定到底部")
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard items.indices.contains(row) else { return nil }
        return items[row] as NSURL
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let url = items[row]
        let cell = StashRowCellView(frame: NSRect(x: 0, y: 0, width: 340, height: 44))
        cell.configure(url: url)
        cell.onRemove = { StashManager.shared.remove(url) }
        cell.onReveal = { [weak self] in self?.onRevealInPane?(url.deletingLastPathComponent()) }
        return cell
    }
}

private final class StashRowCellView: NSTableCellView {
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")
    private let revealBtn = NSButton()
    private let removeBtn = NSButton()

    var onReveal: (() -> Void)?
    var onRemove: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        iconView.imageScaling = .scaleProportionallyDown
        addSubview(iconView)

        nameLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        nameLabel.textColor = .labelColor
        nameLabel.lineBreakMode = .byTruncatingMiddle
        addSubview(nameLabel)

        pathLabel.font = NSFont.systemFont(ofSize: 10.5)
        pathLabel.textColor = .secondaryLabelColor
        pathLabel.lineBreakMode = .byTruncatingHead
        addSubview(pathLabel)

        revealBtn.bezelStyle = .regularSquare
        revealBtn.isBordered = false
        revealBtn.image = Symbol.image("folder")
        revealBtn.imagePosition = .imageOnly
        revealBtn.contentTintColor = .secondaryLabelColor
        revealBtn.toolTip = L("定位所在目录")
        revealBtn.target = self
        revealBtn.action = #selector(revealTapped)
        addSubview(revealBtn)

        removeBtn.bezelStyle = .regularSquare
        removeBtn.isBordered = false
        removeBtn.image = Symbol.image("xmark.circle.fill")
        removeBtn.imagePosition = .imageOnly
        removeBtn.contentTintColor = .tertiaryLabelColor
        removeBtn.toolTip = L("从暂存架移除")
        removeBtn.target = self
        removeBtn.action = #selector(removeTapped)
        addSubview(removeBtn)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(url: URL) {
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 24, height: 24)
        iconView.image = icon
        nameLabel.stringValue = url.lastPathComponent
        pathLabel.stringValue = url.deletingLastPathComponent().path
        toolTip = url.path
    }

    override func layout() {
        super.layout()
        iconView.frame = NSRect(x: 10, y: 10, width: 24, height: 24)
        removeBtn.frame = NSRect(x: bounds.width - 26, y: 13, width: 18, height: 18)
        revealBtn.frame = NSRect(x: bounds.width - 50, y: 13, width: 18, height: 18)
        let textW = max(60, bounds.width - 42 - 58)
        nameLabel.frame = NSRect(x: 42, y: 21, width: textW, height: 17)
        pathLabel.frame = NSRect(x: 42, y: 6, width: textW, height: 14)
    }

    @objc private func revealTapped() { onReveal?() }
    @objc private func removeTapped() { onRemove?() }
}

private final class StashDropContainerView: NSView {
    var onDropURLs: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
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

/// 单个可拖拽的文件卡片芯片（用于固定在主窗口底部的横向暂存架条）
private final class StashChipView: NSView, NSDraggingSource {
    let url: URL
    var onRemove: (() -> Void)?
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let closeBtn = NSButton()
    private var dragStartPoint: NSPoint = .zero

    init(url: URL) {
        self.url = url
        super.init(frame: NSRect(x: 0, y: 0, width: 148, height: 34))
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.borderWidth = 0.75

        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 18, height: 18)
        iconView.image = icon
        iconView.imageScaling = .scaleProportionallyDown
        addSubview(iconView)

        titleLabel.stringValue = url.lastPathComponent
        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingMiddle
        addSubview(titleLabel)

        closeBtn.bezelStyle = .regularSquare
        closeBtn.isBordered = false
        closeBtn.image = Symbol.image("xmark")
        closeBtn.imagePosition = .imageOnly
        closeBtn.contentTintColor = .secondaryLabelColor
        closeBtn.target = self
        closeBtn.action = #selector(removeTapped)
        addSubview(closeBtn)

        toolTip = url.path
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        layer?.backgroundColor = QSpaceTheme.cgColor(QSpaceTheme.stashChipBackground(in: self), in: self)
        layer?.borderColor = QSpaceTheme.cgColor(QSpaceTheme.hairlineColor(in: self), in: self)
    }

    override func layout() {
        super.layout()
        iconView.frame = NSRect(x: 8, y: 8, width: 18, height: 18)
        closeBtn.frame = NSRect(x: bounds.width - 20, y: 9, width: 14, height: 16)
        titleLabel.frame = NSRect(x: 30, y: 9, width: max(30, bounds.width - 54), height: 16)
    }

    @objc private func removeTapped() { onRemove?() }

    override func mouseDown(with event: NSEvent) {
        dragStartPoint = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard hypot(p.x - dragStartPoint.x, p.y - dragStartPoint.y) > 4 else { return }
        let draggingItem = NSDraggingItem(pasteboardWriter: url as NSURL)
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 32, height: 32)
        draggingItem.setDraggingFrame(NSRect(x: p.x - 16, y: p.y - 16, width: 32, height: 32), contents: icon)
        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .move]
    }
}

/// 固定在主窗口底部的横向文件暂存架（QSpace Pro Stash Shelf 停靠模式）
final class StashBarView: NSView {
    static let barHeight: CGFloat = 54

    var onCopyAll: (([URL]) -> Void)?
    var onMoveAll: (([URL]) -> Void)?
    var onCloseBar: (() -> Void)?

    private let topHairline = NSView()
    private let titleIcon = NSImageView()
    private let titleLabel = NSTextField(labelWithString: L("暂存架"))
    private let scrollView = NSScrollView()
    private let chipsContainer = NSView()
    private let emptyLabel = NSTextField(labelWithString: L("将任意窗格文件拖到这里暂存，可跨目录一键复制/移动"))
    private let copyBtn = NSButton()
    private let moveBtn = NSButton()
    private let clearBtn = NSButton()
    private let closeBtn = NSButton()
    private var isDropActive = false { didSet { updateColors() } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        registerForDraggedTypes([.fileURL])

        topHairline.wantsLayer = true
        addSubview(topHairline)

        titleIcon.image = Symbol.image("tray.and.arrow.down")
        titleIcon.contentTintColor = .controlAccentColor
        addSubview(titleIcon)

        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        titleLabel.textColor = .labelColor
        addSubview(titleLabel)

        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.documentView = chipsContainer
        addSubview(scrollView)

        emptyLabel.font = NSFont.systemFont(ofSize: 11.5)
        emptyLabel.textColor = .secondaryLabelColor
        addSubview(emptyLabel)

        copyBtn.title = L("复制到此处")
        copyBtn.bezelStyle = .rounded
        copyBtn.controlSize = .small
        copyBtn.target = self
        copyBtn.action = #selector(copyTapped)
        addSubview(copyBtn)

        moveBtn.title = L("移动到此处")
        moveBtn.bezelStyle = .rounded
        moveBtn.controlSize = .small
        moveBtn.target = self
        moveBtn.action = #selector(moveTapped)
        addSubview(moveBtn)

        clearBtn.title = L("清空")
        clearBtn.bezelStyle = .rounded
        clearBtn.controlSize = .small
        clearBtn.target = self
        clearBtn.action = #selector(clearTapped)
        addSubview(clearBtn)

        closeBtn.bezelStyle = .regularSquare
        closeBtn.isBordered = false
        closeBtn.image = Symbol.image("xmark")
        closeBtn.imagePosition = .imageOnly
        closeBtn.contentTintColor = .secondaryLabelColor
        closeBtn.toolTip = L("收起暂存架栏")
        closeBtn.target = self
        closeBtn.action = #selector(closeTapped)
        addSubview(closeBtn)

        NotificationCenter.default.addObserver(self, selector: #selector(reloadItems), name: .xspaceStashChanged, object: nil)
        updateColors()
        reloadItems()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { NotificationCenter.default.removeObserver(self) }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        let bg = isDropActive
            ? NSColor.controlAccentColor.withAlphaComponent(0.14)
            : QSpaceTheme.stashBarBackground(in: self)
        layer?.backgroundColor = QSpaceTheme.cgColor(bg, in: self)
        topHairline.layer?.backgroundColor = QSpaceTheme.cgColor(
            isDropActive ? NSColor.controlAccentColor : QSpaceTheme.hairlineColor(in: self),
            in: self
        )
    }

    @objc func reloadItems() {
        let items = StashManager.shared.items
        chipsContainer.subviews.forEach { $0.removeFromSuperview() }
        var x: CGFloat = 0
        for url in items {
            let chip = StashChipView(url: url)
            chip.frame = NSRect(x: x, y: 3, width: 148, height: 34)
            chip.onRemove = { StashManager.shared.remove(url) }
            chipsContainer.addSubview(chip)
            x += 154
        }
        chipsContainer.frame = NSRect(x: 0, y: 0, width: max(x, scrollView.bounds.width), height: 40)
        emptyLabel.isHidden = !items.isEmpty
        copyBtn.isEnabled = !items.isEmpty
        moveBtn.isEnabled = !items.isEmpty
        clearBtn.isEnabled = !items.isEmpty
        titleLabel.stringValue = items.isEmpty ? L("暂存架") : "\(L("暂存架")) (\(items.count))"
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        topHairline.frame = NSRect(x: 0, y: h - 1, width: w, height: 1)

        titleIcon.frame = NSRect(x: 12, y: floor((h - 16) / 2), width: 16, height: 16)
        titleLabel.frame = NSRect(x: 32, y: floor((h - 16) / 2), width: 82, height: 16)

        closeBtn.frame = NSRect(x: w - 28, y: floor((h - 20) / 2), width: 20, height: 20)
        clearBtn.frame = NSRect(x: closeBtn.frame.minX - 54, y: floor((h - 24) / 2), width: 48, height: 24)
        moveBtn.frame = NSRect(x: clearBtn.frame.minX - 88, y: floor((h - 24) / 2), width: 82, height: 24)
        copyBtn.frame = NSRect(x: moveBtn.frame.minX - 88, y: floor((h - 24) / 2), width: 82, height: 24)

        let leftX: CGFloat = 118
        let rightX = copyBtn.frame.minX - 10
        let scrollW = max(60, rightX - leftX)
        scrollView.frame = NSRect(x: leftX, y: floor((h - 40) / 2), width: scrollW, height: 40)
        emptyLabel.frame = NSRect(x: leftX + 4, y: floor((h - 16) / 2), width: scrollW - 8, height: 16)
    }

    @objc private func copyTapped() { onCopyAll?(StashManager.shared.items) }
    @objc private func moveTapped() { onMoveAll?(StashManager.shared.items) }
    @objc private func clearTapped() { StashManager.shared.clear() }
    @objc private func closeTapped() { onCloseBar?() }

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
}
