import AppKit

/// 仿 macOS 访达 / QSpace Pro 的「显示简介」窗口：
/// - 顶部：大图标、名称、实时大小（文件夹后台递归统计）、修改时间、复制路径按钮
/// - 通用：种类、大小、占用空间、包含（文件夹子项数/文件数/文件夹数）、位置、创建/修改/访问时间
/// - 属性与权限：所有者/用户组、POSIX 权限、可交互「已锁定」复选框
final class FileInfoWindowController: NSWindowController, NSWindowDelegate {
    private static var openWindows: [FileInfoWindowController] = []

    private let url: URL
    private let copyButton = NSButton(title: L("复制路径"), target: nil, action: nil)
    private let headerSizeLabel = NSTextField(labelWithString: "")
    private let sizeValueLabel = NSTextField(labelWithString: "")
    private let allocatedValueLabel = NSTextField(labelWithString: "")
    private var containsValueLabel: NSTextField?
    private let lockedCheckbox = NSButton(checkboxWithTitle: L("已锁定（防修改与误删）"), target: nil, action: nil)

    private var isCancelled = false

    init(url: URL) {
        self.url = url
        let isDir = Self.isDirectory(url)
        let winH: CGFloat = isDir ? 486 : 458
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 472, height: winH),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "\(url.lastPathComponent.isEmpty ? "/" : url.lastPathComponent) \(L("简介"))"
        super.init(window: window)
        window.delegate = self
        buildUI(isDirectory: isDir)
        if isDir {
            computeFolderStatsAsync()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    static func show(for url: URL) {
        let controller = FileInfoWindowController(url: url)
        openWindows.append(controller)
        if let window = controller.window {
            let screen = NSApp.keyWindow?.screen ?? NSScreen.main
            if let visible = screen?.visibleFrame {
                window.setFrameOrigin(NSPoint(
                    x: visible.midX - window.frame.width / 2,
                    y: visible.midY - window.frame.height / 2
                ))
            } else {
                window.center()
            }
        }
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        isCancelled = true
        Self.openWindows.removeAll { $0 === self }
    }

    private func buildUI(isDirectory: Bool) {
        guard let root = window?.contentView else { return }
        let w = root.bounds.width
        let h = root.bounds.height
        let item = FileItem(url: url)
        let keys: Set<URLResourceKey> = [
            .creationDateKey, .contentModificationDateKey, .contentAccessDateKey,
            .totalFileSizeKey, .totalFileAllocatedSizeKey, .fileSizeKey, .fileAllocatedSizeKey,
            .isUserImmutableKey, .isHiddenKey
        ]
        let rv = try? url.resourceValues(forKeys: keys)
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)

        let logicalBytes = Int64(rv?.totalFileSize ?? rv?.fileSize ?? Int(item.size))
        let allocatedBytes = Int64(rv?.totalFileAllocatedSize ?? rv?.fileAllocatedSize ?? Int(logicalBytes))
        let creation = rv?.creationDate
        let modified = rv?.contentModificationDate ?? item.modified
        let accessed = rv?.contentAccessDate

        // 顶部区域
        let topY = h - 86
        let icon = NSImageView(frame: NSRect(x: 22, y: topY, width: 64, height: 64))
        icon.image = item.icon
        icon.imageScaling = .scaleProportionallyUpOrDown
        root.addSubview(icon)

        let name = NSTextField(labelWithString: item.displayName)
        name.frame = NSRect(x: 98, y: topY + 34, width: 256, height: 22)
        name.font = .systemFont(ofSize: 15, weight: .semibold)
        name.lineBreakMode = .byTruncatingMiddle
        root.addSubview(name)

        headerSizeLabel.frame = NSRect(x: 98, y: topY + 12, width: 256, height: 18)
        headerSizeLabel.font = .systemFont(ofSize: 12)
        headerSizeLabel.textColor = .secondaryLabelColor
        headerSizeLabel.stringValue = isDirectory ? L("正在计算大小…") : formatSizeBrief(logicalBytes)
        root.addSubview(headerSizeLabel)

        let modStr = modified.map { DateFormatterStore.medium.string(from: $0) } ?? L("未知")
        let dateText = NSTextField(labelWithString: L("修改时间：") + modStr)
        dateText.frame = NSRect(x: 98, y: topY - 6, width: 256, height: 16)
        dateText.font = .systemFont(ofSize: 11)
        dateText.textColor = .secondaryLabelColor
        dateText.lineBreakMode = .byTruncatingMiddle
        root.addSubview(dateText)

        copyButton.frame = NSRect(x: w - 104, y: topY + 24, width: 82, height: 26)
        copyButton.bezelStyle = .rounded
        copyButton.font = .systemFont(ofSize: 11.5)
        copyButton.target = self
        copyButton.action = #selector(copyAbsolutePath(_:))
        root.addSubview(copyButton)

        var y = topY - 22
        addSeparator(y: y, width: w, in: root)
        y -= 24

        // 区块一：通用
        addSectionTitle(L("通用："), y: y, in: root)
        y -= 26

        addRow(label: L("种类："), value: item.kind, y: y, in: root)
        y -= 24

        addRow(label: L("大小："), field: sizeValueLabel, initial: isDirectory ? L("正在计算…") : formatSizeDetailed(logicalBytes), y: y, in: root)
        y -= 24

        addRow(label: L("占用空间："), field: allocatedValueLabel, initial: isDirectory ? L("正在计算…") : formatSizeDetailed(allocatedBytes), y: y, in: root)
        y -= 24

        if isDirectory {
            let containsField = NSTextField(labelWithString: L("正在统计…"))
            containsValueLabel = containsField
            addRow(label: L("包含："), field: containsField, initial: L("正在统计…"), y: y, in: root)
            y -= 24
        }

        let parentPath = url.deletingLastPathComponent().path
        addRow(label: L("位置："), value: parentPath, y: y, selectable: true, in: root)
        y -= 24

        if let creation {
            addRow(label: L("创建时间："), value: DateFormatterStore.medium.string(from: creation), y: y, in: root)
            y -= 24
        }
        addRow(label: L("修改时间："), value: modStr, y: y, in: root)
        y -= 24
        if let accessed {
            addRow(label: L("上次访问："), value: DateFormatterStore.medium.string(from: accessed), y: y, in: root)
            y -= 24
        }

        y -= 4
        addSeparator(y: y, width: w, in: root)
        y -= 24

        // 区块二：属性与权限
        addSectionTitle(L("属性与权限："), y: y, in: root)
        y -= 26

        let owner = (attrs?[.ownerAccountName] as? String) ?? "-"
        let group = (attrs?[.groupOwnerAccountName] as? String) ?? "-"
        addRow(label: L("所有者："), value: "\(owner) (\(group))", y: y, in: root)
        y -= 24

        let posix = (attrs?[.posixPermissions] as? NSNumber)?.intValue ?? 0
        let permString = "\(formatPOSIX(posix)) (\(String(format: "%o", posix)))"
        let hiddenNote = (rv?.isHidden == true) ? " · \(L("隐藏"))" : ""
        addRow(label: L("权限："), value: permString + hiddenNote, y: y, in: root)
        y -= 28

        lockedCheckbox.frame = NSRect(x: 124, y: y, width: 260, height: 20)
        lockedCheckbox.font = .systemFont(ofSize: 12)
        lockedCheckbox.state = (rv?.isUserImmutable == true) ? .on : .off
        lockedCheckbox.target = self
        lockedCheckbox.action = #selector(toggleLocked(_:))
        root.addSubview(lockedCheckbox)
    }

