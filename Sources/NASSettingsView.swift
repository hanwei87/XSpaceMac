import Foundation
import AppKit

/// 嵌入「布局」页底部的网络 NAS 管理区块：已配置列表 + 添加 / 移除。
/// 添加走三步向导（地址 → 账号密码 → 多选共享），移除会清钥匙串并卸载挂载。
final class NASSettingsView: NSView {
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let addButton = NSButton()
    private let openButton = NSButton()
    private let renameButton = NSButton()
    private let removeButton = NSButton()
    private let hintLabel = NSTextField(labelWithString: "")
    private var mounts: [NASMount] = []
    // 必须强引用向导：NSButton.target 是弱引用，局部变量释放后「检测」等按钮会全部失效
    private var wizard: NASWizard?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
        reload()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func build() {
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .bezelBorder
        scrollView.drawsBackground = true

        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        nameCol.title = L("名称")
        nameCol.width = 140
        let pathCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("path"))
        pathCol.title = L("地址")
        pathCol.width = 320
        tableView.addTableColumn(nameCol)
        tableView.addTableColumn(pathCol)
        tableView.rowHeight = 21
        tableView.intercellSpacing = NSSize(width: 0, height: 1)
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = false
        tableView.allowsEmptySelection = true
        tableView.dataSource = self
        tableView.delegate = self
        scrollView.documentView = tableView
        addSubview(scrollView)

        addButton.title = L("添加 NAS…")
        addButton.bezelStyle = .rounded
        addButton.target = self
        addButton.action = #selector(addNAS)
        addSubview(addButton)

        openButton.title = L("在工作区打开")
        openButton.bezelStyle = .rounded
        openButton.target = self
        openButton.action = #selector(openSelectedNAS)
        addSubview(openButton)

        renameButton.title = L("重命名")
        renameButton.bezelStyle = .rounded
        renameButton.target = self
        renameButton.action = #selector(renameNAS)
        addSubview(renameButton)

        removeButton.title = L("移除")
        removeButton.bezelStyle = .rounded
        removeButton.target = self
        removeButton.action = #selector(removeNAS)
        addSubview(removeButton)

        // 双击名称单元格直接改名
        tableView.doubleAction = #selector(renameNAS)
        tableView.target = self

