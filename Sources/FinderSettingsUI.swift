import AppKit

/// 偏好设置 → 标签（参考访达「标签」设置页）
final class TagsSettingsView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let addButton = NSButton(title: L("+ 添加标签"), target: nil, action: nil)
    private let removeButton = NSButton(title: L("删除"), target: nil, action: nil)
    private let resetButton = NSButton(title: L("恢复默认"), target: nil, action: nil)
    private var tags: [FinderTagItem] = []
    private var observer: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let card = SettingCardView(frame: NSRect(x: 8, y: 58, width: 528, height: 446))
        addSubview(card)

        let hint = NSTextField(labelWithString: L("勾选要在侧边栏中显示的标签；文件颜色标签与访达实时互通。"))
        hint.frame = NSRect(x: 24, y: 472, width: 496, height: 18)
        hint.font = NSFont.systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        addSubview(hint)

        scrollView.frame = NSRect(x: 24, y: 74, width: 496, height: 388)
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .bezelBorder
        addSubview(scrollView)

        let showCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("show"))
        showCol.title = L("边栏")
        showCol.width = 48
        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        nameCol.title = L("标签名称")
        nameCol.width = 280
        let colorCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("color"))
        colorCol.title = L("颜色")
        colorCol.width = 140
        tableView.addTableColumn(showCol)
        tableView.addTableColumn(nameCol)
        tableView.addTableColumn(colorCol)
        tableView.rowHeight = 28
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.dataSource = self
        tableView.delegate = self
        scrollView.documentView = tableView

        addButton.frame = NSRect(x: 16, y: 18, width: 108, height: 26)
        addButton.bezelStyle = .rounded
        addButton.target = self
        addButton.action = #selector(addTag)
        addSubview(addButton)

        removeButton.frame = NSRect(x: 132, y: 18, width: 76, height: 26)
        removeButton.bezelStyle = .rounded
        removeButton.target = self
        removeButton.action = #selector(removeSelectedTag)
        addSubview(removeButton)

        resetButton.frame = NSRect(x: 428, y: 18, width: 100, height: 26)
        resetButton.bezelStyle = .rounded
        resetButton.target = self
        resetButton.action = #selector(resetDefaults)
        addSubview(resetButton)

        observer = NotificationCenter.default.addObserver(
            forName: .xspaceFinderTagsChanged, object: nil, queue: .main
        ) { [weak self] _ in self?.reload() }
        reload()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    private func reload() {
        tags = AppSettings.finderTags
        tableView.reloadData()
        updateButtons()
    }

    private func updateButtons() {
        let row = tableView.selectedRow
        removeButton.isEnabled = tags.indices.contains(row) && !tags[row].isStandard
    }

    func numberOfRows(in tableView: NSTableView) -> Int { tags.count }

    func tableViewSelectionDidChange(_ notification: Notification) { updateButtons() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard tags.indices.contains(row), let id = tableColumn?.identifier.rawValue else { return nil }
        let tag = tags[row]
        switch id {
        case "show":
            let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleSidebar(_:)))
            box.state = tag.showInSidebar ? .on : .off
            box.tag = row
            let container = NSView(frame: NSRect(x: 0, y: 0, width: 48, height: 28))
            box.frame = NSRect(x: 15, y: 5, width: 18, height: 18)
            container.addSubview(box)
            return container
        case "name":
            let cell = NSTableCellView(frame: NSRect(x: 0, y: 0, width: 280, height: 28))
            let dot = NSImageView(frame: NSRect(x: 6, y: 8, width: 12, height: 12))
            dot.image = tag.color.dotImage(diameter: 12)
            cell.addSubview(dot)
            let label = NSTextField(labelWithString: tag.displayName)
            label.frame = NSRect(x: 26, y: 5, width: 248, height: 18)
            label.lineBreakMode = .byTruncatingTail
            cell.addSubview(label)
            return cell
        default:
            let popup = NSPopUpButton(frame: NSRect(x: 4, y: 2, width: 124, height: 24), pullsDown: false)
            for color in FinderTagColor.displayOrder {
                popup.addItem(withTitle: color.displayName)
                popup.lastItem?.image = color.dotImage(diameter: 10)
            }
            let selected = FinderTagColor.displayOrder.firstIndex(of: tag.color) ?? 0
            popup.selectItem(at: selected)
            popup.tag = row
            popup.target = self
            popup.action = #selector(changeColor(_:))
            popup.isEnabled = !tag.isStandard
            let container = NSView(frame: NSRect(x: 0, y: 0, width: 140, height: 28))
            container.addSubview(popup)
            return container
        }
    }

    @objc private func toggleSidebar(_ sender: NSButton) {
        guard tags.indices.contains(sender.tag) else { return }
        tags[sender.tag].showInSidebar = (sender.state == .on)
        AppSettings.finderTags = tags
    }

    @objc private func changeColor(_ sender: NSPopUpButton) {
        guard tags.indices.contains(sender.tag),
              FinderTagColor.displayOrder.indices.contains(sender.indexOfSelectedItem) else { return }
        tags[sender.tag].colorIndex = FinderTagColor.displayOrder[sender.indexOfSelectedItem].rawValue
        AppSettings.finderTags = tags
    }

    @objc private func addTag() {
        let raw = Dialog.textInput(title: L("添加自定义标签"), message: L("输入标签名称："),
                                   confirmTitle: L("添加"), window: window) ?? ""
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        guard !tags.contains(where: { $0.matches(name) }) else {
            Dialog.alert(title: L("标签已存在"), message: L("列表中已有同名标签。"), window: window)
            return
        }
        tags.append(FinderTagItem(name: name, colorIndex: FinderTagColor.blue.rawValue,
                                  showInSidebar: true, isStandard: false))
        AppSettings.finderTags = tags
    }

    @objc private func removeSelectedTag() {
        let row = tableView.selectedRow
        guard tags.indices.contains(row), !tags[row].isStandard else { return }
        tags.remove(at: row)
        AppSettings.finderTags = tags
    }

    @objc private func resetDefaults() {
        AppSettings.finderTags = FinderTagItem.defaultTags
    }
}

