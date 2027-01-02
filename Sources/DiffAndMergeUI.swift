import AppKit

// MARK: - 共用双栏同步滚动代码视图渲染器

enum DiffTextRenderer {
    static let codeFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    static let gutterFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

    static func makeCodeScrollView(editable: Bool = false) -> (scroll: NSScrollView, textView: NSTextView) {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = false
        scroll.borderType = .bezelBorder

        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        textView.isEditable = editable
        textView.isSelectable = true
        textView.isRichText = !editable
        textView.allowsUndo = editable
        textView.font = codeFont
        textView.usesFindBar = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.textContainerInset = NSSize(width: 6, height: 8)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = true
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                                       height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = textView
        scroll.contentView.postsBoundsChangedNotifications = true
        return (scroll, textView)
    }

    /// 渲染左右双栏严格等行高的富文本（带行号、背景高亮、行内字符差异强调与对齐填充行）。
    static func buildSideBySideAttributed(
        rows: [DiffRow],
        conflictStyle: Bool = false
    ) -> (left: NSAttributedString, right: NSAttributedString, rowLineStarts: [Int]) {
        let leftOut = NSMutableAttributedString()
        let rightOut = NSMutableAttributedString()
        var rowLineStarts: [Int] = []
        rowLineStarts.reserveCapacity(rows.count)

        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = 18
        paragraph.maximumLineHeight = 18
        paragraph.lineBreakMode = .byClipping

        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: codeFont,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ]
        let gutterAttrs: [NSAttributedString.Key: Any] = [
            .font: gutterFont,
            .foregroundColor: NSColor.tertiaryLabelColor,
            .paragraphStyle: paragraph
        ]

        let deleteBg = (conflictStyle ? NSColor.systemGreen : NSColor.systemRed).withAlphaComponent(0.15)
        let deleteStrongBg = (conflictStyle ? NSColor.systemGreen : NSColor.systemRed).withAlphaComponent(0.32)
        let addBg = (conflictStyle ? NSColor.systemBlue : NSColor.systemGreen).withAlphaComponent(0.15)
        let addStrongBg = (conflictStyle ? NSColor.systemBlue : NSColor.systemGreen).withAlphaComponent(0.32)
        let fillerBg = NSColor.separatorColor.withAlphaComponent(0.12)
        let infoBg = NSColor.controlAccentColor.withAlphaComponent(0.14)

        let maxLine = max(rows.compactMap(\.leftLine).max() ?? 1, rows.compactMap(\.rightLine).max() ?? 1)
        let digits = max(3, String(maxLine).count)

        func gutterString(_ num: Int?) -> String {
            if let num {
                let s = String(num)
                let pad = String(repeating: " ", count: max(0, digits - s.count))
                return pad + s + " │ "
            }
            return String(repeating: " ", count: digits) + " │ "
        }

