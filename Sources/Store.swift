import Foundation
import AppKit
import Carbon.HIToolbox

/// 可录制的快捷键（按键码 + 修饰键），用于截图等功能
struct KeyShortcut: Codable, Equatable {
    var keyCode: UInt16
    var modifiers: UInt
    var keyTitle: String

    static let defaultScreenshot = KeyShortcut(
        keyCode: 1, // 美式键盘 S
        modifiers: NSEvent.ModifierFlags.command.union(.shift).rawValue,
        keyTitle: "S"
    )

    /// 撤销默认 ⌘Z
    static let defaultUndo = KeyShortcut(
        keyCode: 6, // 美式键盘 Z
        modifiers: NSEvent.ModifierFlags.command.rawValue,
        keyTitle: "Z"
    )

    /// 当前窗口全选默认 ⌘A
    static let defaultWindowToggle = KeyShortcut(
        keyCode: UInt16(kVK_ANSI_E), modifiers: NSEvent.ModifierFlags.command.rawValue, keyTitle: "E"
    )

    static let defaultRevealClipboard = KeyShortcut(
        keyCode: UInt16(kVK_ANSI_O),
        modifiers: NSEvent.ModifierFlags([.option, .command]).rawValue,
        keyTitle: "O"
    )

    static let defaultSelectAll = KeyShortcut(
        keyCode: 0, // 美式键盘 A
        modifiers: NSEvent.ModifierFlags.command.rawValue,
        keyTitle: "A"
    )

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    var carbonModifiers: UInt32 {
        var value: UInt32 = 0
        if flags.contains(.command) { value |= UInt32(cmdKey) }
        if flags.contains(.shift) { value |= UInt32(shiftKey) }
        if flags.contains(.option) { value |= UInt32(optionKey) }
        if flags.contains(.control) { value |= UInt32(controlKey) }
        return value
    }

    /// 菜单里可用的 keyEquivalent（单字符按键；功能键交给键盘监听处理）
    var menuKey: String { keyTitle.count == 1 ? keyTitle.lowercased() : "" }

    func conflicts(with other: KeyShortcut) -> Bool {
        keyCode == other.keyCode && modifiers == other.modifiers
    }

    var displayString: String {
        var parts: [String] = []
        let flags = self.flags
        if flags.contains(.control) { parts.append("⌃") }
        if flags.contains(.option) { parts.append("⌥") }
        if flags.contains(.shift) { parts.append("⇧") }
        if flags.contains(.command) { parts.append("⌘") }
        parts.append(keyTitle)
        return parts.joined()
    }
}

/// 「快速访问」里的一项：可排序、可增删，随设置持久化
struct QuickAccessItem: Codable, Equatable {
    var title: String
    var path: String
    var icon: String

    var isDirectory: Bool? = nil

    var url: URL { URL(fileURLWithPath: path, isDirectory: isDirectory ?? true) }
    var displayTitle: String {
        let last = url.lastPathComponent
        if title.isEmpty || title == last {
            return Self.localizedDisplayName(for: url)
        }
        return L(title)
    }

    /// 统一的本地化显示名称（与访达及路径栏保持完全一致：废纸篓、下载、桌面、应用程序、本地化 .app 等）。
    static func localizedDisplayName(for url: URL) -> String {
        let path = url.standardizedFileURL.path
        if path == "/" {
            let rootName = FileManager.default.displayName(atPath: "/")
            return rootName.isEmpty ? "/" : rootName
        }
        if let systemName = localizedSystemFolderName(for: path) {
            return systemName
        }
        if !NASManager.shared.isNetworkPath(path) {
            let localized = FileManager.default.displayName(atPath: path)
            if !localized.isEmpty { return localized }
        }
        let last = url.lastPathComponent
        return last.isEmpty ? path : last
    }

    private static let localizedSystemFolders: [String: String] = {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        func dir(_ kind: FileManager.SearchPathDirectory, _ fallback: String) -> String {
            AppSettings.bookmarkPath(fm.urls(for: kind, in: .userDomainMask).first?.path
                                     ?? home.appendingPathComponent(fallback).path)
        }
        return [
            AppSettings.bookmarkPath("/Applications"): "应用程序",
            AppSettings.bookmarkPath("/System/Applications"): "应用程序",
            dir(.desktopDirectory, "Desktop"): "桌面",
            dir(.downloadsDirectory, "Downloads"): "下载",
            dir(.documentDirectory, "Documents"): "文稿",
            dir(.moviesDirectory, "Movies"): "影片",
            dir(.musicDirectory, "Music"): "音乐",
            dir(.picturesDirectory, "Pictures"): "图片",
            AppSettings.bookmarkPath(home.appendingPathComponent(".Trash", isDirectory: true).path): "废纸篓",
            AppSettings.bookmarkPath(home.appendingPathComponent("Public", isDirectory: true).path): "公共",
            AppSettings.bookmarkPath(home.appendingPathComponent("Library", isDirectory: true).path): "资源库",
            AppSettings.bookmarkPath(home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true).path): "iCloud 云盘",
            AppSettings.bookmarkPath("/Users"): "用户",
            AppSettings.bookmarkPath("/Library"): "资源库",
            AppSettings.bookmarkPath("/System"): "系统"
        ]
    }()

    private static func localizedSystemFolderName(for path: String) -> String? {
        guard let zh = localizedSystemFolders[AppSettings.bookmarkPath(path)] else { return nil }
        return L(zh)
    }
}

/// 侧边栏容量条文字显示的内容：剩余可用空间或已使用空间
enum SidebarCapacityMode: String {
    case available
    case used
}

/// “修饰键 + 滚轮调整图标大小”中可使用的修饰键
enum IconResizeModifier: String, CaseIterable {
    case control
    case option
    case shift
    case command
    case function

    var title: String {
        switch self {
        case .control: return "Control (⌃)"
        case .option: return "Option (⌥)"
        case .shift: return "Shift (⇧)"
        case .command: return "Command (⌘)"
        case .function: return "Fn"
        }
    }

    var flags: NSEvent.ModifierFlags {
        switch self {
        case .control: return .control
        case .option: return .option
        case .shift: return .shift
        case .command: return .command
        case .function: return .function
        }
    }

    var index: Int { IconResizeModifier.allCases.firstIndex(of: self) ?? 0 }

    static func at(_ index: Int) -> IconResizeModifier {
        allCases.indices.contains(index) ? allCases[index] : .control
    }
}