        hintLabel.stringValue = L("也可在主窗口左侧边栏「网络 NAS」直接点击打开")
        hintLabel.font = NSFont.systemFont(ofSize: 11)
        hintLabel.textColor = .tertiaryLabelColor
        hintLabel.lineBreakMode = .byTruncatingTail
        addSubview(hintLabel)
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        scrollView.frame = NSRect(x: 0, y: 34, width: w, height: max(0, h - 38))
        addButton.frame = NSRect(x: 0, y: 4, width: 92, height: 26)
        openButton.frame = NSRect(x: 98, y: 4, width: 102, height: 26)
        renameButton.frame = NSRect(x: 206, y: 4, width: 60, height: 26)
        removeButton.frame = NSRect(x: 272, y: 4, width: 56, height: 26)
        hintLabel.frame = NSRect(x: 334, y: 8, width: max(0, w - 334), height: 18)
    }

    @objc private func openSelectedNAS() {
        let row = tableView.selectedRow
        guard row >= 0, row < mounts.count else { return }
        NotificationCenter.default.post(name: .xspaceOpenNASRequested, object: mounts[row])
    }

    /// 供外部（布局页重建 / 配置变化）刷新列表
    func refresh() { reload() }

    private func reload() {
        mounts = AppSettings.nasMounts
        // 无数据时关掉斑马纹，避免空行看起来像有内容
        tableView.usesAlternatingRowBackgroundColors = !mounts.isEmpty
        tableView.reloadData()
    }

    @objc private func addNAS() {
        let wizard = NASWizard { [weak self] in
            self?.reload()
        }
        self.wizard = wizard
        guard let sheet = wizard.window else { return }
        if let parent = window {
            parent.beginSheet(sheet) { [weak self] _ in
                self?.wizard = nil
            }
        } else {
            // 非 sheet 场景下结束时也释放强引用
            NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: sheet, queue: .main
            ) { [weak self] _ in
                self?.wizard = nil
            }
            sheet.makeKeyAndOrderFront(nil)
        }
    }

    @objc private func renameNAS() {
        // 双击时优先用点击行，按钮点击时用选中行
        let row = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        guard row >= 0, row < mounts.count else { return }
        let mount = mounts[row]

        let alert = NSAlert()
        alert.messageText = L("重命名 NAS")
        alert.informativeText = L("输入新的显示名称，侧边栏与列表会同步更新。")
        alert.addButton(withTitle: L("确定"))
        alert.addButton(withTitle: L("取消"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = mount.displayName
        field.font = NSFont.systemFont(ofSize: 13)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let newName = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty, newName != mount.displayName else { return }

        var list = AppSettings.nasMounts
        if let idx = list.firstIndex(where: { $0.id == mount.id }) {
            list[idx].displayName = newName
            AppSettings.nasMounts = list   // setter 会发通知，侧边栏随之刷新
        }
        reload()
    }

    @objc private func removeNAS() {
        let row = tableView.selectedRow
        guard row >= 0, row < mounts.count else { return }
        let mount = mounts[row]
        let alert = NSAlert()
        alert.messageText = L("移除 NAS 挂载点")
        alert.informativeText = L("确定要移除「\(mount.displayName)」吗？密码也会一并从钥匙串删除。")
        alert.addButton(withTitle: L("移除"))
        alert.addButton(withTitle: L("取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        NASKeychain.remove(host: mount.host, username: mount.username, share: mount.share)
        NASManager.shared.unmount(mount)
        var list = AppSettings.nasMounts
        list.removeAll { $0.id == mount.id }
        AppSettings.nasMounts = list
        reload()
    }
}

// MARK: - TableView 数据源

extension NASSettingsView: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { mounts.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let mount = mounts[row]
        let cell = NSTextField(labelWithString: "")
        cell.font = NSFont.systemFont(ofSize: 12)
        cell.lineBreakMode = .byTruncatingMiddle
        if tableColumn?.identifier.rawValue == "name" {
            cell.stringValue = mount.displayName
        } else {
            cell.stringValue = "\(mount.displayAddress)  (\(mount.username))"
        }
        return cell
    }
}

// MARK: - 添加 NAS 向导

/// sheet 弹出时没有标题栏红绿灯，用自定义 contentView 捕获 Esc 关闭
private final class NASWizardContentView: NSView {
    var onCancel: (() -> Void)?
    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

final class NASWizard: NSObject {
    var window: NSWindow?
    private var proto: NASProtocol = .smb
    private var host = ""
    private var manualShare = ""
    private var username = ""
    private var password = ""
    private var shares: [(name: String, type: String)] = []
    private var selectedShares: Set<String> = []
    private var onDone: (() -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private let messageLabel = NSTextField(labelWithString: "")
    private let protoPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let inputField = NSTextField()
    private let passwordField = NSSecureTextField()
    private let sharePathField = NSTextField()
    private let shareScrollView = NSScrollView()
    private let shareTableView = NSTableView()
    private let progress = NSProgressIndicator()
    private let backButton = NSButton()
    private let nextButton = NSButton()
    private let cancelButton = NSButton()

    private enum Step { case host, credentials, shares }
    private var step: Step = .host

    init(onDone: @escaping () -> Void) {
        super.init()
        self.onDone = onDone
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 470, height: 356),
                           styleMask: [.titled, .closable], backing: .buffered, defer: false)
        win.title = L("添加网络 NAS / WebDAV")
        win.isReleasedWhenClosed = false
        let content = NASWizardContentView(frame: NSRect(x: 0, y: 0, width: 470, height: 356))
        content.onCancel = { [weak self] in self?.close() }
        win.contentView = content
        window = win
        build()
        showStep(.host)
    }

    private func build() {
        guard let content = window?.contentView else { return }
        titleLabel.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        content.addSubview(titleLabel)

        messageLabel.font = NSFont.systemFont(ofSize: 12)
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.lineBreakMode = .byWordWrapping
        content.addSubview(messageLabel)

        protoPopup.addItems(withTitles: NASProtocol.allCases.map(\.title))
        protoPopup.selectItem(at: 0)
        protoPopup.target = self
        protoPopup.action = #selector(protoChanged)
        content.addSubview(protoPopup)

        inputField.font = NSFont.systemFont(ofSize: 13)
        inputField.placeholderString = "192.168.1.2 或 182.92.124.35:56789"
        content.addSubview(inputField)

        passwordField.font = NSFont.systemFont(ofSize: 13)
        passwordField.placeholderString = L("密码")
        content.addSubview(passwordField)

        sharePathField.font = NSFont.systemFont(ofSize: 13)
        content.addSubview(sharePathField)

        shareScrollView.hasVerticalScroller = true
        shareScrollView.borderType = .bezelBorder
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("share"))
        col.title = L("共享文件夹")
        col.width = 390
        shareTableView.addTableColumn(col)
        shareTableView.rowHeight = 24
        shareTableView.dataSource = self
        shareTableView.delegate = self
        shareScrollView.documentView = shareTableView
        content.addSubview(shareScrollView)

        progress.style = .spinning
        progress.isIndeterminate = true
        progress.isHidden = true
        content.addSubview(progress)

        backButton.title = L("上一步")
        backButton.bezelStyle = .rounded
        backButton.target = self
        backButton.action = #selector(back)
        content.addSubview(backButton)

        nextButton.title = L("下一步")
        nextButton.bezelStyle = .rounded
        nextButton.target = self
        nextButton.action = #selector(next)
        content.addSubview(nextButton)

        cancelButton.title = L("取消")
        cancelButton.bezelStyle = .rounded
        cancelButton.target = self
        cancelButton.action = #selector(cancelWizard)
        content.addSubview(cancelButton)
    }

    @objc private func protoChanged() {
        let idx = protoPopup.indexOfSelectedItem
        if NASProtocol.allCases.indices.contains(idx) {
            proto = NASProtocol.allCases[idx]
        }
        updateStepHints()
    }

    private func updateStepHints() {
        guard step == .host else { return }
        switch proto {
        case .smb:
            messageLabel.stringValue = L("局域网可直接填 IP（如 192.168.1.2）；外网转发 SMB 可带端口（如 ip:56789/共享名）。")
            inputField.placeholderString = "192.168.1.2 或 182.92.124.35:56789/共享名"
        case .webdav:
            messageLabel.stringValue = L("飞牛 / 群晖等外网常用 WebDAV：填 IP:端口（如 182.92.124.35:56789 或带子路径 /dav）。")
            inputField.placeholderString = "182.92.124.35:56789 或 http://ip:5005/dav"
        case .webdavs:
            messageLabel.stringValue = L("HTTPS 加密 WebDAV：填域名或 IP:端口（如 nas.example.com:5006）。")
            inputField.placeholderString = "https://nas.example.com:5006/dav"
        }
    }

    private func showStep(_ newStep: Step) {
        step = newStep
        guard let content = window?.contentView else { return }
        let w = content.bounds.width
        titleLabel.frame = NSRect(x: 24, y: 308, width: w - 48, height: 22)
        messageLabel.frame = NSRect(x: 24, y: 262, width: w - 48, height: 42)
        backButton.frame = NSRect(x: 24, y: 20, width: 80, height: 28)
        backButton.isHidden = (newStep == .host)
        cancelButton.frame = NSRect(x: w - 196, y: 20, width: 80, height: 28)
        nextButton.frame = NSRect(x: w - 108, y: 20, width: 84, height: 28)
        progress.frame = NSRect(x: w - 230, y: 24, width: 20, height: 20)

        protoPopup.isHidden = true
        inputField.isHidden = true
        passwordField.isHidden = true
        sharePathField.isHidden = true
        shareScrollView.isHidden = true

        switch newStep {
        case .host:
            titleLabel.stringValue = L("第 1 步：选择协议并输入 NAS 地址")
            protoPopup.isHidden = false
            protoPopup.frame = NSRect(x: 24, y: 224, width: 220, height: 26)
            protoPopup.selectItem(at: NASProtocol.allCases.firstIndex(of: proto) ?? 0)
            inputField.isHidden = false
            inputField.frame = NSRect(x: 24, y: 184, width: w - 48, height: 26)
            inputField.stringValue = host
            updateStepHints()
            nextButton.title = L("下一步")
            focus(inputField)

        case .credentials:
            titleLabel.stringValue = L("第 2 步：输入账号、密码与目录")
            let scheme = proto.scheme
            if proto == .smb {
                messageLabel.stringValue = L("连接 \(scheme)://\(host)/ 。外网自定义端口若无法自动枚举共享，可直接填写下方「共享名」直连。")
                sharePathField.placeholderString = L("共享名（留空则自动检测；外网端口建议直接填，如 个人存储空间）")
                nextButton.title = manualShare.isEmpty ? L("检测 / 连接") : L("直接连接")
            } else {
                messageLabel.stringValue = L("连接 WebDAV：\(scheme)://\(host)/ 。飞牛 NAS 子路径通常留空或填对应共享路径。")
                sharePathField.placeholderString = L("子路径（可选，留空挂载根目录，如 dav 或 个人文件）")
                nextButton.title = L("连接并添加")
            }
            inputField.isHidden = false
            passwordField.isHidden = false
            sharePathField.isHidden = false
            inputField.frame = NSRect(x: 24, y: 220, width: w - 48, height: 26)
            passwordField.frame = NSRect(x: 24, y: 182, width: w - 48, height: 26)
            sharePathField.frame = NSRect(x: 24, y: 144, width: w - 48, height: 26)
            inputField.placeholderString = L("用户名")
            inputField.stringValue = username
            passwordField.stringValue = password
            sharePathField.stringValue = manualShare
            focus(inputField)

        case .shares:
            titleLabel.stringValue = L("第 3 步：选择要添加的共享文件夹")
            messageLabel.stringValue = L("找到 \(shares.count) 个共享文件夹，勾选要添加为挂载点的目录。")
            shareScrollView.isHidden = false
            shareScrollView.frame = NSRect(x: 24, y: 70, width: w - 48, height: 176)
            shareTableView.reloadData()
            nextButton.title = L("完成")
        }
    }

    private func focus(_ field: NSView) {
        window?.makeFirstResponder(field)
    }

    private func setBusy(_ busy: Bool) {
        progress.isHidden = !busy
        if busy { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
        nextButton.isEnabled = !busy
        backButton.isEnabled = !busy
        cancelButton.isEnabled = !busy
    }

    @objc private func cancelWizard() { close() }

    @objc private func back() {
        switch step {
        case .shares: showStep(.credentials)
        case .credentials: showStep(.host)
        case .host: break
        }
    }

    /// 解析用户粘贴的地址：自动识别 smb://、http://、https:// 以及尾部附带的共享名/子路径
    private func parseHostInput(_ raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("https://") {
            proto = .webdavs
            text = String(text.dropFirst(8))
        } else if text.lowercased().hasPrefix("http://") {
            proto = .webdav
            text = String(text.dropFirst(7))
        } else if text.lowercased().hasPrefix("smb://") {
            proto = .smb
            text = String(text.dropFirst(6))
        }
        if let slash = text.firstIndex(of: "/") {
            host = String(text[..<slash])
            let remainder = String(text[text.index(after: slash)...]).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !remainder.isEmpty { manualShare = remainder }
        } else {
            host = text
        }
    }

    private func saveAndMountSingle(share: String) {
        let cleanShare = share.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        NASKeychain.save(host: host, username: username, share: cleanShare, password: password)
        let defaultName: String
        if !cleanShare.isEmpty {
            defaultName = cleanShare
        } else {
            let hostOnly = host.split(separator: ":").first.map(String.init) ?? host
            defaultName = "NAS (\(hostOnly))"
        }
        let mount = NASMount(id: UUID(), host: host, share: cleanShare,
                             username: username, displayName: defaultName, proto: proto)
        setBusy(true)
        NASManager.shared.mountAsync(mount) { [weak self] ok, _, err in
            guard let self else { return }
            self.setBusy(false)
            if ok {
                var list = AppSettings.nasMounts
                if !list.contains(where: { $0.host == self.host && $0.share == cleanShare && $0.username == self.username && $0.effectiveProtocol == self.proto }) {
                    list.append(mount)
                    AppSettings.nasMounts = list
                }
                self.onDone?()
                self.close()
                NotificationCenter.default.post(name: .xspaceOpenNASRequested, object: mount)
            } else {
                let reason = err ?? L("未知错误")
                self.alert(L("连接失败：\(reason)\n\n提示：如果是外网飞牛 NAS，请确认后台开启的是 WebDAV (HTTP/HTTPS) 还是 SMB，以及端口号和子路径是否正确。"))
            }
        }
    }

    @objc private func next() {
        switch step {
        case .host:
            let value = inputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { alert(L("请输入 NAS 地址")); return }
            parseHostInput(value)
            showStep(.credentials)

        case .credentials:
            username = inputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            password = passwordField.stringValue
            manualShare = sharePathField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !username.isEmpty, !password.isEmpty else { alert(L("请输入用户名和密码")); return }

            // WebDAV 或用户已手动填写 SMB 共享名：直接挂载测试并添加（跳过容易在公网自定义端口失败的 smbutil 枚举）
            if proto != .smb || !manualShare.isEmpty {
                saveAndMountSingle(share: manualShare)
                return
            }

            // SMB 且未填共享名：尝试自动枚举共享文件夹
            setBusy(true)
            NASManager.shared.listShares(host: host, username: username, password: password) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.setBusy(false)
                    switch result {
                    case .failure(let err):
                        self.alert(L("自动检测共享列表失败：\(err.localizedDescription)\n\n如果这是公网转发/自定义端口的飞牛 NAS：\n1) 请在上方「共享名」直接填文件夹名后点「检测 / 连接」直连；\n2) 或者返回上一步将协议切换为 WebDAV (http:// 或 https://)。"))
                    case .success(let shares):
                        self.shares = shares
                        self.selectedShares = []
                        self.showStep(.shares)
                    }
                }
            }

        case .shares:
            guard !selectedShares.isEmpty else { alert(L("请至少勾选一个共享文件夹")); return }
            setBusy(true)
            for share in selectedShares {
                NASKeychain.save(host: host, username: username, share: share, password: password)
                let mount = NASMount(id: UUID(), host: host, share: share,
                                     username: username, displayName: share, proto: .smb)
                var list = AppSettings.nasMounts
                if !list.contains(where: { $0.host == host && $0.share == share && $0.username == username }) {
                    list.append(mount)
                    AppSettings.nasMounts = list
                }
                _ = NASManager.shared.mount(mount, interactive: true)
            }
            setBusy(false)
            onDone?()
            close()
        }
    }

    private func alert(_ message: String) {
        let a = NSAlert()
        a.messageText = L("无法继续")
        a.informativeText = message
        a.addButton(withTitle: L("好"))
        if let win = window { a.beginSheetModal(for: win) { _ in } }
    }

    private func close() {
        guard let win = window else { return }
        if win.isSheet { win.sheetParent?.endSheet(win) } else { win.orderOut(nil) }
    }
}

// MARK: - 共享列表

extension NASWizard: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { shares.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let share = shares[row]
        let cell = NSTableCellView()
        let check = NSButton(checkboxWithTitle: "\(share.name)   (\(share.type))", target: self, action: #selector(toggleShare(_:)))
        check.tag = row
        check.state = selectedShares.contains(share.name) ? .on : .off
        check.frame = NSRect(x: 4, y: 2, width: 370, height: 20)
        cell.addSubview(check)
        return cell
    }

    @objc private func toggleShare(_ sender: NSButton) {
        let name = shares[sender.tag].name
        if sender.state == .on { selectedShares.insert(name) } else { selectedShares.remove(name) }
    }
}
