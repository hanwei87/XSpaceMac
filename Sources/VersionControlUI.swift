import AppKit

private enum RepositoryAction {
    case changes, history, diff, stage, unstage, commit, merge, resolveConflicts, update, push

    func title(for kind: VersionControlKind) -> String {
        switch self {
        case .changes: return L("查看改动…")
        case .history: return L("提交历史…")
        case .diff: return L("查看差异…")
        case .stage: return kind == .git ? L("暂存所选") : L("添加到版本控制")
        case .unstage: return L("取消暂存")
        case .commit: return kind == .git ? L("提交暂存内容…") : L("提交…")
        case .merge: return kind == .git ? L("合并分支…") : L("合并…")
        case .resolveConflicts: return L("解决冲突…")
        case .update: return kind == .git ? L("拉取（快进）") : L("更新")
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

/// 根据缓存或轻量查询结果判断各右键菜单项是否适用，不适用项置灰不可选。
struct VCSMenuAvailability {
    let canChanges: Bool
    let canDiff: Bool
    let canHistory: Bool
    let canStage: Bool
    let canUnstage: Bool
    let canCommit: Bool
    let canMerge: Bool
    let canResolveConflicts: Bool
    let canUpdate: Bool
    let canPush: Bool

    static func evaluate(copy: WorkingCopy, targets: [URL], directory: URL, onBlank: Bool) -> VCSMenuAvailability {
        let states = resolveStates(copy: copy, targets: targets, directory: directory, onBlank: onBlank)

        // 若尚未拿到状态快照（例如首次进入超大目录），采用保守策略：
        // 若路径已受控（如工作副本根目录本身）仍禁用 SVN「添加到版本控制」，其余保持可用避免误禁用。
        if states.isEmpty {
            let isRootOrBlank = onBlank || targets.allSatisfy { $0.standardizedFileURL == copy.root.standardizedFileURL }
            let canAddSVN = copy.kind == .svn ? !isRootOrBlank : true
            let conflicted = copy.isGitMergeInProgress
            return VCSMenuAvailability(
                canChanges: true,
                canDiff: true,
                canHistory: true,
                canStage: canAddSVN,
                canUnstage: copy.kind == .git,
                canCommit: true,
                canMerge: true,
                canResolveConflicts: conflicted,
                canUpdate: true,
                canPush: copy.kind == .git
            )
        }

        let hasUntracked = states.contains(.untracked)
        let hasIgnored = states.contains(.ignored)
        let hasClean = states.contains(.clean)
        let hasModified = states.contains(.modified)
        let hasAdded = states.contains(.added)
        let hasStaged = states.contains(.staged)
        let hasPartlyStaged = states.contains(.partlyStaged)
        let hasRemoved = states.contains(.removed)
        let hasConflicted = states.contains(.conflicted) || copy.isGitMergeInProgress

        let anyVersioned = hasClean || hasModified || hasAdded || hasStaged || hasPartlyStaged || hasRemoved || hasConflicted
        let allUnversionedOrIgnored = !anyVersioned && (hasUntracked || hasIgnored)

        if copy.kind == .svn {
            let anyDiffable = hasModified || hasAdded || hasRemoved || hasConflicted
            let anyHistory = hasClean || hasModified || hasRemoved || hasConflicted
            let anyCommittable = hasModified || hasAdded || hasRemoved || hasConflicted
            // 关键：SVN 已经纳入版本控制的路径，绝不能再点「添加到版本控制」；
            // 选中单个/多个目录时，若目录本身汇总状态为 untracked 或包含未跟踪文件才可添加。
            let canAdd = hasUntracked
            return VCSMenuAvailability(
                canChanges: !allUnversionedOrIgnored || onBlank,
                canDiff: anyDiffable,
                canHistory: anyHistory,
                canStage: canAdd,
                canUnstage: false,
                canCommit: anyCommittable,
                canMerge: !allUnversionedOrIgnored,
                canResolveConflicts: hasConflicted,
                canUpdate: !allUnversionedOrIgnored,
                canPush: false
            )
        } else {
            // Git
            let anyUnstaged = hasUntracked || hasModified || hasPartlyStaged || hasRemoved || hasConflicted
            let anyStaged = hasStaged || hasAdded || hasPartlyStaged
            let anyDiffable = hasModified || hasStaged || hasPartlyStaged || hasAdded || hasRemoved || hasConflicted
            let anyHistory = hasClean || hasModified || hasStaged || hasPartlyStaged || hasRemoved || hasConflicted
            return VCSMenuAvailability(
                canChanges: true,
                canDiff: anyDiffable,
                canHistory: anyHistory,
                canStage: anyUnstaged,
                canUnstage: anyStaged,
                canCommit: anyStaged || onBlank,
                canMerge: !allUnversionedOrIgnored,
                canResolveConflicts: hasConflicted,
                canUpdate: true,
                canPush: true
            )
        }
    }

    fileprivate func isEnabled(_ action: RepositoryAction) -> Bool {
        switch action {
        case .changes: return canChanges
        case .diff: return canDiff
        case .history: return canHistory
        case .stage: return canStage
        case .unstage: return canUnstage
        case .commit: return canCommit
        case .merge: return canMerge
        case .resolveConflicts: return canResolveConflicts
        case .update: return canUpdate
        case .push: return canPush
        }
    }

    private static func resolveStates(copy: WorkingCopy, targets: [URL], directory: URL, onBlank: Bool) -> [FileVersionState] {
        let snapshot = FileVersionStatusCache.shared.snapshot(for: directory)
        if onBlank {
            if let snapshot, !snapshot.badges.isEmpty {
                let all = snapshot.badges.values.flatMap { $0 }.filter { $0.kind == copy.kind }.map(\.state)
                if !all.isEmpty { return all }
            }
            return []
        }

        var states: [FileVersionState] = []
        var missing: [URL] = []
        for url in targets {
            let key = url.lastPathComponent.precomposedStringWithCanonicalMapping
            if let found = snapshot?.badges[key]?.first(where: { $0.kind == copy.kind }) {
                states.append(found.state)
            } else {
                missing.append(url)
            }
        }

        // 若缓存未命中且选中数量很少（≤ 4），做一次非递归轻量查询（~10ms）保证右键置灰准确
        if !missing.isEmpty && missing.count <= 4 {
            for url in missing {
                if let probed = quickProbeState(copy: copy, url: url) {
                    states.append(probed)
                }
            }
        }
        return states
    }

    private static func quickProbeState(copy: WorkingCopy, url: URL) -> FileVersionState? {
        guard let rel = copy.relativePath(url) else { return nil }
        if rel == "." { return .clean }
        if copy.kind == .svn {
            guard let output = try? copy.run(["status", "--xml", "--verbose", "--depth", "empty", "--no-ignore", "--ignore-externals"] + copy.targets([rel])),
                  let parsed = try? VersionedChange.svnChanges(output.data),
                  let first = parsed.first else { return nil }
            return FileVersionState(first, kind: .svn)
        } else {
            guard let statusOut = try? copy.run(["--no-optional-locks", "status", "--porcelain=v1", "-z", "--ignored=matching"] + copy.targets([rel])) else {
                return nil
            }
            let changes = VersionedChange.gitChanges(statusOut.data)
            if let worst = changes.map({ FileVersionState($0, kind: .git) }).max(by: { $0.rawValue < $1.rawValue }) {
                return worst
            }
            if (try? copy.run(["--no-optional-locks", "ls-files", "--error-unmatch"] + copy.targets([rel]))) != nil {
                return .clean
            }
            return nil
        }
    }
}

final class VersionControlUI: NSObject, NSWindowDelegate {
    static let shared = VersionControlUI()
    private var windows: [NSWindow: NSWindowController] = [:]

    func menu(for urls: [URL], directory: URL, onBlank: Bool, refresh: @escaping () -> Void) -> NSMenuItem? {
        let targets = onBlank ? [directory] : urls
        guard !targets.isEmpty else { return nil }
        var result = NSMenuItem(title: L("版本控制"), action: nil, keyEquivalent: "")
        var menu = NSMenu()
        menu.autoenablesItems = false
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
                let availability = VCSMenuAvailability.evaluate(copy: copy, targets: targets, directory: directory, onBlank: onBlank)
                menu.addItem(repositoryItem(copy: copy, paths: paths, availability: availability, refresh: refresh))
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

    private func repositoryItem(copy: WorkingCopy, paths: [String], availability: VCSMenuAvailability,
                                refresh: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: copy.kind.rawValue, action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: copy.kind.rawValue)
        submenu.autoenablesItems = false
        let groups: [[RepositoryAction]] = copy.kind == .git
            ? [
                [.changes, .diff, .history],
                [.stage, .unstage, .commit],
                [.merge, .resolveConflicts],
                [.update, .push]
            ]
            : [
                [.changes, .diff, .history],
                [.stage, .commit],
                [.merge, .resolveConflicts],
                [.update]
            ]
        for (index, group) in groups.enumerated() {
            if index > 0 { submenu.addItem(.separator()) }
            for action in group {
                let enabled = availability.isEnabled(action)
                let command = NSMenuItem(title: action.title(for: copy.kind),
                                         action: enabled ? #selector(run(_:)) : nil,
                                         keyEquivalent: "")
                command.target = self
                command.isEnabled = enabled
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
        switch request.action {
        case .diff:
            openSideBySideDiff(copy: request.copy, paths: request.paths, parentWindow: NSApp.keyWindow)
        case .merge:
            openMergeDialog(copy: request.copy, refresh: request.refresh, parentWindow: NSApp.keyWindow)
        case .resolveConflicts:
            openConflictResolver(copy: request.copy, paths: request.paths, refresh: request.refresh, parentWindow: NSApp.keyWindow)
        default:
            let controller = RepositoryWindow(copy: request.copy, paths: request.paths, refresh: request.refresh)
            present(controller)
            controller.perform(request.action)
        }
    }

    /// 打开左右双栏同步滚动差异对比窗口。
    func openSideBySideDiff(copy: WorkingCopy, paths: [String], parentWindow: NSWindow?) {
        VersionControlCommand.queue.async {
            let result = Result { try copy.fileDiffs(in: paths) }
            DispatchQueue.main.async {
                switch result {
                case .success(let docs) where !docs.isEmpty:
                    let title = L("\(copy.kind.rawValue) 差异对比 · \(copy.root.lastPathComponent)")
                    let controller = SideBySideDiffWindowController(title: title, documents: docs)
                    self.present(controller)
                case .success:
                    Dialog.alert(title: L("查看差异"), message: L("所选范围内没有可对比的文本差异。"), window: parentWindow)
                case .failure(let error):
                    Dialog.alert(title: L("读取差异失败"), message: error.localizedDescription, window: parentWindow)
                }
            }
        }
    }

    /// 打开 VS Code 风格冲突合并解决器。
    func openConflictResolver(copy: WorkingCopy, paths: [String], refresh: @escaping () -> Void, parentWindow: NSWindow?) {
        VersionControlCommand.queue.async {
            let result = Result { try copy.conflictedPaths(in: paths.isEmpty ? ["."] : paths) }
            DispatchQueue.main.async {
                switch result {
                case .success(let conflicted) where !conflicted.isEmpty:
                    let controller = MergeConflictWindowController(copy: copy, conflictedPaths: conflicted, onResolved: refresh)
                    self.present(controller)
                case .success:
                    Dialog.alert(title: L("解决冲突"), message: L("当前范围内没有冲突文件。"), window: parentWindow)
                case .failure(let error):
                    Dialog.alert(title: L("读取冲突失败"), message: error.localizedDescription, window: parentWindow)
                }
            }
        }
    }

    /// 打开 Git / SVN 合并对话框，合并产生冲突时自动提供打开冲突解决器。
    func openMergeDialog(copy: WorkingCopy, refresh: @escaping () -> Void, parentWindow: NSWindow?) {
        if copy.kind == .git {
            openGitMergeDialog(copy: copy, refresh: refresh, parentWindow: parentWindow)
        } else {
            openSVNMergeDialog(copy: copy, refresh: refresh, parentWindow: parentWindow)
        }
    }

    private func openGitMergeDialog(copy: WorkingCopy, refresh: @escaping () -> Void, parentWindow: NSWindow?) {
        VersionControlCommand.queue.async {
            let current = copy.currentGitBranch() ?? "HEAD"
            let branches = copy.gitBranches()
            DispatchQueue.main.async {
                let alert = NSAlert()
                alert.messageText = L("Git 合并分支")
                alert.informativeText = L("当前分支：\(current)\n选择要合并进来的源分支（或输入提交/标签）：")

                let form = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 96))
                let branchLabel = NSTextField(labelWithString: L("来源分支"))
                branchLabel.frame = NSRect(x: 0, y: 70, width: 72, height: 20)
                let combo = NSComboBox(frame: NSRect(x: 78, y: 66, width: 322, height: 26))
                combo.isEditable = true
                combo.addItems(withObjectValues: branches)
                if let first = branches.first { combo.stringValue = first }
                combo.placeholderString = L("选择分支或输入 ref")

                let stratLabel = NSTextField(labelWithString: L("合并方式"))
                stratLabel.frame = NSRect(x: 0, y: 34, width: 72, height: 20)
                let stratPopup = NSPopUpButton(frame: NSRect(x: 78, y: 30, width: 322, height: 26), pullsDown: false)
                for strat in GitMergeStrategy.allCases { stratPopup.addItem(withTitle: strat.title) }

                let hint = NSTextField(labelWithString: L("若合并产生冲突，将自动提示打开冲突合并解决器。"))
                hint.font = .systemFont(ofSize: 11)
                hint.textColor = .secondaryLabelColor
                hint.frame = NSRect(x: 0, y: 2, width: 400, height: 18)

                [branchLabel, combo, stratLabel, stratPopup, hint].forEach(form.addSubview)
                alert.accessoryView = form
                alert.addButton(withTitle: L("开始合并"))
                alert.addButton(withTitle: L("取消"))
                alert.layout()
                alert.window.initialFirstResponder = combo

                let handle: (NSApplication.ModalResponse) -> Void = { response in
                    guard response == .alertFirstButtonReturn else { return }
                    let targetBranch = combo.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !targetBranch.isEmpty else {
                        Dialog.alert(title: L("无法合并"), message: L("请选择或输入要合并的分支名称。"), window: parentWindow)
                        return
                    }
                    let strategy = GitMergeStrategy(rawValue: stratPopup.indexOfSelectedItem) ?? .standard
                    VersionControlCommand.queue.async {
                        let mergeResult = Result { try copy.mergeGit(branch: targetBranch, strategy: strategy) }
                        let conflicted = (try? copy.conflictedPaths(in: ["."])) ?? []
                        DispatchQueue.main.async {
                            FileVersionStatusCache.shared.invalidate(around: copy.root)
                            refresh()
                            if !conflicted.isEmpty {
                                let openNow = Dialog.confirm(
                                    title: L("合并存在 \(conflicted.count) 个冲突文件"),
                                    message: L("是否立即打开 VS Code 风格冲突合并解决器，逐块选择采用当前更改或传入更改？"),
                                    confirmTitle: L("打开冲突解决器"),
                                    window: parentWindow
                                )
                                if openNow {
                                    let resolver = MergeConflictWindowController(copy: copy, conflictedPaths: conflicted, onResolved: refresh)
                                    self.present(resolver)
                                }
                                return
                            }
                            switch mergeResult {
                            case .success(let output):
                                let msg = output.combined.trimmingCharacters(in: .whitespacesAndNewlines)
                                Dialog.alert(title: L("合并完成"), message: msg.isEmpty ? L("已成功合并分支 \(targetBranch)。") : msg, window: parentWindow)
                            case .failure(let error):
                                Dialog.alert(title: L("合并失败"), message: error.localizedDescription, window: parentWindow)
                            }
                        }
                    }
                }
                if let parentWindow { alert.beginSheetModal(for: parentWindow, completionHandler: handle) }
                else { handle(alert.runModal()) }
            }
        }
    }

    private func openSVNMergeDialog(copy: WorkingCopy, refresh: @escaping () -> Void, parentWindow: NSWindow?) {
        VersionControlCommand.queue.async {
            let currentURL = copy.svnURL() ?? ""
            let rootURL = copy.svnReposRootURL() ?? currentURL
            DispatchQueue.main.async {
                let alert = NSAlert()
                alert.messageText = L("SVN 合并")
                alert.informativeText = L("目标工作副本：\(copy.root.path)\n当前 URL：\(currentURL)")

                let form = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 102))
                let srcLabel = NSTextField(labelWithString: L("来源 URL"))
                srcLabel.frame = NSRect(x: 0, y: 74, width: 72, height: 20)
                let srcField = NSTextField(frame: NSRect(x: 78, y: 72, width: 362, height: 24))
                srcField.stringValue = rootURL
                srcField.placeholderString = L("例如 http://.../trunk 或分支地址")

                let revLabel = NSTextField(labelWithString: L("修订范围"))
                revLabel.frame = NSRect(x: 0, y: 40, width: 72, height: 20)
                let revField = NSTextField(frame: NSRect(x: 78, y: 38, width: 220, height: 24))
                revField.placeholderString = L("留空自动合并，或如 120:150")

                let dryRunCheck = NSButton(checkboxWithTitle: L("仅试运行 (--dry-run)"), target: nil, action: nil)
                dryRunCheck.frame = NSRect(x: 306, y: 40, width: 134, height: 20)

                let hint = NSTextField(labelWithString: L("冲突将自动推迟并可直接在内置冲突合并解决器中逐块选择。"))
                hint.font = .systemFont(ofSize: 11)
                hint.textColor = .secondaryLabelColor
                hint.frame = NSRect(x: 0, y: 6, width: 440, height: 18)

                [srcLabel, srcField, revLabel, revField, dryRunCheck, hint].forEach(form.addSubview)
                alert.accessoryView = form
                alert.addButton(withTitle: L("开始合并"))
                alert.addButton(withTitle: L("取消"))
                alert.layout()
                alert.window.initialFirstResponder = srcField

                let handle: (NSApplication.ModalResponse) -> Void = { response in
                    guard response == .alertFirstButtonReturn else { return }
                    let sourceURL = srcField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !sourceURL.isEmpty else {
                        Dialog.alert(title: L("无法合并"), message: L("请输入来源分支或目录的 SVN URL。"), window: parentWindow)
                        return
                    }
                    let rev = revField.stringValue
                    let dryRun = dryRunCheck.state == .on
                    VersionControlCommand.queue.async {
                        let mergeResult = Result { try copy.mergeSVN(sourceURL: sourceURL, revisionRange: rev, dryRun: dryRun) }
                        let conflicted = dryRun ? [] : ((try? copy.conflictedPaths(in: ["."])) ?? [])
                        DispatchQueue.main.async {
                            if !dryRun {
                                FileVersionStatusCache.shared.invalidate(around: copy.root)
                                refresh()
                            }
                            if !conflicted.isEmpty {
                                let openNow = Dialog.confirm(
                                    title: L("SVN 合并存在 \(conflicted.count) 个冲突文件"),
                                    message: L("是否立即打开冲突合并解决器，逐块选择采用当前更改或传入更改？"),
                                    confirmTitle: L("打开冲突解决器"),
                                    window: parentWindow
                                )
                                if openNow {
                                    let resolver = MergeConflictWindowController(copy: copy, conflictedPaths: conflicted, onResolved: refresh)
                                    self.present(resolver)
                                }
                                return
                            }
                            switch mergeResult {
                            case .success(let output):
                                let msg = output.combined.trimmingCharacters(in: .whitespacesAndNewlines)
                                Dialog.alert(title: dryRun ? L("SVN 合并试运行结果") : L("SVN 合并完成"),
                                             message: msg.isEmpty ? L("操作已完成，没有产生改动。") : msg,
                                             window: parentWindow)
                            case .failure(let error):
                                Dialog.alert(title: L("SVN 合并失败"), message: error.localizedDescription, window: parentWindow)
                            }
                        }
                    }
                }
                if let parentWindow { alert.beginSheetModal(for: parentWindow, completionHandler: handle) }
                else { handle(alert.runModal()) }
            }
        }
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

    func present(_ controller: NSWindowController) {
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
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 840, height: 560),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = L("版本控制")
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 740, height: 395)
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
            (L("并排差异"), #selector(diffSelection)),
            (L("历史"), #selector(historySelection)),
            (copy.kind == .git ? L("暂存") : L("添加"), #selector(stageSelection))
        ]
        for (title, action) in actions {
            controls.addArrangedSubview(NSButton(title: title, target: self, action: action))
        }
        if copy.kind == .git {
            controls.addArrangedSubview(NSButton(title: L("取消暂存"), target: self, action: #selector(unstageSelection)))
        }
        controls.addArrangedSubview(NSButton(title: RepositoryAction.merge.title(for: copy.kind),
                                             target: self, action: #selector(openMerge)))
        controls.addArrangedSubview(NSButton(title: L("解决冲突…"), target: self, action: #selector(resolveConflicts)))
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
        case .unstage: performMutation(L("取消暂存")) { try copy.unstage(paths) }
        case .update: performMutation(action.title(for: copy.kind)) { try copy.update(paths) }
        case .merge: openMerge()
        case .resolveConflicts: resolveConflicts()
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
            self.updateControls()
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
        VersionControlUI.shared.openSideBySideDiff(copy: copy, paths: selected, parentWindow: window)
    }

    @objc private func openMerge() {
        guard let copy else { return }
        VersionControlUI.shared.openMergeDialog(copy: copy, refresh: { [weak self] in
            self?.refreshPane()
            self?.refreshChanges(keepOutput: true)
        }, parentWindow: window)
    }

    @objc private func resolveConflicts() {
        guard let copy else { return }
        VersionControlUI.shared.openConflictResolver(copy: copy, paths: paths, refresh: { [weak self] in
            self?.refreshPane()
            self?.refreshChanges(keepOutput: true)
        }, parentWindow: window)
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
        let selectedChanges = table.selectedRowIndexes.compactMap { changes.indices.contains($0) ? changes[$0] : nil }
        let hasConflicts = changes.contains(where: \.conflicted) || (copy?.isGitMergeInProgress ?? false)
        for case let button as NSButton in controls.arrangedSubviews {
            if button.action == #selector(stageSelection) {
                if copy?.kind == .svn {
                    button.isEnabled = !busy && selectedChanges.contains(where: { $0.primary == "unversioned" })
                } else {
                    button.isEnabled = !busy && selectedChanges.contains(where: { $0.secondary != " " || $0.primary == "?" || $0.conflicted })
                }
            } else if button.action == #selector(unstageSelection) {
                button.isEnabled = !busy && selectedChanges.contains(where: \.isGitStaged)
            } else if button.action == #selector(resolveConflicts) {
                button.isEnabled = !busy && hasConflicts
            } else {
                button.isEnabled = !busy
            }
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