/// 右键菜单中可自定义的菜单项；声明顺序即偏好设置右侧「可用功能」列表的展示顺序。
/// 「恢复默认」使用的顺序见 AppSettings.defaultContextMenuItems。
enum ContextMenuItemID: String, CaseIterable {
    // 默认菜单顺序，与用户截图一致：
    // 打开组 → 重命名/剪切/复制/粘贴 → 移到废纸篓/直接删除 → 显示简介 →（空白处）新建文件夹/刷新
    case open
    case openAlways
    case openInTerminal
    case separatorAfterOpen
    case rename
    case cut
    case copy
    case paste
    // 以下两个分隔符沿用旧的 rawValue，分别位于「粘贴」之后和「直接删除」之后
    case separatorAfterHash
    case trash
    case deletePermanently
    case separatorAfterRename
    case showInfo
    // 以下只在空白处右键出现
    case newFolder
    case newFile
    case refresh
    /// 排序子菜单（按名称 / 修改日期 / 大小 / 类型 + 递增 / 递减）
    case sort
    // 默认不在菜单里，可在偏好设置中自行添加（保留旧值以兼容已存设置）
    case openInOtherPane
    case openInNewWindow
    case computeHash
    case separatorAfterPaste
    case separatorBeforeRefresh
    case copyPath
    case revealInFinder
    /// 7-Zip 子菜单（压缩包显示解压组，其余显示压缩组）
    case sevenZip
    case versionControl

    var title: String {
        switch self {
        case .open: return L("打开")
        case .openAlways: return L("始终以此方式打开")
        case .openInOtherPane: return L("在新窗格中打开")
        case .openInNewWindow: return L("新窗口打开")
        case .openInTerminal: return L("在终端打开")
        case .separatorAfterOpen, .separatorAfterHash, .separatorAfterRename,
             .separatorAfterPaste, .separatorBeforeRefresh: return L("—— 分割线 ——")
        case .newFolder: return L("新建文件夹")
        case .newFile: return L("新建文件")
        case .deletePermanently: return L("直接删除")
        case .computeHash: return L("计算哈希值")
        case .rename: return L("重命名")
        case .cut: return L("剪切")
        case .copy: return L("复制")
        case .paste: return L("粘贴到此处")
        case .trash: return L("移到废纸篓")
        case .copyPath: return L("拷贝路径")
        case .revealInFinder: return L("在访达中显示")
        case .showInfo: return L("显示简介")
        case .refresh: return L("刷新")
        case .sort: return L("排序方式")
        case .sevenZip: return "7-Zip"
        case .versionControl: return L("版本控制")
        }
    }

    var isSeparator: Bool { title.hasPrefix("——") }
}

/// 应用外观模式：跟随系统 / 浅色 / 深色
enum AppAppearanceMode: String, CaseIterable, Codable {
    case system
    case light
    case dark

    var title: String {
        switch self {
        case .system: return L("跟随系统")
        case .light: return L("浅色")
        case .dark: return L("深色")
        }
    }

    var symbolName: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    var next: AppAppearanceMode {
        switch self {
        case .system: return .light
        case .light: return .dark
        case .dark: return .system
        }
    }
}

/// 主窗口的窗格布局（1~4 个窗格，完整覆盖 QSpace Pro 常用多窗格布局）
enum PaneLayout: String, CaseIterable, Codable {
    case single          // 单窗格
    case twoColumns      // 左右双栏
    case twoRows         // 上下双栏
    case threeColumns    // 三列并排
    case threeLeftOne    // 左一右二
    case threeLeftTwo    // 左二右一
    case threeTopOne     // 上一下二
    case threeBottomOne  // 上二下一
    case four            // 四宫格

    /// 最多支持的窗格数
    static let maxPanes = 4

    var paneCount: Int {
        switch self {
        case .single: return 1
        case .twoRows, .twoColumns: return 2
        case .threeColumns, .threeLeftOne, .threeLeftTwo, .threeTopOne, .threeBottomOne: return 3
        case .four: return 4
        }
    }

    var title: String {
        switch self {
        case .single: return L("单窗格")
        case .twoColumns: return L("左右双栏")
        case .twoRows: return L("上下双栏")
        case .threeColumns: return L("三列并排")
        case .threeLeftOne: return L("左一右二")
        case .threeLeftTwo: return L("左二右一")
        case .threeTopOne: return L("上一下二")
        case .threeBottomOne: return L("上二下一")
        case .four: return L("四宫格")
        }
    }

    var index: Int { PaneLayout.allCases.firstIndex(of: self) ?? 0 }

    static func at(_ index: Int) -> PaneLayout {
        allCases.indices.contains(index) ? allCases[index] : .twoColumns
    }
}

enum WallpaperFillMode: String, CaseIterable {
    case stretch
    case tile
    case center
    case fill

    var title: String {
        switch self {
        case .stretch: return L("拉伸")
        case .tile: return L("平铺")
        case .center: return L("居中")
        case .fill: return L("填充")
        }
    }

    static func mode(at index: Int) -> WallpaperFillMode {
        let modes = WallpaperFillMode.allCases
        guard modes.indices.contains(index) else { return .stretch }
        return modes[index]
    }

    var index: Int { WallpaperFillMode.allCases.firstIndex(of: self) ?? 0 }
}

enum AppSettings {
    private static let defaults = UserDefaults.standard
    private static let paneKey = "qspacelite.panes"
    private static let defaultPathsKey = "qspacelite.defaultPaths"
    private static let bookmarksKey = "qspacelite.bookmarks"
    private static let quickAccessKey = "qspacelite.quickAccess"
    private static let finderFavoritesImportedKey = "xspace.finderFavoritesImported"
    private static let bookmarksUnifiedKey = "xspace.bookmarksUnified"
    private static let legacyCustomPathsKey = "qspacelite.customPaths"   // 旧版只存自定义路径，仅用于迁移
    private static let hiddenKey = "qspacelite.showHiddenFiles"
    private static let hideKnownExtensionsKey = "qspacelite.hideKnownExtensions"
    private static let sidebarKey = "qspacelite.sidebarVisible"
    private static let sidebarCapacityModeKey = "qspacelite.sidebarCapacityMode"
    private static let languageKey = "qspacelite.language"
    private static let confirmTrashKey = "qspacelite.confirmTrash"
    private static let confirmDeleteKey = "qspacelite.confirmDelete"
    private static let modesKey = "qspacelite.viewModes"
    private static let sortsKey = "qspacelite.sortKeys"
    private static let iconSizesKey = "qspacelite.iconSizes"
    private static let textSizesKey = "qspacelite.textSizes"
    private static let fileSpacingKey = "qspacelite.fileSpacing"
    private static let iconResizeModifierKey = "qspacelite.iconResizeModifier"
    private static let screenshotShortcutKey = "qspacelite.screenshotShortcut"
    private static let windowShortcutKey = "xspace.windowToggleShortcut"
    private static let revealClipboardShortcutKey = "xspace.revealClipboardShortcut"
    private static let terminalApplicationPathKey = "xspace.terminalApplicationPath"
    private static let undoShortcutKey = "qspacelite.undoShortcut"
    private static let selectAllShortcutKey = "qspacelite.selectAllShortcut"
    private static let undoLimitKey = "qspacelite.undoLimit"
    private static let screenshotDirectoryKey = "qspacelite.screenshotDirectory"
    private static let globalWallpaperKey = "qspacelite.globalWallpaper"
    private static let globalWallpaperDisabledKey = "qspacelite.globalWallpaperDisabled"
    private static let globalBlurKey = "qspacelite.globalBlur"
    private static let paneWallpapersKey = "qspacelite.paneWallpapers"
    private static let paneBlursKey = "qspacelite.paneBlurs"
    private static let globalWallpaperModeKey = "qspacelite.globalWallpaperMode"
    private static let paneWallpaperModesKey = "qspacelite.paneWallpaperModes"
    private static let contextMenuItemsKey = "qspacelite.contextMenuItems"
    private static let paneLayoutKey = "qspacelite.paneLayout"
    private static let contextMenuMigratedKey = "qspacelite.contextMenuMigratedNewWindow"
    private static let contextMenuMigratedSevenZipKey = "qspacelite.contextMenuMigratedSevenZip"
    private static let contextMenuMigratedSortKey = "qspacelite.contextMenuMigratedSort"
    private static let contextMenuMigratedNewFileKey = "qspacelite.contextMenuMigratedNewFile"
    private static let contextMenuMigratedVCSKey = "xspace.contextMenuMigratedVersionControl"
    private static let contextMenuMigratedCopyPathKey = "xspace.contextMenuMigratedCopyPath"
    private static let sevenZipFormatKey = "qspacelite.sevenZipFormat"
    private static let sevenZipLevelKey = "qspacelite.sevenZipLevel"
    private static let mousecapeThemePathKey = "qspacelite.mousecapeThemePath"
    private static let mousecapeAutoApplyKey = "qspacelite.mousecapeAutoApply"
    private static let mousecapeVNCStaticKey = "qspacelite.mousecapeVNCStatic"
    private static let mousecapeDefaultAdoptedKey = "qspacelite.mousecapeDefaultAdopted"
    private static let mousecapeThemeChosenKey = "qspacelite.mousecapeThemeChosen"
    private static let fileIconOverridesKey = "qspacelite.fileIconOverrides"
    private static let customIconExtensionsKey = "qspacelite.customIconExtensions"
    private static let nasMountsKey = "qspacelite.nasMounts"
    private static let appearanceModeKey = "xspace.appearanceMode"
    private static let stashPinnedKey = "xspace.stashPinned"
    private static let stashPathsKey = "xspace.stashPaths"
    private static let activeWorkspaceIDKey = "xspace.activeWorkspaceID"