        for (index, row) in rows.enumerated() {
            rowLineStarts.append(index)
            let isLast = index == rows.count - 1
            let nl = isLast ? "" : "\n"

            let lGutter = gutterString(row.leftLine)
            let rGutter = gutterString(row.rightLine)

            var lBg: NSColor? = nil
            var rBg: NSColor? = nil
            switch row.kind {
            case .unchanged: break
            case .deleted:
                lBg = deleteBg
                rBg = fillerBg
            case .added:
                lBg = fillerBg
                rBg = addBg
            case .modified:
                lBg = deleteBg
                rBg = addBg
            case .info:
                lBg = infoBg
                rBg = infoBg
            }

            var lGutterA = gutterAttrs
            var rGutterA = gutterAttrs
            var lTextA = baseAttrs
            var rTextA = baseAttrs
            if let lBg {
                lGutterA[.backgroundColor] = lBg
                lTextA[.backgroundColor] = lBg
            }
            if let rBg {
                rGutterA[.backgroundColor] = rBg
                rTextA[.backgroundColor] = rBg
            }
            if row.kind == .info {
                lTextA[.font] = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold)
                rTextA[.font] = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold)
                lTextA[.foregroundColor] = NSColor.secondaryLabelColor
                rTextA[.foregroundColor] = NSColor.secondaryLabelColor
            }

            let lLineAttr = NSMutableAttributedString(string: lGutter, attributes: lGutterA)
            let rLineAttr = NSMutableAttributedString(string: rGutter, attributes: rGutterA)
            let lBodyStart = lLineAttr.length
            let rBodyStart = rLineAttr.length
            lLineAttr.append(NSAttributedString(string: row.leftText + nl, attributes: lTextA))
            rLineAttr.append(NSAttributedString(string: row.rightText + nl, attributes: rTextA))

            // 对修改行高亮具体变更的字符区间，一眼看清改了哪几个字符
            if row.kind == .modified, !row.leftText.isEmpty, !row.rightText.isEmpty {
                let (lRange, rRange) = inlineDiffRanges(old: row.leftText, new: row.rightText)
                if lRange.length > 0 {
                    lLineAttr.addAttribute(.backgroundColor, value: deleteStrongBg,
                                           range: NSRange(location: lBodyStart + lRange.location, length: lRange.length))
                }
                if rRange.length > 0 {
                    rLineAttr.addAttribute(.backgroundColor, value: addStrongBg,
                                           range: NSRange(location: rBodyStart + rRange.location, length: rRange.length))
                }
            }

            leftOut.append(lLineAttr)
            rightOut.append(rLineAttr)
        }
        return (leftOut, rightOut, rowLineStarts)
    }

    private static func inlineDiffRanges(old: String, new: String) -> (NSRange, NSRange) {
        let a = Array(old.utf16)
        let b = Array(new.utf16)
        var prefix = 0
        let minLen = min(a.count, b.count)
        while prefix < minLen && a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < (minLen - prefix) && a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        return (
            NSRange(location: prefix, length: max(0, a.count - prefix - suffix)),
            NSRange(location: prefix, length: max(0, b.count - prefix - suffix))
        )
    }
}

// MARK: - 双栏左右对比差异查看器（支持同步对比滚动）

final class SideBySideDiffWindowController: NSWindowController {
    private let documents: [FileDiffDocument]
    private var currentDocIndex = 0
    private var currentHunkIndex = -1
    private var showingRawPatch = false
    private var isSyncingScroll = false

    private let filePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let statsLabel = NSTextField(labelWithString: "")
    private let prevDiffButton = NSButton(title: L("↑ 上一处"), target: nil, action: nil)
    private let nextDiffButton = NSButton(title: L("↓ 下一处"), target: nil, action: nil)
    private let modeSegment = NSSegmentedControl(labels: [L("并排对比"), L("原始补丁")],
                                                 trackingMode: .selectOne, target: nil, action: nil)

    private let splitView = NSSplitView()
    private let leftHeader = NSTextField(labelWithString: "")
    private let rightHeader = NSTextField(labelWithString: "")
    private let leftPane: (scroll: NSScrollView, textView: NSTextView)
    private let rightPane: (scroll: NSScrollView, textView: NSTextView)
    private let rawPane: (scroll: NSScrollView, textView: NSTextView)

    private var observers: [NSObjectProtocol] = []

    init(title: String, documents: [FileDiffDocument]) {
        self.documents = documents
        self.leftPane = DiffTextRenderer.makeCodeScrollView(editable: false)
        self.rightPane = DiffTextRenderer.makeCodeScrollView(editable: false)
        self.rawPane = DiffTextRenderer.makeCodeScrollView(editable: false)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1140, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 820, height: 460)
        super.init(window: window)
        buildUI()
        bindSynchronizedScroll()
        loadDocument(at: 0)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    private func buildUI() {
        guard let root = window?.contentView else { return }

        let toolbar = NSView()
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(toolbar)

        filePopup.target = self
        filePopup.action = #selector(fileChanged(_:))
        for doc in documents {
            filePopup.addItem(withTitle: "\(doc.path)  (+\(doc.additions) / -\(doc.deletions))")
        }
        filePopup.isEnabled = documents.count > 1

        statsLabel.font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
        statsLabel.textColor = .secondaryLabelColor

        prevDiffButton.bezelStyle = .rounded
        prevDiffButton.target = self
        prevDiffButton.action = #selector(goPrevHunk)

        nextDiffButton.bezelStyle = .rounded
        nextDiffButton.target = self
        nextDiffButton.action = #selector(goNextHunk)

        modeSegment.selectedSegment = 0
        modeSegment.target = self
        modeSegment.action = #selector(modeChanged(_:))

        for v in [filePopup, statsLabel, prevDiffButton, nextDiffButton, modeSegment] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            toolbar.addSubview(v)
        }