    private func addSectionTitle(_ title: String, y: CGFloat, in root: NSView) {
        let label = NSTextField(labelWithString: title)
        label.frame = NSRect(x: 24, y: y, width: 160, height: 18)
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = .labelColor
        root.addSubview(label)
    }

    private func addRow(label: String, value: String, y: CGFloat, selectable: Bool = false, in root: NSView) {
        let val = NSTextField(labelWithString: value)
        addRow(label: label, field: val, initial: value, y: y, selectable: selectable, in: root)
    }

    private func addRow(label: String, field: NSTextField, initial: String, y: CGFloat, selectable: Bool = false, in root: NSView) {
        let key = NSTextField(labelWithString: label)
        key.frame = NSRect(x: 24, y: y, width: 92, height: 18)
        key.font = .systemFont(ofSize: 12)
        key.alignment = .right
        key.textColor = .secondaryLabelColor
        root.addSubview(key)

        field.stringValue = initial
        field.frame = NSRect(x: 124, y: y, width: 326, height: 18)
        field.font = .systemFont(ofSize: 12)
        field.textColor = .labelColor
        field.lineBreakMode = .byTruncatingMiddle
        field.isSelectable = selectable
        field.toolTip = initial
        root.addSubview(field)
    }

    private func addSeparator(y: CGFloat, width: CGFloat, in root: NSView) {
        let box = NSBox(frame: NSRect(x: 22, y: y, width: width - 44, height: 1))
        box.boxType = .separator
        root.addSubview(box)
    }