    /// 外观模式：默认跟随系统（支持浅色 / 深色 / 跟随系统）
    static var appearanceMode: AppAppearanceMode {
        get { AppAppearanceMode(rawValue: defaults.string(forKey: appearanceModeKey) ?? "") ?? .system }
        set { defaults.set(newValue.rawValue, forKey: appearanceModeKey) }
    }

    /// 暂存架是否固定在主窗口底部
    static var stashBarPinned: Bool {
        get { defaults.bool(forKey: stashPinnedKey) }
        set { defaults.set(newValue, forKey: stashPinnedKey) }
    }

    /// 暂存架中保存的文件路径列表
    static var stashPaths: [String] {
        get { defaults.stringArray(forKey: stashPathsKey) ?? [] }
        set { defaults.set(newValue, forKey: stashPathsKey) }
    }

    /// 当前激活的工作区 ID
    static var activeWorkspaceID: String? {
        get { defaults.string(forKey: activeWorkspaceIDKey) }
        set {
            if let newValue, !newValue.isEmpty {
                defaults.set(newValue, forKey: activeWorkspaceIDKey)
            } else {
                defaults.removeObject(forKey: activeWorkspaceIDKey)
            }
        }
    }

    static var defaultPaneURLs: [URL] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let documents = fm.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? home.appendingPathComponent("Documents")
        let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? home.appendingPathComponent("Downloads")
        // 窗格 1 文稿 / 窗格 2 根目录 / 窗格 3 下载 / 窗格 4 个人
        return [documents, URL(fileURLWithPath: "/"), downloads, home]
    }

    /// 按需要的窗格数量返回对应目录；未保存或目录已失效时回退到默认路径
    static func paneURLs(count: Int) -> [URL] {
        let fallback = defaultPaths()
        let saved = defaults.stringArray(forKey: paneKey) ?? []
        return (0..<max(0, count)).map { index in
            if let raw = saved[safe: index], !raw.isEmpty {
                let url = URL(fileURLWithPath: raw)
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                    return url
                }
            }
            return fallback[safe: index] ?? FileManager.default.homeDirectoryForCurrentUser
        }
    }

    /// 每个窗格用户设定的默认路径；未设置时回退到内置默认目录
    static func defaultPaths() -> [URL] {
        let base = defaultPaneURLs
        guard let strings = defaults.stringArray(forKey: defaultPathsKey) else { return base }
        return base.enumerated().map { index, fallback in
            guard let raw = strings[safe: index] else { return fallback }
            let url = URL(fileURLWithPath: raw)
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
                ? url
                : fallback
        }
    }

    static func setDefaultPath(_ url: URL, for index: Int) {
        guard index >= 0, index < PaneLayout.maxPanes else { return }
        var paths = defaultPaths()
        paths[index] = url
        defaults.set(paths.map(\.path), forKey: defaultPathsKey)
    }

    /// 只更新前 N 个窗格，保留其余已保存路径，切换布局时不丢目录
    static func savePaneURLs(_ urls: [URL]) {
        var saved = defaults.stringArray(forKey: paneKey) ?? []
        while saved.count < urls.count { saved.append("") }
        for (index, url) in urls.enumerated() { saved[index] = url.path }
        defaults.set(saved, forKey: paneKey)
    }

    // MARK: - 书签

    static var defaultQuickAccessItems: [QuickAccessItem] {
        FinderFavorites.lastRead.map(uniqueBookmarks) ?? builtInQuickAccessItems
    }

    private static var builtInQuickAccessItems: [QuickAccessItem] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        func dir(_ kind: FileManager.SearchPathDirectory, _ fallback: String) -> String {
            fm.urls(for: kind, in: .userDomainMask).first?.path ?? home.appendingPathComponent(fallback).path
        }
        return [
            QuickAccessItem(title: "桌面", path: dir(.desktopDirectory, "Desktop"), icon: "rectangle.on.rectangle"),
            QuickAccessItem(title: "下载", path: dir(.downloadsDirectory, "Downloads"), icon: "arrow.down.circle"),
            QuickAccessItem(title: "文稿", path: dir(.documentDirectory, "Documents"), icon: "doc.text.fill"),
            QuickAccessItem(title: "影片", path: dir(.moviesDirectory, "Movies"), icon: "folder"),
            QuickAccessItem(title: "音乐", path: dir(.musicDirectory, "Music"), icon: "folder"),
            QuickAccessItem(title: "图片", path: dir(.picturesDirectory, "Pictures"), icon: "photo"),
            QuickAccessItem(title: "个人", path: home.path, icon: "house"),
            QuickAccessItem(title: "应用程序", path: "/Applications", icon: "app.dashed"),
            QuickAccessItem(title: "废纸篓", path: home.appendingPathComponent(".Trash", isDirectory: true).path, icon: "trash")
        ]
    }

    static func bookmarkPath(_ path: String) -> String {
        URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.path.precomposedStringWithCanonicalMapping
    }

    /// 侧边栏、菜单栏和设置共用同一份有序列表。
    static var quickAccessItems: [QuickAccessItem] {
        get {
            let saved = defaults.data(forKey: quickAccessKey).flatMap {
                try? JSONDecoder().decode([QuickAccessItem].self, from: $0)
            }
            if defaults.bool(forKey: bookmarksUnifiedKey) { return saved ?? defaultQuickAccessItems }

            var items = saved ?? builtInQuickAccessItems
            if saved != nil {
                // 旧设置未列出影片、音乐和废纸篓，但侧边栏曾固定显示这些目录。
                items.append(contentsOf: builtInQuickAccessItems.filter { ["影片", "音乐", "废纸篓"].contains($0.title) })
            }
            let customPaths = saved == nil ? defaults.stringArray(forKey: legacyCustomPathsKey) ?? [] : []
            let legacyBookmarks = defaults.stringArray(forKey: bookmarksKey) ?? []
            for path in customPaths + legacyBookmarks where path.hasPrefix("/") {
                let url = URL(fileURLWithPath: path, isDirectory: true)
                items.append(QuickAccessItem(title: url.lastPathComponent, path: path, icon: "folder"))
            }
            let merged = uniqueBookmarks(items)
            if let data = try? JSONEncoder().encode(merged) {
                defaults.set(data, forKey: quickAccessKey)
                defaults.set(true, forKey: bookmarksUnifiedKey)
            }
            return merged
        }
        set {
            guard let data = try? JSONEncoder().encode(uniqueBookmarks(newValue)) else { return }
            defaults.set(data, forKey: quickAccessKey)
            defaults.set(true, forKey: bookmarksUnifiedKey)
            NotificationCenter.default.post(name: .xspaceBookmarksChanged, object: nil)
        }
    }

    static func importFinderFavoritesOnFirstRead(_ favorites: [QuickAccessItem]) {
        guard !defaults.bool(forKey: finderFavoritesImportedKey) else { return }
        let existing = quickAccessItems
        let previousDefault = builtInQuickAccessItems.map { bookmarkPath($0.path) }
        let unchanged = existing.map { bookmarkPath($0.path) } == previousDefault
        defaults.set(true, forKey: finderFavoritesImportedKey)
        quickAccessItems = unchanged ? favorites : existing + favorites
    }

    static func mergeFinderFavorites(_ favorites: [QuickAccessItem]) {
        quickAccessItems += favorites
    }

    private static func uniqueBookmarks(_ items: [QuickAccessItem]) -> [QuickAccessItem] {
        var paths = Set<String>()
        return items.filter { $0.path.hasPrefix("/") && paths.insert(bookmarkPath($0.path)).inserted }
    }

    static func addBookmark(_ url: URL) {
        var items = quickAccessItems
        let path = bookmarkPath(url.path)
        guard !items.contains(where: { bookmarkPath($0.path) == path }) else { return }
        items.append(QuickAccessItem(title: url.lastPathComponent, path: url.path, icon: "folder"))
        quickAccessItems = items
    }

    static func removeQuickAccess(path: String) {
        let key = bookmarkPath(path)
        quickAccessItems = quickAccessItems.filter { bookmarkPath($0.path) != key }
    }

    static var terminalApplicationURL: URL? {
        get { defaults.string(forKey: terminalApplicationPathKey).map { URL(fileURLWithPath: $0, isDirectory: true) } }
        set { defaults.set(newValue?.path, forKey: terminalApplicationPathKey) }
    }

    static var windowShortcut: KeyShortcut? {
        get {
            if defaults.object(forKey: windowShortcutKey) as? Bool == false { return nil }
            if let data = defaults.data(forKey: windowShortcutKey),
               let shortcut = try? JSONDecoder().decode(KeyShortcut.self, from: data) {
                return shortcut
            }
            return .defaultWindowToggle
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: windowShortcutKey)
            } else {
                defaults.set(false, forKey: windowShortcutKey)
            }
        }
    }

    static var revealClipboardShortcut: KeyShortcut? {
        get {
            if defaults.object(forKey: revealClipboardShortcutKey) as? Bool == false { return nil }
            if let data = defaults.data(forKey: revealClipboardShortcutKey),
               let shortcut = try? JSONDecoder().decode(KeyShortcut.self, from: data) {
                return shortcut
            }
            return .defaultRevealClipboard
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: revealClipboardShortcutKey)
            } else {
                defaults.set(false, forKey: revealClipboardShortcutKey)
            }
        }
    }

    /// 已配置的 NAS 挂载点（不含密码，密码在 Keychain）
    static var nasMounts: [NASMount] {
        get {
            guard let data = defaults.data(forKey: nasMountsKey),
                  let items = try? JSONDecoder().decode([NASMount].self, from: data) else { return [] }
            return items
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: nasMountsKey)
            }
            NotificationCenter.default.post(name: .xspaceCustomPathsChanged, object: nil)
        }
    }

    static var showHiddenFiles: Bool {
        get { defaults.bool(forKey: hiddenKey) }
        set { defaults.set(newValue, forKey: hiddenKey) }
    }

    /// 隐藏文件后缀名：默认关闭（即工作区内文件默认显示完整后缀名），可在偏好设置「常规」中手动开关。
    static var hideKnownExtensions: Bool {
        get { defaults.object(forKey: hideKnownExtensionsKey) as? Bool ?? false }
        set { defaults.set(newValue, forKey: hideKnownExtensionsKey) }
    }

    static var sidebarVisible: Bool {
        get { defaults.object(forKey: sidebarKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: sidebarKey) }
    }

    /// 侧边栏容量条显示剩余可用空间还是已使用空间，默认可用
    static var sidebarCapacityMode: SidebarCapacityMode {
        get {
            SidebarCapacityMode(rawValue: defaults.string(forKey: sidebarCapacityModeKey) ?? "") ?? .available
        }
        set {
            defaults.set(newValue.rawValue, forKey: sidebarCapacityModeKey)
            NotificationCenter.default.post(name: .xspaceSidebarCapacityModeChanged, object: nil)
        }
    }

    /// 界面语言。默认中文，切换时会发通知让界面立即刷新。
    static var language: AppLanguage {
        get { AppLanguage(rawValue: defaults.string(forKey: languageKey) ?? "") ?? .chinese }
        set {
            defaults.set(newValue.rawValue, forKey: languageKey)
            NotificationCenter.default.post(name: .xspaceLanguageChanged, object: nil)
        }
    }

    /// 主窗口的窗格布局，默认保持原来的「三窗口（左一右二）」
    static var paneLayout: PaneLayout {
        get { PaneLayout(rawValue: defaults.string(forKey: paneLayoutKey) ?? "") ?? .threeLeftOne }
        set { defaults.set(newValue.rawValue, forKey: paneLayoutKey) }
    }

    /// 移到废纸篓前是否弹窗确认，默认关闭（右键直接移到废纸篓）
    static var confirmBeforeTrash: Bool {
        get { defaults.object(forKey: confirmTrashKey) as? Bool ?? false }
        set { defaults.set(newValue, forKey: confirmTrashKey) }
    }

    /// 永久删除前是否弹窗确认，默认开启（此操作不可恢复）
    static var confirmBeforeDelete: Bool {
        get { defaults.object(forKey: confirmDeleteKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: confirmDeleteKey) }
    }

    static func viewModes() -> [PaneViewMode] {
        let raw = defaults.stringArray(forKey: modesKey) ?? []
        return (0..<PaneLayout.maxPanes).map { index in
            if let value = raw[safe: index], let mode = PaneViewMode(rawValue: value) { return mode }
            return index == 2 ? .list : .icon
        }
    }

    static func saveViewModes(_ modes: [PaneViewMode]) {
        var saved = defaults.stringArray(forKey: modesKey) ?? []
        while saved.count < modes.count { saved.append("") }
        for (index, mode) in modes.enumerated() { saved[index] = mode.rawValue }
        defaults.set(saved, forKey: modesKey)
    }

    static func sortKeys() -> [PaneSortKey] {
        let raw = defaults.stringArray(forKey: sortsKey) ?? []
        return (0..<PaneLayout.maxPanes).map { index in
            PaneSortKey(rawValue: raw[safe: index] ?? "") ?? .name
        }
    }

    static func saveSortKeys(_ keys: [PaneSortKey]) {
        var saved = defaults.stringArray(forKey: sortsKey) ?? []
        while saved.count < keys.count { saved.append("") }
        for (index, key) in keys.enumerated() { saved[index] = key.rawValue }
        defaults.set(saved, forKey: sortsKey)
    }

    // MARK: - 外观：每个窗格的图标与文字大小

    /// 图标大小默认值（pt）：三个窗格统一 56pt
    static let defaultIconSize: CGFloat = 56

    static func iconSize(for index: Int) -> CGFloat {
        let values = defaults.array(forKey: iconSizesKey) as? [Double] ?? [defaultIconSize, defaultIconSize, defaultIconSize]
        return CGFloat(values[safe: index] ?? defaultIconSize)
    }

    static func setIconSize(_ size: CGFloat, for index: Int) {
        var values = (defaults.array(forKey: iconSizesKey) as? [Double] ?? [defaultIconSize, defaultIconSize, defaultIconSize])
        while values.count < PaneLayout.maxPanes { values.append(defaultIconSize) }
        guard values.indices.contains(index) else { return }
        values[index] = Double(size)
        defaults.set(values, forKey: iconSizesKey)
    }

    static func textSize(for index: Int) -> CGFloat {
        let values = defaults.array(forKey: textSizesKey) as? [Double] ?? [12, 12, 12]
        return CGFloat(values[safe: index] ?? 12)
    }

    static func setTextSize(_ size: CGFloat, for index: Int) {
        var values = (defaults.array(forKey: textSizesKey) as? [Double] ?? [12, 12, 12])
        while values.count < PaneLayout.maxPanes { values.append(12) }
        guard values.indices.contains(index) else { return }
        values[index] = Double(size)
        defaults.set(values, forKey: textSizesKey)
    }

    /// 图标视图里文件名实际使用的字号：图标变小后文字跟着小 1~2 号，
    /// 图标放大时不跟着放大（仍是设置里的字号），避免大字挤满格子。
    static func iconTextSize(for index: Int) -> CGFloat {
        let base = textSize(for: index)
        let icon = iconSize(for: index)
        let drop: CGFloat
        if icon < 48 {
            drop = 2          // 最小档图标：文字小两号
        } else if icon < defaultIconSize {
            drop = 1          // 比默认图标小一点：文字小一号
        } else {
            drop = 0
        }
        return max(9, base - drop)
    }

    /// 图标视图里“文件与文件之间”的间距（横向），默认 1.5pt（原 6pt 的四分之一）。
    /// 上下两行间距为横向的 1/3，默认 0.5pt（原 8pt 再减少四分之三）。
    static var fileSpacing: CGFloat {
        get {
            let value = defaults.object(forKey: fileSpacingKey) as? Double ?? 1.5
            return CGFloat(min(60, max(0, value)))
        }
        set { defaults.set(min(60, max(0, Double(newValue))), forKey: fileSpacingKey) }
    }

    /// 滚轮调整图标大小时使用的修饰键，默认为 Control
    static var iconResizeModifier: IconResizeModifier {
        get { IconResizeModifier(rawValue: defaults.string(forKey: iconResizeModifierKey) ?? "") ?? .control }
        set { defaults.set(newValue.rawValue, forKey: iconResizeModifierKey) }
    }

    /// 截图快捷键，默认 ⇧⌘S
    static var screenshotShortcut: KeyShortcut {
        get {
            guard let data = defaults.data(forKey: screenshotShortcutKey),
                  let shortcut = try? JSONDecoder().decode(KeyShortcut.self, from: data) else {
                return .defaultScreenshot
            }
            return shortcut
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: screenshotShortcutKey)
            }
            NotificationCenter.default.post(name: .xspaceShortcutChanged, object: nil)
        }
    }

    /// 撤销快捷键，默认 ⌘Z
    static var undoShortcut: KeyShortcut {
        get {
            guard let data = defaults.data(forKey: undoShortcutKey),
                  let shortcut = try? JSONDecoder().decode(KeyShortcut.self, from: data) else {
                return .defaultUndo
            }
            return shortcut
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: undoShortcutKey)
            }
            NotificationCenter.default.post(name: .xspaceUndoSettingsChanged, object: nil)
        }
    }

    /// 当前窗口全选快捷键，默认 ⌘A；仅在文件浏览器区域生效，文字编辑态交给系统
    static var selectAllShortcut: KeyShortcut {
        get {
            guard let data = defaults.data(forKey: selectAllShortcutKey),
                  let shortcut = try? JSONDecoder().decode(KeyShortcut.self, from: data) else {
                return .defaultSelectAll
            }
            return shortcut
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: selectAllShortcutKey)
            }
            NotificationCenter.default.post(name: .xspaceSelectAllShortcutChanged, object: nil)
        }
    }

    /// 撤销栈保留的最大步数，默认 5，范围 1~20
    static var undoLimit: Int {
        get {
            guard defaults.object(forKey: undoLimitKey) != nil else { return 5 }
            return min(20, max(1, defaults.integer(forKey: undoLimitKey)))
        }
        set {
            defaults.set(min(20, max(1, newValue)), forKey: undoLimitKey)
            NotificationCenter.default.post(name: .xspaceUndoSettingsChanged, object: nil)
        }
    }

    // MARK: - 截图保存目录

    /// 默认保存到「文稿」
    static var defaultScreenshotDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents", isDirectory: true)
    }

    /// 截图存放目录；未设置时使用「文稿」
    static var screenshotDirectory: URL {
        get {
            guard let path = defaults.string(forKey: screenshotDirectoryKey), !path.isEmpty else {
                return defaultScreenshotDirectory
            }
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        set {
            let standardized = newValue.standardizedFileURL
            if standardized.path == defaultScreenshotDirectory.standardizedFileURL.path {
                defaults.removeObject(forKey: screenshotDirectoryKey)
            } else {
                defaults.set(standardized.path, forKey: screenshotDirectoryKey)
            }
        }
    }

    static var isUsingDefaultScreenshotDirectory: Bool {
        (defaults.string(forKey: screenshotDirectoryKey) ?? "").isEmpty
    }

    // MARK: - 壁纸

    /// 内置默认壁纸（打包在 App 的 Resources 里），随软件一起分发
    static var bundledWallpaperPath: String? {
        Bundle.main.url(forResource: "default-wallpaper", withExtension: "jpg")?.path
    }

    /// 全局壁纸：默认关闭，保持原生 macOS 浅色/深色观感；用户手动选择图片后生效
    static var globalWallpaperPath: String? {
        get {
            if defaults.bool(forKey: globalWallpaperDisabledKey) { return nil }
            guard let path = defaults.string(forKey: globalWallpaperKey), !path.isEmpty else { return nil }
            return path
        }
        set {
            if let newValue, !newValue.isEmpty {
                defaults.set(newValue, forKey: globalWallpaperKey)
                defaults.set(false, forKey: globalWallpaperDisabledKey)
            } else {
                defaults.removeObject(forKey: globalWallpaperKey)
                defaults.set(true, forKey: globalWallpaperDisabledKey)
            }
        }
    }

    static var globalWallpaperBlur: Int {
        get { defaults.object(forKey: globalBlurKey) as? Int ?? 100 }
        set { defaults.set(newValue, forKey: globalBlurKey) }
    }

    static func paneWallpaperPath(for index: Int) -> String? {
        let values = defaults.stringArray(forKey: paneWallpapersKey) ?? ["", "", ""]
        let value = values[safe: index] ?? ""
        return value.isEmpty ? nil : value
    }

    static func setPaneWallpaperPath(_ path: String?, for index: Int) {
        var values = defaults.stringArray(forKey: paneWallpapersKey) ?? ["", "", ""]
        while values.count < PaneLayout.maxPanes { values.append("") }
        guard values.indices.contains(index) else { return }
        values[index] = path ?? ""
        defaults.set(values, forKey: paneWallpapersKey)
    }

    static func paneWallpaperBlur(for index: Int) -> Int {
        let values = defaults.array(forKey: paneBlursKey) as? [Int] ?? [20, 20, 20]
        return values[safe: index] ?? 20
    }

    static func setPaneWallpaperBlur(_ blur: Int, for index: Int) {
        var values = defaults.array(forKey: paneBlursKey) as? [Int] ?? [20, 20, 20]
        while values.count < PaneLayout.maxPanes { values.append(20) }
        guard values.indices.contains(index) else { return }
        values[index] = blur
        defaults.set(values, forKey: paneBlursKey)
    }

    // MARK: - 壁纸填充模式

    static var globalWallpaperMode: WallpaperFillMode {
        get { WallpaperFillMode(rawValue: defaults.string(forKey: globalWallpaperModeKey) ?? "") ?? .stretch }
        set { defaults.set(newValue.rawValue, forKey: globalWallpaperModeKey) }
    }

    static func paneWallpaperMode(for index: Int) -> WallpaperFillMode {
        let values = defaults.stringArray(forKey: paneWallpaperModesKey) ?? ["stretch", "stretch", "stretch"]
        return WallpaperFillMode(rawValue: values[safe: index] ?? "") ?? .stretch
    }

    static func setPaneWallpaperMode(_ mode: WallpaperFillMode, for index: Int) {
        var values = defaults.stringArray(forKey: paneWallpaperModesKey) ?? ["stretch", "stretch", "stretch"]
        while values.count < PaneLayout.maxPanes { values.append("stretch") }
        guard values.indices.contains(index) else { return }
        values[index] = mode.rawValue
        defaults.set(values, forKey: paneWallpaperModesKey)
    }

    // MARK: - 右键菜单自定义

    /// 默认右键菜单顺序（2026-11-25 按用户设置页截图调整）：
    /// 打开 / 始终以此方式打开 / 新窗口打开 / 分割线 /
    /// 重命名 / 剪切 / 复制 / 粘贴到此处 / 分割线 /
    /// 移到废纸篓 / 直接删除 / 在终端打开 / 7-Zip / 分割线 /
    /// 新建文件夹 / 显示简介 / 刷新 / 排序
    /// 未包含「在新窗格中打开 / 计算哈希值 / 在访达中显示」。
    /// 注意：分隔符只关心位置，rawValue 沿用旧值以兼容用户已保存的设置。
    static var defaultContextMenuItems: [ContextMenuItemID] {
        [.open, .openAlways, .openInNewWindow, .separatorAfterOpen,
         .rename, .cut, .copy, .copyPath, .paste, .separatorAfterHash,
         .trash, .deletePermanently, .openInTerminal, .sevenZip, .versionControl, .separatorAfterRename,
         .newFolder, .newFile, .showInfo, .refresh, .sort]
    }

    /// 当前启用的右键菜单项（含顺序）；未配置时使用默认项
    static var contextMenuItems: [ContextMenuItemID] {
        get {
            guard let raw = defaults.stringArray(forKey: contextMenuItemsKey) else {
                return defaultContextMenuItems
            }
            var items = raw.compactMap(ContextMenuItemID.init(rawValue:))
            guard !items.isEmpty else { return defaultContextMenuItems }
            // 一次性迁移：旧版本保存的菜单里没有「新窗口打开」，自动补到「打开」组之后
            if !defaults.bool(forKey: contextMenuMigratedKey) {
                if !items.contains(.openInNewWindow) {
                    let anchor = items.firstIndex(of: .openAlways) ?? items.firstIndex(of: .open)
                    items.insert(.openInNewWindow, at: (anchor.map { $0 + 1 }) ?? items.count)
                    defaults.set(items.map(\.rawValue), forKey: contextMenuItemsKey)
                }
                defaults.set(true, forKey: contextMenuMigratedKey)
            }
            // 一次性迁移：7-Zip 现在是可自定义的菜单项，老配置补到末尾（保持原先固定在末尾的效果）
            if !defaults.bool(forKey: contextMenuMigratedSevenZipKey) {
                if !items.contains(.sevenZip) {
                    items.append(.sevenZip)
                    defaults.set(items.map(\.rawValue), forKey: contextMenuItemsKey)
                }
                defaults.set(true, forKey: contextMenuMigratedSevenZipKey)
            }
            // 一次性迁移：排序子菜单默认开启，老配置补到末尾（可在右键菜单设置页移除）
            if !defaults.bool(forKey: contextMenuMigratedSortKey) {
                if !items.contains(.sort) {
                    items.append(.sort)
                    defaults.set(items.map(\.rawValue), forKey: contextMenuItemsKey)
                }
                defaults.set(true, forKey: contextMenuMigratedSortKey)
            }
            // 一次性迁移：新建文件子菜单默认开启，插在「新建文件夹」后面（老配置同步生效）
            if !defaults.bool(forKey: contextMenuMigratedNewFileKey) {
                if !items.contains(.newFile) {
                    if let anchor = items.firstIndex(of: .newFolder) {
                        items.insert(.newFile, at: anchor + 1)
                    } else {
                        items.append(.newFile)
                    }
                    defaults.set(items.map(\.rawValue), forKey: contextMenuItemsKey)
                }
                defaults.set(true, forKey: contextMenuMigratedNewFileKey)
            }
            if !defaults.bool(forKey: contextMenuMigratedCopyPathKey) {
                if !items.contains(.copyPath) {
                    let index = items.firstIndex(of: .copy).map { $0 + 1 } ?? items.count
                    items.insert(.copyPath, at: index)
                    defaults.set(items.map(\.rawValue), forKey: contextMenuItemsKey)
                }
                defaults.set(true, forKey: contextMenuMigratedCopyPathKey)
            }
            if !defaults.bool(forKey: contextMenuMigratedVCSKey) {
                if !items.contains(.versionControl) {
                    let anchor = items.firstIndex(of: .sevenZip).map { $0 + 1 } ?? items.count
                    items.insert(.versionControl, at: anchor)
                    defaults.set(items.map(\.rawValue), forKey: contextMenuItemsKey)
                }
                defaults.set(true, forKey: contextMenuMigratedVCSKey)
            }
            return items
        }
        set {
            defaults.set(newValue.map(\.rawValue), forKey: contextMenuItemsKey)
            defaults.set(true, forKey: contextMenuMigratedCopyPathKey)
            defaults.set(true, forKey: contextMenuMigratedVCSKey)
        }
    }

    static func resetContextMenuItems() {
        defaults.removeObject(forKey: contextMenuItemsKey)
    }

    // MARK: - 光标主题（Mousecape）设置

    /// 上次应用的 .cape 主题路径；移除主题或恢复系统默认时清空
    static var mousecapeThemePath: String? {
        get {
            let value = defaults.string(forKey: mousecapeThemePathKey) ?? ""
            return value.isEmpty ? nil : value
        }
        set {
            if let path = newValue, !path.isEmpty {
                defaults.set(path, forKey: mousecapeThemePathKey)
            } else {
                defaults.removeObject(forKey: mousecapeThemePathKey)
            }
        }
    }

    /// 首次启动是否已经套用过内置默认主题（Blau）。
    /// 每个安装只发生一次：写过这个标记后，后续启动只按用户自己的选择走。
    static var mousecapeDefaultAdopted: Bool {
        get { defaults.bool(forKey: mousecapeDefaultAdoptedKey) }
        set { defaults.set(newValue, forKey: mousecapeDefaultAdoptedKey) }
    }

    /// 用户是否自己做过选择（应用过某个主题 / 主动恢复系统默认 / 删掉了正在用的主题）。
    /// 为 true 时启动绝不会再用内置 Blau 覆盖用户的选择。
    static var mousecapeThemeChosen: Bool {
        get { defaults.bool(forKey: mousecapeThemeChosenKey) }
        set { defaults.set(newValue, forKey: mousecapeThemeChosenKey) }
    }

    /// 启动时自动重新应用上次主题（应对应用光标在重启/注销后失效）。
    /// 默认开启：应用主题即视为希望长期固定，用户不必再手动勾选。
    static var mousecapeAutoApply: Bool {
        get {
            guard defaults.object(forKey: mousecapeAutoApplyKey) != nil else { return true }
            return defaults.bool(forKey: mousecapeAutoApplyKey)
        }
        set { defaults.set(newValue, forKey: mousecapeAutoApplyKey) }
    }

    /// VNC / 远程桌面兼容：把所有光标压成单帧静态图（只取首帧）。
    static var mousecapeVNCStatic: Bool {
        get {
            guard defaults.object(forKey: mousecapeVNCStaticKey) != nil else { return false }
            return defaults.bool(forKey: mousecapeVNCStaticKey)
        }
        set { defaults.set(newValue, forKey: mousecapeVNCStaticKey) }
    }

    // MARK: - 7-ZIP 设置

    /// 默认压缩格式：7z / zip / tar
    static var sevenZipFormat: String {
        get {
            let value = defaults.string(forKey: sevenZipFormatKey)?.lowercased() ?? "7z"
            return ["7z", "zip", "tar"].contains(value) ? value : "7z"
        }
        set { defaults.set(newValue.lowercased(), forKey: sevenZipFormatKey) }
    }

    /// 默认压缩级别：0~9，默认 5（标准）
    static var sevenZipLevel: Int {
        get {
            guard defaults.object(forKey: sevenZipLevelKey) != nil else { return 5 }
            return min(9, max(0, defaults.integer(forKey: sevenZipLevelKey)))
        }
        set { defaults.set(min(9, max(0, newValue)), forKey: sevenZipLevelKey) }
    }

    // MARK: - 文件类型图标

    /// 扩展名 → 用户选择的图标文件路径
    static var fileIconOverrides: [String: String] {
        get { defaults.dictionary(forKey: fileIconOverridesKey) as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: fileIconOverridesKey) }
    }

    /// 自定义分类中的扩展名（保持用户添加顺序）
    static var customIconExtensions: [String] {
        get { defaults.stringArray(forKey: customIconExtensionsKey) ?? [] }
        set { defaults.set(newValue, forKey: customIconExtensionsKey) }
    }

    static func setFileIconOverride(_ ext: String, path: String?) {
        let key = ext.lowercased()
        var values = fileIconOverrides
        if let path {
            values[key] = path
        } else {
            values.removeValue(forKey: key)
        }
        fileIconOverrides = values
        NotificationCenter.default.post(name: .xspaceFileIconsChanged, object: nil)
    }

    static func addCustomIconExtension(_ ext: String) {
        let key = ext.lowercased()
        var values = customIconExtensions
        if !values.contains(key) { values.append(key) }
        customIconExtensions = values
    }

    static func removeCustomIconExtension(_ ext: String) {
        let key = ext.lowercased()
        customIconExtensions = customIconExtensions.filter { $0 != key }
        var overrides = fileIconOverrides
        overrides.removeValue(forKey: key)
        fileIconOverrides = overrides
        NotificationCenter.default.post(name: .xspaceFileIconsChanged, object: nil)
    }

    static func resetFileIcons() {
        defaults.removeObject(forKey: fileIconOverridesKey)
        defaults.removeObject(forKey: customIconExtensionsKey)
        NotificationCenter.default.post(name: .xspaceFileIconsChanged, object: nil)
    }

    // MARK: - 上次会话持久化（布局、窗格、全部标签页、分割比例与窗口位置）

    private static var lastSessionFileURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = support.appendingPathComponent("XSpace", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("last_session.json")
    }

    static var lastSession: LastSessionState? {
        get {
            guard let data = try? Data(contentsOf: lastSessionFileURL),
                  let state = try? JSONDecoder().decode(LastSessionState.self, from: data),
                  !state.panes.isEmpty else { return nil }
            return state
        }
        set {
            guard let newValue else {
                try? FileManager.default.removeItem(at: lastSessionFileURL)
                return
            }
            if let data = try? JSONEncoder().encode(newValue) {
                try? data.write(to: lastSessionFileURL, options: .atomic)
            }
        }
    }

    // MARK: - 访达风格设置（开启新窗口目录 / 颜色标签 / 边栏显示 / 高级）

    private static let newWindowTargetKey = "xspace.newWindowTarget"
    private static let newWindowCustomPathKey = "xspace.newWindowCustomPath"
    private static let finderTagsKey = "xspace.finderTags"
    private static let sidebarVisibilityKey = "xspace.sidebarVisibility"
    private static let collapsedSidebarSectionsKey = "xspace.collapsedSidebarSections"
    private static let warnExtensionKey = "xspace.warnBeforeChangingExtension"
    private static let warnTrashKey = "xspace.warnBeforeEmptyingTrash"
    private static let keepFoldersOnTopKey = "xspace.keepFoldersOnTop"
    private static let defaultSearchScopeKey = "xspace.defaultSearchScope"

    static var newWindowTarget: NewWindowTarget {
        get { NewWindowTarget(rawValue: defaults.string(forKey: newWindowTargetKey) ?? "") ?? .lastSession }
        set { defaults.set(newValue.rawValue, forKey: newWindowTargetKey) }
    }

    static var newWindowCustomPath: String {
        get { defaults.string(forKey: newWindowCustomPathKey) ?? "" }
        set { defaults.set(newValue, forKey: newWindowCustomPathKey) }
    }

    /// 返回新窗口默认打开的文件夹；为 `.lastSession` 时返回 nil（沿用上次会话）。
    static func resolvedNewWindowURL() -> URL? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        func existingDir(_ path: String) -> URL {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
            return home
        }
        switch newWindowTarget {
        case .lastSession: return nil
        case .desktop: return existingDir(home.appendingPathComponent("Desktop").path)
        case .downloads: return existingDir(home.appendingPathComponent("Downloads").path)
        case .documents: return existingDir(home.appendingPathComponent("Documents").path)
        case .home: return home
        case .applications: return existingDir("/Applications")
        case .iCloud:
            let icloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs").path
            return existingDir(icloud)
        case .custom:
            let path = newWindowCustomPath.trimmingCharacters(in: .whitespacesAndNewlines)
            return path.isEmpty ? home : existingDir(path)
        }
    }

    static var finderTags: [FinderTagItem] {
        get {
            guard let data = defaults.data(forKey: finderTagsKey),
                  let items = try? JSONDecoder().decode([FinderTagItem].self, from: data),
                  !items.isEmpty else {
                return FinderTagItem.defaultTags
            }
            return items
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: finderTagsKey)
            }
            NotificationCenter.default.post(name: .xspaceFinderTagsChanged, object: nil)
        }
    }

    static var sidebarVisibility: SidebarVisibility {
        get {
            guard let data = defaults.data(forKey: sidebarVisibilityKey),
                  let value = try? JSONDecoder().decode(SidebarVisibility.self, from: data) else {
                return SidebarVisibility()
            }
            return value
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: sidebarVisibilityKey)
            }
            NotificationCenter.default.post(name: .xspaceSidebarConfigChanged, object: nil)
        }
    }

    static var collapsedSidebarSections: Set<String> {
        get { Set(defaults.stringArray(forKey: collapsedSidebarSectionsKey) ?? []) }
        set { defaults.set(Array(newValue), forKey: collapsedSidebarSectionsKey) }
    }

    static var warnBeforeChangingExtension: Bool {
        get { defaults.object(forKey: warnExtensionKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: warnExtensionKey) }
    }

    static var warnBeforeEmptyingTrash: Bool {
        get { defaults.object(forKey: warnTrashKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: warnTrashKey) }
    }

    static var keepFoldersOnTop: Bool {
        get { defaults.object(forKey: keepFoldersOnTopKey) as? Bool ?? true }
        set {
            defaults.set(newValue, forKey: keepFoldersOnTopKey)
            NotificationCenter.default.post(name: .xspaceAdvancedSettingsChanged, object: nil)
        }
    }

    static var defaultSearchScope: SearchScope {
        get { SearchScope(rawValue: defaults.string(forKey: defaultSearchScopeKey) ?? "") ?? .currentFolder }
        set { defaults.set(newValue.rawValue, forKey: defaultSearchScopeKey) }
    }
}