/// 偏好设置 → 边栏（参考访达「边栏」设置页）
final class SidebarSettingsView: NSView {
    private var checkboxes: [(KeyPath<SidebarVisibility, Bool>, WritableKeyPath<SidebarVisibility, Bool>, NSButton)] = []
    private var observer: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let titleFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let homeName = FileManager.default.homeDirectoryForCurrentUser.lastPathComponent

        // 卡片 1：个人收藏
        addSubview(SettingCardView(frame: NSRect(x: 8, y: 382, width: 528, height: 122)))
        addSectionTitle(L("个人收藏"), font: titleFont, y: 476)
        addCheck(L("最近使用"), y: 444, get: \.showRecents, set: \.showRecents)
        addCheck(L("显示个人收藏列表（与访达收藏夹同步）"), y: 414, get: \.showFavorites, set: \.showFavorites)

        // 卡片 2：位置
        addSubview(SettingCardView(frame: NSRect(x: 8, y: 158, width: 528, height: 210)))
        addSectionTitle(L("位置"), font: titleFont, y: 340)
        addCheck(L("iCloud 云盘"), y: 308, get: \.showICloud, set: \.showICloud)
        addCheck(homeName, y: 278, get: \.showHome, set: \.showHome)
        addCheck(L("本机磁盘"), y: 248, get: \.showLocalDisks, set: \.showLocalDisks)
        addCheck(L("外置磁盘"), y: 218, get: \.showExternalDisks, set: \.showExternalDisks)
        addCheck(L("已连接的服务器与 NAS"), y: 188, get: \.showServers, set: \.showServers)
        addCheck(L("废纸篓"), y: 162, get: \.showTrash, set: \.showTrash)

        // 卡片 3：标签
        addSubview(SettingCardView(frame: NSRect(x: 8, y: 74, width: 528, height: 70)))
        addSectionTitle(L("标签"), font: titleFont, y: 116)
        addCheck(L("在边栏中显示标签"), y: 86, get: \.showTags, set: \.showTags)

        observer = NotificationCenter.default.addObserver(
            forName: .xspaceSidebarConfigChanged, object: nil, queue: .main
        ) { [weak self] _ in self?.syncFromSettings() }
        syncFromSettings()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    private func addSectionTitle(_ title: String, font: NSFont, y: CGFloat) {
        let label = NSTextField(labelWithString: title)
        label.font = font
        label.frame = NSRect(x: 28, y: y, width: 200, height: 18)
        addSubview(label)
    }

