import AppKit

private enum RepositoryAction {
    case changes, history, diff, stage, update, commit, push

    func title(for kind: VersionControlKind) -> String {
        switch self {
        case .changes: return L("查看改动…")
        case .history: return L("提交历史…")
        case .diff: return L("查看差异…")
        case .stage: return kind == .git ? L("暂存所选") : L("添加到版本控制")
        case .update: return kind == .git ? L("拉取（快进）") : L("更新")
        case .commit: return kind == .git ? L("提交暂存内容…") : L("提交…")
        case .push: return L("推送到上游…")
        }
    }
}

private struct RepositoryRequest {
    let copy: WorkingCopy
    let paths: [String]
    let action: RepositoryAction
    let refresh: () -> Void
}

private struct CheckoutRequest {
    let kind: VersionControlKind
    let directory: URL
    let refresh: () -> Void
}

final class VersionControlUI: NSObject, NSWindowDelegate {
    static let shared = VersionControlUI()
    private var windows: [NSWindow: NSWindowController] = [:]

    func menu(for urls: [URL], directory: URL, onBlank: Bool, refresh: @escaping () -> Void) -> NSMenuItem? {
        let targets = onBlank ? [directory] : urls
        guard !targets.isEmpty else { return nil }
        var result = NSMenuItem(title: L("版本控制"), action: nil, keyEquivalent: "")
        var menu = NSMenu()
        // 网络路径的祖先查询放在后台，避免断线文件系统拖住右键菜单。
        if targets.contains(where: { NASManager.shared.isNetworkPath($0.path) }) {
            let item = NSMenuItem(title: L("查看改动…"), action: #selector(openNetworkChanges(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = targets
            menu.addItem(item)
        } else {
            let locations = targets.map { url -> (URL, Bool) in
                let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? url.hasDirectoryPath
                return (url, isDirectory)
            }
            for kind in VersionControlKind.allCases {
                let copies = locations.map { WorkingCopy.at($0.0, directory: $0.1, kind: kind) }
                guard let copy = copies.first ?? nil, copies.allSatisfy({ $0 == copy }) else { continue }
                let paths = Set(targets.compactMap(copy.relativePath)).sorted()
                guard !paths.isEmpty else { continue }
                menu.addItem(repositoryItem(copy: copy, paths: paths, refresh: refresh))
            }
        }

        if !onBlank, menu.items.count == 1, let repository = menu.items.first, let commands = repository.submenu {
            menu.removeItem(repository)
            result = repository
            menu = commands
        }
        if onBlank {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            for kind in VersionControlKind.allCases {
                let title = kind == .git ? L("Git 克隆…") : L("SVN 检出…")
                let item = NSMenuItem(title: title, action: #selector(checkout(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = CheckoutRequest(kind: kind, directory: directory, refresh: refresh)
                menu.addItem(item)
            }
        }
        guard !menu.items.isEmpty else { return nil }
        result.submenu = menu
        return result
    }

    private func repositoryItem(copy: WorkingCopy, paths: [String], refresh: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: copy.kind.rawValue, action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: copy.kind.rawValue)
        let groups: [[RepositoryAction]] = [
            [.changes, .diff, .history],
            [.stage, .commit],
            copy.kind == .git ? [.update, .push] : [.update]
        ]
        for (index, group) in groups.enumerated() {
            if index > 0 { submenu.addItem(.separator()) }
            for action in group {
                let command = NSMenuItem(title: action.title(for: copy.kind), action: #selector(run(_:)), keyEquivalent: "")
                command.target = self
                command.representedObject = RepositoryRequest(copy: copy, paths: paths, action: action, refresh: refresh)
                submenu.addItem(command)
            }
        }
        item.submenu = submenu
        return item
    }

    @objc private func openNetworkChanges(_ sender: NSMenuItem) {
        guard let urls = sender.representedObject as? [URL], !urls.isEmpty else { return }
        let parent = NSApp.keyWindow
        VersionControlCommand.queue.async {
            let locations = urls.map {
                ($0, (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? $0.hasDirectoryPath)
            }
            let matches = VersionControlKind.allCases.compactMap { kind -> WorkingCopy? in
                let copies = locations.map { WorkingCopy.at($0.0, directory: $0.1, kind: kind) }
                guard let copy = copies.first ?? nil, copies.allSatisfy({ $0 == copy }) else { return nil }
                return copy
            }
            DispatchQueue.main.async {
                guard !matches.isEmpty else {
                    Dialog.alert(title: L("版本控制"), message: L("所选项目不在同一个 Git 或 SVN 工作副本中。"), window: parent)
                    return
                }
                for copy in matches {
                    self.present(RepositoryWindow(copy: copy, paths: urls.compactMap(copy.relativePath), refresh: {}))
                }
            }
        }
    }

    @objc private func run(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? RepositoryRequest else { return }
        let controller = RepositoryWindow(copy: request.copy, paths: request.paths, refresh: request.refresh)
        present(controller)
        controller.perform(request.action)
    }

    @objc private func checkout(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? CheckoutRequest else { return }
        let alert = NSAlert()
        alert.messageText = sender.title.replacingOccurrences(of: "…", with: "")
        let source = NSTextField(frame: NSRect(x: 0, y: 36, width: 375, height: 24))
        source.placeholderString = L("仓库地址")
        source.setAccessibilityLabel(L("仓库地址"))
        let name = NSTextField(frame: NSRect(x: 0, y: 2, width: 375, height: 24))
        name.placeholderString = L("新文件夹名称")
        name.setAccessibilityLabel(L("新文件夹名称"))
        let form = NSView(frame: NSRect(x: 0, y: 0, width: 375, height: 60))
        form.addSubview(source)
        form.addSubview(name)
        alert.informativeText = L("目标父目录") + "\n" + request.directory.path
        alert.accessoryView = form
        alert.addButton(withTitle: L("开始"))
        alert.addButton(withTitle: L("取消"))
        alert.layout()
        alert.window.initialFirstResponder = source
        let parent = NSApp.keyWindow
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .alertFirstButtonReturn else { return }
            let address = source.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let leaf = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !address.isEmpty, !leaf.isEmpty, !leaf.contains("/"), leaf != ".", leaf != ".." else {
                Dialog.alert(title: L("无法开始"), message: L("请输入仓库地址和有效的新文件夹名称。"), window: parent)
                return
            }
            let controller = RepositoryWindow(copy: nil, paths: [], refresh: request.refresh)
            self.present(controller)
            controller.checkout(request, url: address, name: leaf)
        }
        if let parent { alert.beginSheetModal(for: parent, completionHandler: finish) }
        else { finish(alert.runModal()) }
    }

    private func present(_ controller: RepositoryWindow) {
        guard let window = controller.window else { return }
        windows[window] = controller
        window.delegate = self
        window.center()
        controller.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        windows.removeValue(forKey: window)
    }
}

private final class RepositoryWindow: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private var copy: WorkingCopy?
    private var paths: [String]
    private let refreshPane: () -> Void
    private let table = NSTableView()
    private let tableScroll = NSScrollView()
    private let detailsScroll = NSTextView.scrollableTextView()
    private var details: NSTextView { detailsScroll.documentView as! NSTextView }
    private let header = NSTextField(labelWithString: "")
    private let scope = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let progress = NSProgressIndicator()
    private let controls = NSStackView()
    private var controlsBuilt = false
    private var changes: [VersionedChange] = []
    private var checked = Set<String>()
    private var busy = false

    init(copy: WorkingCopy?, paths: [String], refresh: @escaping () -> Void) {
        self.copy = copy
        self.paths = paths
        refreshPane = refresh
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 788, height: 560),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = L("版本控制")
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 710, height: 395)
        super.init(window: window)
        buildContent()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func buildContent() {
        guard let view = window?.contentView else { return }
        header.font = .systemFont(ofSize: 18, weight: .semibold)
        header.lineBreakMode = .byTruncatingMiddle
        scope.font = .systemFont(ofSize: 12)
        scope.lineBreakMode = .byTruncatingMiddle

        table.style = .inset
        table.rowHeight = 25
        table.allowsMultipleSelection = true
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let check = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("include"))
        check.title = L("提交")
        check.width = 56
        check.minWidth = 56
        check.maxWidth = 56
        check.isHidden = copy?.kind != .svn
        let state = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("state"))
        state.title = L("状态")
        state.width = 136
        state.minWidth = 112
        let path = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("path"))
        path.title = L("路径")
        path.width = 470
        path.minWidth = 170
        [check, state, path].forEach(table.addTableColumn)
        table.setAccessibilityLabel(L("工作副本改动"))
        table.dataSource = self
        table.delegate = self
        table.doubleAction = #selector(diffSelection)
        table.target = self
        tableScroll.documentView = table
        tableScroll.hasVerticalScroller = true
        tableScroll.hasHorizontalScroller = true
        tableScroll.borderType = .bezelBorder

        details.isEditable = false
        details.isRichText = false
        details.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        details.textContainerInset = NSSize(width: 10, height: 10)
        details.setAccessibilityLabel(L("操作输出"))
        detailsScroll.hasVerticalScroller = true
        detailsScroll.borderType = .bezelBorder

        let split = NSSplitViewController()
        let tableController = NSViewController()
        tableController.view = tableScroll
        let detailController = NSViewController()
        detailController.view = detailsScroll
        let upper = NSSplitViewItem(viewController: tableController)
        upper.minimumThickness = 105
        upper.holdingPriority = .defaultLow
        let lower = NSSplitViewItem(viewController: detailController)
        lower.minimumThickness = 115
        split.splitView.isVertical = false
        split.splitView.dividerStyle = .thin
        split.addSplitViewItem(upper)
        split.addSplitViewItem(lower)
        // 子控制器由窗口的根控制器保留。
        let root = NSViewController()
        root.view = view
        window?.contentViewController = root
        root.addChild(split)

        controls.spacing = 7
        setupControls()
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        status.lineBreakMode = .byTruncatingTail
        status.font = .systemFont(ofSize: 12)
        let footer = NSStackView(views: [progress, status])
        footer.spacing = 8
        progress.widthAnchor.constraint(equalToConstant: 16).isActive = true
        progress.heightAnchor.constraint(equalToConstant: 16).isActive = true

        let top = NSStackView(views: [header, scope, controls])
        top.orientation = .vertical
        top.alignment = .leading
        top.spacing = 7
        for part in [top, split.view, footer] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
        }
        NSLayoutConstraint.activate([
            top.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            top.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18),
            top.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            top.heightAnchor.constraint(equalToConstant: 82),
            header.widthAnchor.constraint(equalTo: top.widthAnchor),
            scope.widthAnchor.constraint(equalTo: top.widthAnchor),
            controls.heightAnchor.constraint(greaterThanOrEqualToConstant: 26),
            split.view.leadingAnchor.constraint(equalTo: top.leadingAnchor),
            split.view.trailingAnchor.constraint(equalTo: top.trailingAnchor),
            split.view.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 12),
            split.view.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -9),
            footer.leadingAnchor.constraint(equalTo: top.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: top.trailingAnchor),
            footer.heightAnchor.constraint(equalToConstant: 21),
            footer.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12)
        ])
        DispatchQueue.main.async {
            let height = split.splitView.bounds.height
            if height >= 260 { split.splitView.setPosition(height * 0.47, ofDividerAt: 0) }
        }
        updateHeader()
    }

    private func setupControls() {
        guard let copy, !controlsBuilt else { return }
        controlsBuilt = true
        let actions: [(String, Selector)] = [
            (L("刷新"), #selector(reload)),
            (L("差异"), #selector(diffSelection)),
            (L("历史"), #selector(historySelection)),
            (copy.kind == .git ? L("暂存") : L("添加"), #selector(stageSelection))
        ]
        for (title, action) in actions {
            controls.addArrangedSubview(NSButton(title: title, target: self, action: action))
        }
        if copy.kind == .git {
            controls.addArrangedSubview(NSButton(title: L("取消暂存"), target: self, action: #selector(unstageSelection)))
        }
        controls.addArrangedSubview(NSButton(title: RepositoryAction.commit.title(for: copy.kind),
                                             target: self, action: #selector(commit)))
        updateControls()
    }

    private func updateHeader() {
        guard let copy else {
            header.stringValue = L("版本控制")
            scope.stringValue = ""
            return
        }
        header.stringValue = "\(copy.kind.rawValue) · \(copy.root.lastPathComponent)"
        let selected = paths.filter { $0 != "." }
        scope.stringValue = ([copy.root.path] + selected).joined(separator: "  /  ")
        scope.toolTip = ([copy.root.path] + selected).joined(separator: "\n")
        table.tableColumns.first?.isHidden = copy.kind != .svn
        table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("state"))?.title =
            copy.kind == .git ? L("暂存区 / 工作区") : L("状态")
    }

    func perform(_ action: RepositoryAction) {
        guard let copy else { return }
        let paths = self.paths
        switch action {
        case .changes: refreshChanges()
        case .history: historySelection()
        case .diff: diffSelection()
        case .stage: performMutation(action.title(for: copy.kind)) { try copy.stage(paths) }
        case .update: performMutation(action.title(for: copy.kind)) { try copy.update(paths) }
        case .commit:
            refreshChanges { [weak self] in self?.commit() }
        case .push:
            confirmPush(copy)
        }
    }

    func checkout(_ request: CheckoutRequest, url: String, name: String) {
        header.stringValue = request.kind == .git ? L("Git 克隆") : L("SVN 检出")
        scope.stringValue = request.directory.appendingPathComponent(name).path
        runJob(header.stringValue, work: {
            let destination = request.directory.appendingPathComponent(name, isDirectory: true)
            guard !FileManager.default.fileExists(atPath: destination.path) else {
                throw VersionControlError(message: L("目标文件夹已存在，请使用新的名称。"))
            }
            let args = request.kind == .git ? ["clone", "--", url, name] : ["checkout", "--", url, name]
            let output = try VersionControlCommand.run(request.kind, directory: request.directory, arguments: args)
            return (destination, output)
        }, onFinish: {
            FileVersionStatusCache.shared.invalidate(around: request.directory)
            request.refresh()
        }) { [weak self] result in
            guard let self else { return }
            self.copy = WorkingCopy(kind: request.kind, root: result.0)
            self.paths = ["."]
            self.setupControls()
            self.updateHeader()
            self.showOutput(result.1.combined)
            self.refreshChanges(keepOutput: true)
        }
    }

    @objc private func reload() { refreshChanges() }

    private func refreshChanges(keepOutput: Bool = false, completion: (() -> Void)? = nil) {
        guard let copy else { return }
        let targets = paths
        runJob(L("读取改动"), work: { try copy.changes(in: targets) }) { [weak self] changes in
            guard let self else { return }
            self.changes = changes
            self.checked = Set(changes.filter(\.canCommitSVN).map(\.path))
            self.table.reloadData()
            self.status.stringValue = changes.isEmpty ? L("没有改动") : L("\(changes.count) 项改动")
            if !keepOutput { self.showOutput("") }
            completion?()
        }
    }

    private func selectedPaths() -> [String] {
        let selected = table.selectedRowIndexes.compactMap { self.changes.indices.contains($0) ? self.changes[$0] : nil }
        return selected.isEmpty ? paths : Set(selected.flatMap(\.targetPaths)).sorted()
    }

    @objc private func diffSelection() {
        guard let copy else { return }
        let selected = selectedPaths()
        runJob(L("读取差异"), work: { try copy.differences(in: selected) }) { [weak self] text in
            self?.showOutput(text.isEmpty ? L("没有可显示的差异") : text)
        }
    }

    @objc private func historySelection() {
        guard let copy else { return }
        let selected = selectedPaths()
        runJob(L("读取历史"), work: { try copy.history(in: selected) }) { [weak self] output in
            self?.showOutput(output.combined.isEmpty ? L("没有提交记录") : output.combined)
        }
    }

    @objc private func stageSelection() {
        guard let copy, table.numberOfSelectedRows > 0 else { return }
        let selected = selectedPaths()
        performMutation(RepositoryAction.stage.title(for: copy.kind)) { try copy.stage(selected) }
    }

    @objc private func unstageSelection() {
        guard let copy, copy.kind == .git, table.numberOfSelectedRows > 0 else { return }
        let selected = selectedPaths()
        performMutation(L("取消暂存")) { try copy.unstage(selected) }
    }

    private func confirmPush(_ copy: WorkingCopy) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = L("推送当前分支到上游？")
        alert.informativeText = copy.root.path
        alert.addButton(withTitle: L("推送"))
        alert.addButton(withTitle: L("取消"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.performMutation(L("推送")) { try copy.push() }
        }
    }

    @objc private func commit() {
        guard let copy, !busy else { return }
        if copy.kind == .git {
            runJob(L("读取暂存内容"), work: {
                let snapshot = try copy.stagedSnapshot()
                let changes = try copy.changes(in: ["."])
                guard try copy.stagedSnapshot() == snapshot else {
                    throw VersionControlError(message: L("暂存内容已变化，请刷新后重新确认。"))
                }
                guard !changes.contains(where: \.conflicted) else {
                    throw VersionControlError(message: L("工作副本存在冲突，请解决后再提交。"))
                }
                return (snapshot, changes.filter(\.isGitStaged).map(\.path))
            }) { [weak self] result in
                self?.showCommit(paths: result.1, title: L("提交暂存内容")) { message in
                    try copy.commitStaged(message: message, snapshot: result.0)
                }
            }
        } else {
            let selected = checked.sorted()
            showCommit(paths: selected, title: L("提交 SVN 改动")) { message in
                try copy.commitSVN(message: message, paths: selected)
            }
        }
    }

    private func showCommit(paths: [String], title: String, work: @escaping (String) throws -> VersionControlOutput) {
        guard let window else { return }
        guard !paths.isEmpty else {
            Dialog.alert(title: title, message: L("请选择要提交的改动。"), window: window)
            return
        }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = L("\(paths.count) 项改动将提交") + "\n" + (copy?.root.path ?? "")
        let list = NSTextView.scrollableTextView()
        let review = list.documentView as! NSTextView
        review.isEditable = false
        review.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        review.string = paths.joined(separator: "\n")
        review.setAccessibilityLabel(L("本次提交的路径"))
        list.hasVerticalScroller = true
        list.borderType = .bezelBorder

        let message = NSTextField(frame: NSRect(x: 0, y: 2, width: 440, height: 24))
        message.placeholderString = L("提交说明")
        message.setAccessibilityLabel(L("提交说明"))
        let form = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 140))
        list.frame = NSRect(x: 0, y: 36, width: 440, height: 104)
        form.addSubview(list)
        form.addSubview(message)
        alert.accessoryView = form
        alert.addButton(withTitle: L("提交"))
        alert.addButton(withTitle: L("取消"))
        alert.layout()
        alert.window.initialFirstResponder = message
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            let text = message.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                Dialog.alert(title: title, message: L("请填写提交说明。"), window: window)
                return
            }
            self.performMutation(title) { try work(text) }
        }
    }

    private func performMutation(_ title: String, work: @escaping () throws -> VersionControlOutput) {
        let refresh = refreshPane
        let root = copy?.root
        runJob(title, work: work, onFinish: {
            if let root { FileVersionStatusCache.shared.invalidate(around: root) }
            refresh()
        }) { [weak self] output in
            self?.showOutput(output.combined.isEmpty ? L("操作已完成") : output.combined)
            self?.refreshChanges(keepOutput: true)
        }
    }

    private func runJob<T>(_ title: String, work: @escaping () throws -> T,
                           onFinish: (() -> Void)? = nil, completion: @escaping (T) -> Void) {
        guard !busy else { return }
        busy = true
        status.stringValue = title + "…"
        progress.startAnimation(nil)
        updateControls()
        VersionControlCommand.queue.async { [weak self] in
            let result = Result(catching: work)
            DispatchQueue.main.async {
                onFinish?()
                guard let self else { return }
                self.busy = false
                self.progress.stopAnimation(nil)
                self.updateControls()
                switch result {
                case .success(let value):
                    self.status.stringValue = L("操作已完成")
                    completion(value)
                case .failure(let error):
                    self.status.stringValue = L("操作失败")
                    self.showOutput(error.localizedDescription)
                }
            }
        }
    }

    private func showOutput(_ output: String) {
        details.string = output
        details.scrollRangeToVisible(NSRange(location: 0, length: 0))
    }

    func numberOfRows(in tableView: NSTableView) -> Int { changes.count }

    func tableViewSelectionDidChange(_ notification: Notification) { updateControls() }

    private func updateControls() {
        for case let button as NSButton in controls.arrangedSubviews {
            let needsSelection = button.action == #selector(stageSelection) || button.action == #selector(unstageSelection)
            button.isEnabled = !busy && (!needsSelection || table.numberOfSelectedRows > 0)
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let copy, let column = tableColumn, changes.indices.contains(row) else { return nil }
        let change = changes[row]
        if column.identifier.rawValue == "include" {
            let check = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleIncluded(_:)))
            check.tag = row
            check.state = checked.contains(change.path) ? .on : .off
            check.isEnabled = change.canCommitSVN
            check.setAccessibilityLabel(change.path)
            return check
        }

        let isPath = column.identifier.rawValue == "path"
        let title = isPath ? change.path : change.displayStatus(kind: copy.kind)
        let text = NSTextField(labelWithString: title)
        text.lineBreakMode = isPath ? .byTruncatingMiddle : .byTruncatingTail
        text.toolTip = isPath ? change.targetPaths.reversed().joined(separator: " → ") : title
        if isPath { text.font = .monospacedSystemFont(ofSize: 12, weight: .regular) }
        return text
    }

    @objc private func toggleIncluded(_ button: NSButton) {
        guard changes.indices.contains(button.tag), changes[button.tag].canCommitSVN else { return }
        let path = changes[button.tag].path
        if button.state == .on { checked.insert(path) }
        else { checked.remove(path) }
    }
}