enum NewWindowTarget: String, CaseIterable {
    case lastSession
    case desktop
    case downloads
    case documents
    case home
    case applications
    case iCloud
    case custom

    var title: String {
        switch self {
        case .lastSession: return L("恢复上次会话")
        case .desktop: return L("桌面")
        case .downloads: return L("下载")
        case .documents: return L("文稿")
        case .home: return FileManager.default.homeDirectoryForCurrentUser.lastPathComponent
        case .applications: return L("应用程序")
        case .iCloud: return L("iCloud 云盘")
        case .custom:
            let path = AppSettings.newWindowCustomPath
            if path.isEmpty { return L("其他…") }
            return L("其他：") + QuickAccessItem.localizedDisplayName(for: URL(fileURLWithPath: path))
        }
    }
}

struct SidebarVisibility: Codable, Equatable {
    var showRecents: Bool = true
    var showFavorites: Bool = true
    var showICloud: Bool = true
    var showHome: Bool = true
    var showLocalDisks: Bool = true
    var showExternalDisks: Bool = true
    var showServers: Bool = true
    var showTrash: Bool = true
    var showTags: Bool = true
}

enum SearchScope: String {
    case currentFolder
    case thisMac
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        index >= 0 && index < count ? self[index] : nil
    }
}

extension Notification.Name {
    static let xspaceAppearanceChanged = Notification.Name("xspace.appearanceChanged")
    static let xspaceCustomPathsChanged = Notification.Name("xspace.customPathsChanged")
    static let xspaceBookmarksChanged = Notification.Name("xspace.bookmarksChanged")
    static let xspaceSidebarCapacityModeChanged = Notification.Name("xspace.sidebarCapacityModeChanged")
    static let xspaceShortcutChanged = Notification.Name("xspace.shortcutChanged")
    static let xspaceScreenshotSaved = Notification.Name("xspace.screenshotSaved")
    static let xspaceLayoutChanged = Notification.Name("xspace.layoutChanged")
    static let xspaceUndoStackChanged = Notification.Name("xspace.undoStackChanged")
    static let xspaceUndoSettingsChanged = Notification.Name("xspace.undoSettingsChanged")
    static let xspaceSelectAllShortcutChanged = Notification.Name("xspace.selectAllShortcutChanged")
    static let xspaceFileIconsChanged = Notification.Name("xspace.fileIconsChanged")
    static let xspaceLanguageChanged = Notification.Name("xspace.languageChanged")
    static let xspaceStashChanged = Notification.Name("xspace.stashChanged")
    static let xspaceWorkspacesChanged = Notification.Name("xspace.workspacesChanged")
    static let xspaceAppearanceModeChanged = Notification.Name("xspace.appearanceModeChanged")
    static let xspaceOpenNASRequested = Notification.Name("xspace.openNASRequested")
    static let xspaceFinderTagsChanged = Notification.Name("xspace.finderTagsChanged")
    static let xspaceSidebarConfigChanged = Notification.Name("xspace.sidebarConfigChanged")
    static let xspaceAdvancedSettingsChanged = Notification.Name("xspace.advancedSettingsChanged")
}