    private func formatSizeBrief(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func formatSizeDetailed(_ bytes: Int64) -> String {
        let human = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        let exact = nf.string(from: NSNumber(value: bytes)) ?? "\(bytes)"
        return "\(human)（\(exact) \(L("字节"))）"
    }

    private func formatPOSIX(_ mode: Int) -> String {
        let bits = [
            (0o400, "r"), (0o200, "w"), (0o100, "x"),
            (0o040, "r"), (0o020, "w"), (0o010, "x"),
            (0o004, "r"), (0o002, "w"), (0o001, "x")
        ]
        return bits.map { (mode & $0.0) != 0 ? $0.1 : "-" }.joined()
    }

    /// 后台递归统计文件夹大小、磁盘占用、子文件夹数与文件数（支持中途取消与实时更新）
    private func computeFolderStatsAsync() {
        let targetURL = self.url
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let fm = FileManager.default
            let keys: [URLResourceKey] = [
                .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey,
                .totalFileSizeKey, .fileSizeKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey
            ]
            guard let enumerator = fm.enumerator(
                at: targetURL,
                includingPropertiesForKeys: keys,
                options: [],
                errorHandler: { _, _ in true }
            ) else {
                DispatchQueue.main.async {
                    guard let self, !self.isCancelled else { return }
                    self.headerSizeLabel.stringValue = self.formatSizeBrief(0)
                    self.sizeValueLabel.stringValue = self.formatSizeDetailed(0)
                    self.allocatedValueLabel.stringValue = self.formatSizeDetailed(0)
                    self.containsValueLabel?.stringValue = L("0 个项目")
                }
                return
            }

            var totalLogical: Int64 = 0
            var totalAllocated: Int64 = 0
            var fileCount = 0
            var dirCount = 0
            var lastUIUpdate = Date.distantPast

            for case let entry as URL in enumerator {
                if self?.isCancelled == true { return }
                guard let rv = try? entry.resourceValues(forKeys: Set(keys)) else { continue }
                if rv.isSymbolicLink == true {
                    fileCount += 1
                    continue
                }
                if rv.isDirectory == true {
                    dirCount += 1
                } else {
                    fileCount += 1
                    let sz = Int64(rv.totalFileSize ?? rv.fileSize ?? 0)
                    let alloc = Int64(rv.totalFileAllocatedSize ?? rv.fileAllocatedSize ?? Int(sz))
                    totalLogical += sz
                    totalAllocated += alloc
                }
                let now = Date()
                if now.timeIntervalSince(lastUIUpdate) > 0.15 {
                    lastUIUpdate = now
                    let snapL = totalLogical, snapA = totalAllocated, snapF = fileCount, snapD = dirCount
                    DispatchQueue.main.async { [weak self] in
                        self?.applyStats(logical: snapL, allocated: snapA, files: snapF, dirs: snapD, done: false)
                    }
                }
            }

            let finalL = totalLogical, finalA = totalAllocated, finalF = fileCount, finalD = dirCount
            DispatchQueue.main.async { [weak self] in
                self?.applyStats(logical: finalL, allocated: finalA, files: finalF, dirs: finalD, done: true)
            }
        }
    }

    private func applyStats(logical: Int64, allocated: Int64, files: Int, dirs: Int, done: Bool) {
        guard !isCancelled else { return }
        let suffix = done ? "" : "…"
        headerSizeLabel.stringValue = formatSizeBrief(logical) + suffix
        sizeValueLabel.stringValue = formatSizeDetailed(logical) + suffix
        sizeValueLabel.toolTip = sizeValueLabel.stringValue
        allocatedValueLabel.stringValue = formatSizeDetailed(allocated) + suffix
        allocatedValueLabel.toolTip = allocatedValueLabel.stringValue
        let total = files + dirs
        let summary = L("\(total) 个项目（\(dirs) 个文件夹，\(files) 个文件）") + suffix
        containsValueLabel?.stringValue = summary
        containsValueLabel?.toolTip = summary
    }

    @objc private func toggleLocked(_ sender: NSButton) {
        let shouldLock = sender.state == .on
        var mutableURL = url
        var values = URLResourceValues()
        values.isUserImmutable = shouldLock
        do {
            try mutableURL.setResourceValues(values)
        } catch {
            sender.state = shouldLock ? .off : .on
            Dialog.alert(title: L("无法更改锁定状态"), message: error.localizedDescription, window: window)
        }
    }

    @objc private func copyAbsolutePath(_ sender: Any) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(url.path, forType: .string)
        copyButton.title = L("已复制")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.copyButton.title = L("复制路径")
        }
    }
}