    private func addCheck(_ title: String, y: CGFloat,
                          get: KeyPath<SidebarVisibility, Bool>,
                          set: WritableKeyPath<SidebarVisibility, Bool>) {
        let btn = NSButton(checkboxWithTitle: title, target: self, action: #selector(checkboxChanged(_:)))
        btn.frame = NSRect(x: 42, y: y, width: 460, height: 22)
        btn.tag = checkboxes.count
        addSubview(btn)
        checkboxes.append((get, set, btn))
    }

    private func syncFromSettings() {
        let cfg = AppSettings.sidebarVisibility
        for (get, _, btn) in checkboxes {
            btn.state = cfg[keyPath: get] ? .on : .off
        }
    }

    @objc private func checkboxChanged(_ sender: NSButton) {
        guard checkboxes.indices.contains(sender.tag) else { return }
        var cfg = AppSettings.sidebarVisibility
        let keyPath = checkboxes[sender.tag].1
        cfg[keyPath: keyPath] = (sender.state == .on)
        AppSettings.sidebarVisibility = cfg
    }
}

/// 偏好设置 → 高级（参考访达「高级」设置页）
final class AdvancedSettingsView: NSView {
    private let showExtensionsCheck = NSButton(checkboxWithTitle: L("显示所有文件扩展名"), target: nil, action: nil)
    private let warnExtensionCheck = NSButton(checkboxWithTitle: L("更改扩展名之前显示警告"), target: nil, action: nil)
    private let warnTrashCheck = NSButton(checkboxWithTitle: L("清倒废纸篓之前显示警告"), target: nil, action: nil)
    private let foldersOnTopCheck = NSButton(checkboxWithTitle: L("在窗口中保持文件夹位于顶部（按名称排序时）"), target: nil, action: nil)
    private let searchScopePopup = NSPopUpButton(frame: .zero, pullsDown: false)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(SettingCardView(frame: NSRect(x: 8, y: 248, width: 528, height: 256)))

        showExtensionsCheck.frame = NSRect(x: 32, y: 462, width: 460, height: 22)
        showExtensionsCheck.target = self
        showExtensionsCheck.action = #selector(toggleShowExtensions(_:))
        addSubview(showExtensionsCheck)

        warnExtensionCheck.frame = NSRect(x: 32, y: 428, width: 460, height: 22)
        warnExtensionCheck.target = self
        warnExtensionCheck.action = #selector(toggleWarnExtension(_:))
        addSubview(warnExtensionCheck)

        warnTrashCheck.frame = NSRect(x: 32, y: 394, width: 460, height: 22)
        warnTrashCheck.target = self
        warnTrashCheck.action = #selector(toggleWarnTrash(_:))
        addSubview(warnTrashCheck)

        foldersOnTopCheck.frame = NSRect(x: 32, y: 360, width: 460, height: 22)
        foldersOnTopCheck.target = self
        foldersOnTopCheck.action = #selector(toggleFoldersOnTop(_:))
        addSubview(foldersOnTopCheck)

        let searchLabel = NSTextField(labelWithString: L("执行搜索时："))
        searchLabel.frame = NSRect(x: 32, y: 304, width: 120, height: 20)
        addSubview(searchLabel)

        searchScopePopup.frame = NSRect(x: 156, y: 301, width: 220, height: 26)
        searchScopePopup.addItems(withTitles: [L("搜索当前文件夹"), L("搜索这台 Mac")])
        searchScopePopup.target = self
        searchScopePopup.action = #selector(changeSearchScope(_:))
        addSubview(searchScopePopup)

        let hint = NSTextField(labelWithString: L("「搜索这台 Mac」使用系统 Spotlight 索引返回匹配项目。"))
        hint.font = NSFont.systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.frame = NSRect(x: 156, y: 274, width: 350, height: 18)
        addSubview(hint)

        syncFromSettings()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func syncFromSettings() {
        showExtensionsCheck.state = AppSettings.hideKnownExtensions ? .off : .on
        warnExtensionCheck.state = AppSettings.warnBeforeChangingExtension ? .on : .off
        warnTrashCheck.state = AppSettings.warnBeforeEmptyingTrash ? .on : .off
        foldersOnTopCheck.state = AppSettings.keepFoldersOnTop ? .on : .off
        searchScopePopup.selectItem(at: AppSettings.defaultSearchScope == .thisMac ? 1 : 0)
    }

    @objc private func toggleShowExtensions(_ sender: NSButton) {
        AppSettings.hideKnownExtensions = (sender.state == .off)
    }

    @objc private func toggleWarnExtension(_ sender: NSButton) {
        AppSettings.warnBeforeChangingExtension = (sender.state == .on)
    }

    @objc private func toggleWarnTrash(_ sender: NSButton) {
        AppSettings.warnBeforeEmptyingTrash = (sender.state == .on)
    }

    @objc private func toggleFoldersOnTop(_ sender: NSButton) {
        AppSettings.keepFoldersOnTop = (sender.state == .on)
    }

    @objc private func changeSearchScope(_ sender: NSPopUpButton) {
        AppSettings.defaultSearchScope = sender.indexOfSelectedItem == 1 ? .thisMac : .currentFolder
    }
}