        // 左右并排容器
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(splitView)

        let leftContainer = makeTitledCodePane(header: leftHeader, tint: NSColor.systemRed.withAlphaComponent(0.08),
                                               scroll: leftPane.scroll)
        let rightContainer = makeTitledCodePane(header: rightHeader, tint: NSColor.systemGreen.withAlphaComponent(0.08),
                                                scroll: rightPane.scroll)
        splitView.addArrangedSubview(leftContainer)
        splitView.addArrangedSubview(rightContainer)

        rawPane.scroll.translatesAutoresizingMaskIntoConstraints = false
        rawPane.scroll.isHidden = true
        root.addSubview(rawPane.scroll)

        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            toolbar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            toolbar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            toolbar.heightAnchor.constraint(equalToConstant: 30),

            filePopup.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor),
            filePopup.centerYAnchor.constraint(equalTo: toolbar.centerYAnchor),
            filePopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 260),
            filePopup.widthAnchor.constraint(lessThanOrEqualToConstant: 480),

            statsLabel.leadingAnchor.constraint(equalTo: filePopup.trailingAnchor, constant: 12),
            statsLabel.centerYAnchor.constraint(equalTo: toolbar.centerYAnchor),

            modeSegment.trailingAnchor.constraint(equalTo: toolbar.trailingAnchor),
            modeSegment.centerYAnchor.constraint(equalTo: toolbar.centerYAnchor),

            nextDiffButton.trailingAnchor.constraint(equalTo: modeSegment.leadingAnchor, constant: -12),
            nextDiffButton.centerYAnchor.constraint(equalTo: toolbar.centerYAnchor),

            prevDiffButton.trailingAnchor.constraint(equalTo: nextDiffButton.leadingAnchor, constant: -6),
            prevDiffButton.centerYAnchor.constraint(equalTo: toolbar.centerYAnchor),

            splitView.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 8),
            splitView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            splitView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            splitView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),

            rawPane.scroll.topAnchor.constraint(equalTo: splitView.topAnchor),
            rawPane.scroll.leadingAnchor.constraint(equalTo: splitView.leadingAnchor),
            rawPane.scroll.trailingAnchor.constraint(equalTo: splitView.trailingAnchor),
            rawPane.scroll.bottomAnchor.constraint(equalTo: splitView.bottomAnchor)
        ])

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let w = self.splitView.bounds.width
            if w > 200 { self.splitView.setPosition(floor(w / 2), ofDividerAt: 0) }
        }
    }

    private func makeTitledCodePane(header: NSTextField, tint: NSColor, scroll: NSScrollView) -> NSView {
        let container = NSView()
        let bar = NSView()
        bar.wantsLayer = true
        bar.layer?.backgroundColor = tint.cgColor
        bar.translatesAutoresizingMaskIntoConstraints = false

        header.font = .systemFont(ofSize: 11.5, weight: .semibold)
        header.textColor = .secondaryLabelColor
        header.lineBreakMode = .byTruncatingMiddle
        header.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(header)

        scroll.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(bar)
        container.addSubview(scroll)

        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: container.topAnchor),
            bar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: 24),

            header.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 10),
            header.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -10),
            header.centerYAnchor.constraint(equalTo: bar.centerYAnchor),

            scroll.topAnchor.constraint(equalTo: bar.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        return container
    }

    /// 双向同步左右两栏的纵向与横向滚动位置。
    private func bindSynchronizedScroll() {
        let leftClip = leftPane.scroll.contentView
        let rightClip = rightPane.scroll.contentView
        let nc = NotificationCenter.default

        observers.append(nc.addObserver(forName: NSView.boundsDidChangeNotification, object: leftClip, queue: .main) { [weak self] _ in
            self?.syncScroll(from: leftClip, to: rightClip, targetScroll: self?.rightPane.scroll)
        })
        observers.append(nc.addObserver(forName: NSView.boundsDidChangeNotification, object: rightClip, queue: .main) { [weak self] _ in
            self?.syncScroll(from: rightClip, to: leftClip, targetScroll: self?.leftPane.scroll)
        })
    }

    private func syncScroll(from source: NSClipView, to target: NSClipView, targetScroll: NSScrollView?) {
        guard !isSyncingScroll else { return }
        isSyncingScroll = true
        let origin = source.bounds.origin
        if target.bounds.origin != origin {
            target.scroll(to: origin)
            targetScroll?.reflectScrolledClipView(target)
        }
        isSyncingScroll = false
    }

    private func loadDocument(at index: Int) {
        guard documents.indices.contains(index) else { return }
        currentDocIndex = index
        currentHunkIndex = -1
        let doc = documents[index]

        leftHeader.stringValue = L("修改前：") + doc.leftTitle
        rightHeader.stringValue = L("修改后：") + doc.rightTitle
        let hunks = doc.hunkStartRows
        statsLabel.stringValue = "+\(doc.additions)  -\(doc.deletions)  ·  " + L("\(hunks.count) 处差异")
        prevDiffButton.isEnabled = !hunks.isEmpty
        nextDiffButton.isEnabled = !hunks.isEmpty

        let rendered = DiffTextRenderer.buildSideBySideAttributed(rows: doc.rows, conflictStyle: false)
        leftPane.textView.textStorage?.setAttributedString(rendered.left)
        rightPane.textView.textStorage?.setAttributedString(rendered.right)
        rawPane.textView.string = doc.rawPatch

        scrollBothToRow(hunks.first ?? 0)
        if !hunks.isEmpty { currentHunkIndex = 0 }
    }

    private func scrollBothToRow(_ rowIndex: Int) {
        let targetY = max(0, CGFloat(max(0, rowIndex - 3)) * 18.0)
        let origin = NSPoint(x: 0, y: targetY)
        isSyncingScroll = true
        leftPane.scroll.contentView.scroll(to: origin)
        leftPane.scroll.reflectScrolledClipView(leftPane.scroll.contentView)
        rightPane.scroll.contentView.scroll(to: origin)
        rightPane.scroll.reflectScrolledClipView(rightPane.scroll.contentView)
        isSyncingScroll = false
    }

    @objc private func fileChanged(_ sender: NSPopUpButton) {
        loadDocument(at: sender.indexOfSelectedItem)
    }

    @objc private func modeChanged(_ sender: NSSegmentedControl) {
        showingRawPatch = sender.selectedSegment == 1
        splitView.isHidden = showingRawPatch
        rawPane.scroll.isHidden = !showingRawPatch
        prevDiffButton.isHidden = showingRawPatch
        nextDiffButton.isHidden = showingRawPatch
    }

    @objc private func goNextHunk() {
        guard documents.indices.contains(currentDocIndex) else { return }
        let hunks = documents[currentDocIndex].hunkStartRows
        guard !hunks.isEmpty else { return }
        currentHunkIndex = (currentHunkIndex + 1) % hunks.count
        scrollBothToRow(hunks[currentHunkIndex])
    }

    @objc private func goPrevHunk() {
        guard documents.indices.contains(currentDocIndex) else { return }
        let hunks = documents[currentDocIndex].hunkStartRows
        guard !hunks.isEmpty else { return }
        currentHunkIndex = currentHunkIndex <= 0 ? (hunks.count - 1) : (currentHunkIndex - 1)
        scrollBothToRow(hunks[currentHunkIndex])
    }
}

