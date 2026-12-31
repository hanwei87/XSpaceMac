import AppKit

/// 左侧选择设置类别，右侧显示对应页面。
final class PreferencesView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private static let sidebarWidth: CGFloat = 176
    private let sidebar = NSVisualEffectView()
    private let navigationScroll = NSScrollView()
    private let navigation = NSTableView()
    private let divider = NSBox()
    private let heading = NSTextField(labelWithString: "")
    private let pageScroll = NSScrollView()
    private let document = FlippedDocumentView()
    private var activeView: NSView?
    private var pageSize = NSSize.zero
    private let pages: [NSTabViewItem]

    init(frame: NSRect, pages: [NSTabViewItem]) {
        self.pages = pages
        super.init(frame: frame)
        autoresizingMask = [.width, .height]

        sidebar.material = .sidebar
        sidebar.blendingMode = .behindWindow
        addSubview(sidebar)
        divider.boxType = .separator
        addSubview(divider)

        navigation.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("category")))
        navigation.headerView = nil
        navigation.style = .inset
        navigation.selectionHighlightStyle = .sourceList
        navigation.backgroundColor = .clear
        navigation.rowHeight = 30
        navigation.intercellSpacing.height = 3
        navigation.allowsEmptySelection = false
        navigation.setAccessibilityLabel(L("设置类别"))
        navigation.dataSource = self
        navigation.delegate = self
        navigationScroll.documentView = navigation
        navigationScroll.drawsBackground = false
        navigationScroll.hasVerticalScroller = true
        navigationScroll.autohidesScrollers = true
        sidebar.addSubview(navigationScroll)

        heading.font = .systemFont(ofSize: 22, weight: .semibold)
        heading.setAccessibilityRoleDescription(L("设置类别"))
        addSubview(heading)

        pageScroll.documentView = document
        pageScroll.drawsBackground = false
        pageScroll.hasVerticalScroller = true
        pageScroll.autohidesScrollers = true
        pageScroll.scrollerStyle = .overlay
        addSubview(pageScroll)

        navigation.reloadData()
        navigation.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let left = Self.sidebarWidth
        let height = bounds.height
        let right = max(0, bounds.width - left - 1)
        sidebar.frame = NSRect(x: 0, y: 0, width: left, height: height)
        divider.frame = NSRect(x: left, y: 0, width: 1, height: height)
        navigationScroll.frame = sidebar.bounds.insetBy(dx: 8, dy: 16)
        navigation.sizeLastColumnToFit()

        let offset = left + 1 + max(8, (right - 560) / 2)
        let contentHeight = max(0, height - 60)
        heading.frame = NSRect(x: offset + 8, y: height - 46, width: max(0, right - 32), height: 30)
        pageScroll.frame = NSRect(x: left + 1, y: 0, width: right, height: contentHeight)
        guard let activeView else { return }
        if activeView is NSScrollView {
            activeView.frame = NSRect(x: offset, y: 0, width: min(right, pageSize.width), height: contentHeight)
        } else {
            let height = max(pageSize.height, pageScroll.contentSize.height)
            document.frame = NSRect(x: 0, y: 0, width: pageScroll.contentSize.width, height: height)
            activeView.frame = NSRect(x: max(8, (right - pageSize.width) / 2), y: 0,
                                      width: pageSize.width, height: pageSize.height)
        }
    }

    func select(id: String) {
        guard let row = pages.firstIndex(where: { ($0.identifier as? String) == id }) else { return }
        navigation.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        navigation.scrollRowToVisible(row)
    }

    func replacePage(id: String, with view: NSView) {
        guard let row = pages.firstIndex(where: { ($0.identifier as? String) == id }) else { return }
        pages[row].view = view
        if navigation.selectedRow == row { showPage(at: row) }
    }

    private func showPage(at row: Int) {
        guard pages.indices.contains(row), let page = pages[row].view else { return }
        activeView?.removeFromSuperview()
        activeView = page
        pageSize = page.frame.size
        heading.stringValue = pages[row].label
        let hasOwnScrollView = page is NSScrollView
        pageScroll.isHidden = hasOwnScrollView
        if hasOwnScrollView {
            addSubview(page)
        } else {
            document.addSubview(page)
            pageScroll.contentView.scroll(to: .zero)
        }
        needsLayout = true
    }

    func numberOfRows(in tableView: NSTableView) -> Int { pages.count }

    func tableViewSelectionDidChange(_ notification: Notification) {
        showPage(at: navigation.selectedRow)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard pages.indices.contains(row) else { return nil }
        let page = pages[row]
        let icons = [
            "general": "gearshape", "shortcuts": "keyboard", "layout": "rectangle.split.2x2",
            "appearance": "circle.lefthalf.filled", "contextMenu": "list.bullet.rectangle",
            "sevenZip": "archivebox", "fileIcons": "square.grid.2x2", "mousecape": "cursorarrow"
        ]
        let image = NSImageView(image: Symbol.image(icons[page.identifier as? String ?? ""] ?? "gearshape")
                                ?? NSImage())
        image.imageScaling = .scaleProportionallyDown
        image.translatesAutoresizingMaskIntoConstraints = false
        let title = NSTextField(labelWithString: page.label)
        title.font = .systemFont(ofSize: 13, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        title.translatesAutoresizingMaskIntoConstraints = false
        let cell = NSTableCellView()
        cell.textField = title
        cell.imageView = image
        cell.addSubview(image)
        cell.addSubview(title)
        NSLayoutConstraint.activate([
            image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 5),
            image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            image.widthAnchor.constraint(equalToConstant: 17),
            image.heightAnchor.constraint(equalToConstant: 17),
            title.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 8),
            title.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            title.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }
}