// MARK: - VS Code 风格冲突合并解决器（支持 Git / SVN）

final class MergeConflictWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private let copy: WorkingCopy
    private var conflictedPaths: [String]
    private let onResolved: () -> Void

    private var currentPathIndex = 0
    private var conflictDoc = ConflictDocument(segments: [], hunks: [])
    private var hunkRowIndices: [Int] = []
    private var isSyncingScroll = false
    private var observers: [NSObjectProtocol] = []

    private let filePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let statusBadge = NSTextField(labelWithString: "")
    private let acceptAllCurrentBtn = NSButton(title: L("全部采用当前"), target: nil, action: nil)
    private let acceptAllIncomingBtn = NSButton(title: L("全部采用传入"), target: nil, action: nil)
    private let acceptAllBothBtn = NSButton(title: L("全部保留双方"), target: nil, action: nil)
    private let abortMergeBtn = NSButton(title: L("中止合并"), target: nil, action: nil)
    private let saveResolveBtn = NSButton(title: L("保存并标记已解决"), target: nil, action: nil)

    private let topCompareSplit = NSSplitView()
    private let currentHeader = NSTextField(labelWithString: L("当前更改 (Current / HEAD)"))
    private let incomingHeader = NSTextField(labelWithString: L("传入更改 (Incoming / Theirs)"))
    private let currentPane: (scroll: NSScrollView, textView: NSTextView)
    private let incomingPane: (scroll: NSScrollView, textView: NSTextView)

    private let hunkScroll = NSScrollView()
    private let hunkTable = NSTableView()

    private let resultHeader = NSTextField(labelWithString: L("合并结果（可直接编辑，保存后自动标记已解决）"))
    private let resultPane: (scroll: NSScrollView, textView: NSTextView)

    init(copy: WorkingCopy, conflictedPaths: [String], onResolved: @escaping () -> Void) {
        self.copy = copy
        self.conflictedPaths = conflictedPaths
        self.onResolved = onResolved
        self.currentPane = DiffTextRenderer.makeCodeScrollView(editable: false)
        self.incomingPane = DiffTextRenderer.makeCodeScrollView(editable: false)
        self.resultPane = DiffTextRenderer.makeCodeScrollView(editable: true)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = L("\(copy.kind.rawValue) 合并冲突解决器 · \(copy.root.lastPathComponent)")
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 900, height: 540)
        super.init(window: window)
        buildUI()
        bindSynchronizedScroll()
        loadFile(at: 0)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    private func buildUI() {
        guard let root = window?.contentView else { return }

        // 顶部操作栏
        let topBar = NSView()
        topBar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(topBar)

        filePopup.target = self
        filePopup.action = #selector(fileChanged(_:))
        refreshFilePopup()

        statusBadge.font = .systemFont(ofSize: 12, weight: .medium)
        statusBadge.textColor = .secondaryLabelColor

        acceptAllCurrentBtn.bezelStyle = .rounded
        acceptAllCurrentBtn.target = self
        acceptAllCurrentBtn.action = #selector(acceptAllCurrent)

        acceptAllIncomingBtn.bezelStyle = .rounded
        acceptAllIncomingBtn.target = self
        acceptAllIncomingBtn.action = #selector(acceptAllIncoming)

        acceptAllBothBtn.bezelStyle = .rounded
        acceptAllBothBtn.target = self
        acceptAllBothBtn.action = #selector(acceptAllBoth)

        abortMergeBtn.bezelStyle = .rounded
        abortMergeBtn.target = self
        abortMergeBtn.action = #selector(abortMerge)
        abortMergeBtn.isHidden = !copy.isGitMergeInProgress

        saveResolveBtn.bezelStyle = .rounded
        saveResolveBtn.keyEquivalent = "\r"
        saveResolveBtn.target = self
        saveResolveBtn.action = #selector(saveAndMarkResolved)

        for v in [filePopup, statusBadge, acceptAllCurrentBtn, acceptAllIncomingBtn,
                  acceptAllBothBtn, abortMergeBtn, saveResolveBtn] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            topBar.addSubview(v)
        }

        // 上半区：左右同步对比（当前 vs 传入）
        topCompareSplit.isVertical = true
        topCompareSplit.dividerStyle = .thin
        let leftBox = makeHeaderBox(label: currentHeader, bg: NSColor.systemGreen.withAlphaComponent(0.11),
                                    content: currentPane.scroll)
        let rightBox = makeHeaderBox(label: incomingHeader, bg: NSColor.systemBlue.withAlphaComponent(0.11),
                                     content: incomingPane.scroll)
        topCompareSplit.addArrangedSubview(leftBox)
        topCompareSplit.addArrangedSubview(rightBox)

        // 中间：VS Code 风格逐块冲突选择列表
        let hunkCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("hunk"))
        hunkCol.title = L("冲突块操作（点击任意行跳转对照，一键选择采用哪一方）")
        hunkCol.resizingMask = .autoresizingMask
        hunkTable.addTableColumn(hunkCol)
        hunkTable.rowHeight = 32
        hunkTable.usesAlternatingRowBackgroundColors = true
        hunkTable.dataSource = self
        hunkTable.delegate = self
        hunkTable.target = self
        hunkTable.action = #selector(hunkRowClicked)
        hunkScroll.documentView = hunkTable
        hunkScroll.hasVerticalScroller = true
        hunkScroll.borderType = .bezelBorder

        // 下半区：可编辑的最终合并结果
        let resultBox = makeHeaderBox(label: resultHeader, bg: NSColor.controlAccentColor.withAlphaComponent(0.08),
                                      content: resultPane.scroll)

        // 纵向三段 SplitView
        let mainSplit = NSSplitView()
        mainSplit.isVertical = false
        mainSplit.dividerStyle = .thin
        mainSplit.translatesAutoresizingMaskIntoConstraints = false
        mainSplit.addArrangedSubview(topCompareSplit)
        mainSplit.addArrangedSubview(hunkScroll)
        mainSplit.addArrangedSubview(resultBox)
        root.addSubview(mainSplit)

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            topBar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            topBar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            topBar.heightAnchor.constraint(equalToConstant: 32),

            filePopup.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            filePopup.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            filePopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 210),
            filePopup.widthAnchor.constraint(lessThanOrEqualToConstant: 320),

            statusBadge.leadingAnchor.constraint(equalTo: filePopup.trailingAnchor, constant: 10),
            statusBadge.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            saveResolveBtn.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            saveResolveBtn.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            abortMergeBtn.trailingAnchor.constraint(equalTo: saveResolveBtn.leadingAnchor, constant: -8),
            abortMergeBtn.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            acceptAllBothBtn.trailingAnchor.constraint(equalTo: (copy.isGitMergeInProgress ? abortMergeBtn.leadingAnchor : saveResolveBtn.leadingAnchor), constant: -12),
            acceptAllBothBtn.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            acceptAllIncomingBtn.trailingAnchor.constraint(equalTo: acceptAllBothBtn.leadingAnchor, constant: -6),
            acceptAllIncomingBtn.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            acceptAllCurrentBtn.trailingAnchor.constraint(equalTo: acceptAllIncomingBtn.leadingAnchor, constant: -6),
            acceptAllCurrentBtn.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            mainSplit.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 8),
            mainSplit.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            mainSplit.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            mainSplit.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12)
        ])

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let h = mainSplit.bounds.height
            if h > 300 {
                mainSplit.setPosition(floor(h * 0.42), ofDividerAt: 0)
                mainSplit.setPosition(floor(h * 0.62), ofDividerAt: 1)
            }
            let w = self.topCompareSplit.bounds.width
            if w > 200 { self.topCompareSplit.setPosition(floor(w / 2), ofDividerAt: 0) }
        }
    }

    private func makeHeaderBox(label: NSTextField, bg: NSColor, content: NSView) -> NSView {
        let box = NSView()
        let bar = NSView()
        bar.wantsLayer = true
        bar.layer?.backgroundColor = bg.cgColor
        bar.translatesAutoresizingMaskIntoConstraints = false

        label.font = .systemFont(ofSize: 11.5, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(label)

        content.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(bar)
        box.addSubview(content)

        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: box.topAnchor),
            bar.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: 24),

            label.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -10),
            label.centerYAnchor.constraint(equalTo: bar.centerYAnchor),

            content.topAnchor.constraint(equalTo: bar.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: box.bottomAnchor)
        ])
        return box
    }

    private func bindSynchronizedScroll() {
        let leftClip = currentPane.scroll.contentView
        let rightClip = incomingPane.scroll.contentView
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSView.boundsDidChangeNotification, object: leftClip, queue: .main) { [weak self] _ in
            self?.syncScroll(from: leftClip, to: rightClip, targetScroll: self?.incomingPane.scroll)
        })
        observers.append(nc.addObserver(forName: NSView.boundsDidChangeNotification, object: rightClip, queue: .main) { [weak self] _ in
            self?.syncScroll(from: rightClip, to: leftClip, targetScroll: self?.currentPane.scroll)
        })
    }

    private func syncScroll(from source: NSClipView, to target: NSClipView, targetScroll: NSScrollView?) {
        guard !isSyncingScroll else { return }
        isSyncingScroll = true
        let origin = source.bounds.origin
        if target.bounds.origin != origin {
            target.scroll(to: origin)
            targetScroll?.reflectScrolledClipView(target)
        }
        isSyncingScroll = false
    }

    private func refreshFilePopup() {
        filePopup.removeAllItems()
        for path in conflictedPaths { filePopup.addItem(withTitle: path) }
        if conflictedPaths.indices.contains(currentPathIndex) {
            filePopup.selectItem(at: currentPathIndex)
        }
    }

    private func loadFile(at index: Int) {
        guard conflictedPaths.indices.contains(index) else {
            statusBadge.stringValue = L("所有冲突已解决")
            saveResolveBtn.isEnabled = false
            return
        }
        currentPathIndex = index
        let relPath = conflictedPaths[index]
        let fileURL = copy.root.appendingPathComponent(relPath)
        let content = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
        conflictDoc = ConflictDocument.parse(content)

        let rows = conflictDoc.alignedComparisonRows()
        hunkRowIndices = rows.enumerated().compactMap { $0.element.kind == .info ? $0.offset : nil }
        let rendered = DiffTextRenderer.buildSideBySideAttributed(rows: rows, conflictStyle: true)
        currentPane.textView.textStorage?.setAttributedString(rendered.left)
        incomingPane.textView.textStorage?.setAttributedString(rendered.right)

        if let firstHunk = conflictDoc.hunks.first {
            currentHeader.stringValue = L("当前更改：\(firstHunk.currentLabel)")
            incomingHeader.stringValue = L("传入更改：\(firstHunk.incomingLabel)")
        } else {
            currentHeader.stringValue = L("当前更改 (Current)")
            incomingHeader.stringValue = L("传入更改 (Incoming)")
        }

        hunkTable.reloadData()
        syncResultFromDocument()
        if let firstRow = hunkRowIndices.first { scrollTopPanes(toRow: firstRow) }
    }

    private func syncResultFromDocument() {
        resultPane.textView.string = conflictDoc.renderResult()
        let total = conflictDoc.hunks.count
        let remaining = conflictDoc.unresolvedCount
        if total == 0 {
            statusBadge.stringValue = L("无文本冲突标记（可直接保存并标记已解决）")
        } else if remaining == 0 {
            statusBadge.stringValue = L("全部 \(total) 处冲突已选定，可保存并标记已解决")
        } else {
            statusBadge.stringValue = L("剩余 \(remaining) / \(total) 处冲突待选择")
        }
        hunkTable.reloadData()
    }

    private func scrollTopPanes(toRow row: Int) {
        let origin = NSPoint(x: 0, y: max(0, CGFloat(max(0, row - 2)) * 18.0))
        isSyncingScroll = true
        currentPane.scroll.contentView.scroll(to: origin)
        currentPane.scroll.reflectScrolledClipView(currentPane.scroll.contentView)
        incomingPane.scroll.contentView.scroll(to: origin)
        incomingPane.scroll.reflectScrolledClipView(incomingPane.scroll.contentView)
        isSyncingScroll = false
    }

    @objc private func fileChanged(_ sender: NSPopUpButton) {
        loadFile(at: sender.indexOfSelectedItem)
    }

    @objc private func acceptAllCurrent() {
        for i in conflictDoc.hunks.indices { conflictDoc.hunks[i].resolution = .acceptCurrent }
        syncResultFromDocument()
    }

    @objc private func acceptAllIncoming() {
        for i in conflictDoc.hunks.indices { conflictDoc.hunks[i].resolution = .acceptIncoming }
        syncResultFromDocument()
    }

    @objc private func acceptAllBoth() {
        for i in conflictDoc.hunks.indices { conflictDoc.hunks[i].resolution = .acceptBothCurrentFirst }
        syncResultFromDocument()
    }

    @objc private func abortMerge() {
        guard copy.isGitMergeInProgress else { return }
        guard Dialog.confirm(title: L("中止合并"), message: L("确定要中止当前 Git 合并并恢复到合并前状态吗？"),
                             confirmTitle: L("中止合并"), window: window) else { return }
        VersionControlCommand.queue.async { [weak self] in
            guard let self else { return }
            let result = Result { try self.copy.abortGitMerge() }
            DispatchQueue.main.async {
                FileVersionStatusCache.shared.invalidate(around: self.copy.root)
                self.onResolved()
                switch result {
                case .success:
                    self.close()
                case .failure(let error):
                    Dialog.alert(title: L("中止合并失败"), message: error.localizedDescription, window: self.window)
                }
            }
        }
    }

    @objc private func saveAndMarkResolved() {
        guard conflictedPaths.indices.contains(currentPathIndex) else { return }
        let relPath = conflictedPaths[currentPathIndex]
        let finalText = resultPane.textView.string
        if ConflictDocument.containsConflictMarkers(finalText) {
            guard Dialog.confirm(
                title: L("仍存在未解决的冲突标记"),
                message: L("合并结果中仍包含 <<<<<<< / ======= / >>>>>>> 标记，确定要按当前内容保存吗？"),
                confirmTitle: L("仍然保存"),
                window: window
            ) else { return }
        }
        let fileURL = copy.root.appendingPathComponent(relPath)
        do {
            try finalText.write(to: fileURL, atomically: true, encoding: .utf8)
        } catch {
            Dialog.alert(title: L("保存失败"), message: error.localizedDescription, window: window)
            return
        }

        VersionControlCommand.queue.async { [weak self] in
            guard let self else { return }
            let result = Result { try self.copy.markResolved(relPath) }
            DispatchQueue.main.async {
                FileVersionStatusCache.shared.invalidate(around: self.copy.root)
                self.onResolved()
                switch result {
                case .success:
                    self.conflictedPaths.remove(at: self.currentPathIndex)
                    if self.conflictedPaths.isEmpty {
                        Dialog.alert(title: L("冲突已全部解决"),
                                     message: L("已保存合并结果并标记为已解决，可继续提交。"),
                                     window: self.window)
                        self.close()
                    } else {
                        self.currentPathIndex = min(self.currentPathIndex, self.conflictedPaths.count - 1)
                        self.refreshFilePopup()
                        self.loadFile(at: self.currentPathIndex)
                    }
                case .failure(let error):
                    Dialog.alert(title: L("标记已解决失败"), message: error.localizedDescription, window: self.window)
                }
            }
        }
    }

    // MARK: - 冲突块逐条选择表

    func numberOfRows(in tableView: NSTableView) -> Int { conflictDoc.hunks.count }

    @objc private func hunkRowClicked() {
        let row = hunkTable.selectedRow
        guard hunkRowIndices.indices.contains(row) else { return }
        scrollTopPanes(toRow: hunkRowIndices[row])
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard conflictDoc.hunks.indices.contains(row) else { return nil }
        let hunk = conflictDoc.hunks[row]
        let cell = NSView(frame: NSRect(x: 0, y: 0, width: tableColumn?.width ?? 900, height: 32))

        let statusText: String = {
            switch hunk.resolution {
            case .unresolved: return L("待选择")
            case .acceptCurrent: return L("✓ 已选当前")
            case .acceptIncoming: return L("✓ 已选传入")
            case .acceptBothCurrentFirst: return L("✓ 当前 + 传入")
            case .acceptBothIncomingFirst: return L("✓ 传入 + 当前")
            }
        }()

        let title = NSTextField(labelWithString: L("冲突 #\(row + 1)（第 \(hunk.startLine) 行）· \(statusText)"))
        title.font = .systemFont(ofSize: 12, weight: hunk.resolution == .unresolved ? .semibold : .regular)
        title.textColor = hunk.resolution == .unresolved ? .systemOrange : .systemGreen
        title.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(title)

        let seg = NSSegmentedControl(
            labels: [L("采用当前"), L("采用传入"), L("当前 + 传入"), L("传入 + 当前")],
            trackingMode: .selectOne,
            target: self,
            action: #selector(hunkChoiceChanged(_:))
        )
        seg.tag = row
        seg.controlSize = .small
        switch hunk.resolution {
        case .unresolved: seg.selectedSegment = -1
        case .acceptCurrent: seg.selectedSegment = 0
        case .acceptIncoming: seg.selectedSegment = 1
        case .acceptBothCurrentFirst: seg.selectedSegment = 2
        case .acceptBothIncomingFirst: seg.selectedSegment = 3
        }
        seg.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(seg)

        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            title.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            seg.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),
            seg.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    @objc private func hunkChoiceChanged(_ sender: NSSegmentedControl) {
        let row = sender.tag
        guard conflictDoc.hunks.indices.contains(row) else { return }
        switch sender.selectedSegment {
        case 0: conflictDoc.hunks[row].resolution = .acceptCurrent
        case 1: conflictDoc.hunks[row].resolution = .acceptIncoming
        case 2: conflictDoc.hunks[row].resolution = .acceptBothCurrentFirst
        case 3: conflictDoc.hunks[row].resolution = .acceptBothIncomingFirst
        default: conflictDoc.hunks[row].resolution = .unresolved
        }
        if hunkRowIndices.indices.contains(row) {
            scrollTopPanes(toRow: hunkRowIndices[row])
        }
        syncResultFromDocument()
    }
}
