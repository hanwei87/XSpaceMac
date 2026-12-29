import AppKit

/// 统一管理浅色 / 深色 / 跟随系统外观，并提供随外观动态解析的语义配色。
enum AppearanceManager {
    static var mode: AppAppearanceMode {
        get { AppSettings.appearanceMode }
        set {
            AppSettings.appearanceMode = newValue
            apply(newValue)
            NotificationCenter.default.post(name: .xspaceAppearanceModeChanged, object: nil)
            NotificationCenter.default.post(name: .xspaceAppearanceChanged, object: nil)
        }
    }

    static func applyCurrent() {
        apply(AppSettings.appearanceMode)
    }

    static func apply(_ mode: AppAppearanceMode) {
        let appearance = mode.nsAppearance
        NSApp.appearance = appearance
        for window in NSApp.windows {
            window.appearance = appearance
        }
    }

    /// 供深浅色切换菜单/弹窗共用的菜单
    static func makeMenu(target: AnyObject? = nil, onSelect: ((AppAppearanceMode) -> Void)? = nil) -> NSMenu {
        let menu = NSMenu()
        for itemMode in AppAppearanceMode.allCases {
            let item = NSMenuItem(title: itemMode.title, action: #selector(AppearanceMenuProxy.selectMode(_:)), keyEquivalent: "")
            item.representedObject = AppearanceMenuAction(mode: itemMode, onSelect: onSelect)
            item.target = AppearanceMenuProxy.shared
            item.state = (mode == itemMode) ? .on : .off
            item.image = Symbol.image(itemMode.symbolName)
            menu.addItem(item)
        }
        return menu
    }
}

private final class AppearanceMenuAction: NSObject {
    let mode: AppAppearanceMode
    let onSelect: ((AppAppearanceMode) -> Void)?
    init(mode: AppAppearanceMode, onSelect: ((AppAppearanceMode) -> Void)?) {
        self.mode = mode
        self.onSelect = onSelect
    }
}

private final class AppearanceMenuProxy: NSObject {
    static let shared = AppearanceMenuProxy()
    @objc func selectMode(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? AppearanceMenuAction else { return }
        AppearanceManager.mode = payload.mode
        payload.onSelect?(payload.mode)
    }
}

/// 仿 QSpace Pro 的原生语义色板：自动适配浅色与深色模式，避免硬编码 RGB 导致深浅色错位。
enum QSpaceTheme {
    static func isDark(_ view: NSView?) -> Bool {
        let match = (view?.effectiveAppearance ?? NSApp.effectiveAppearance).bestMatch(from: [.darkAqua, .aqua])
        return match == .darkAqua
    }

    static func cgColor(_ color: NSColor, in view: NSView?) -> CGColor {
        var resolved = color.cgColor
        let appearance = view?.effectiveAppearance ?? NSApp.effectiveAppearance
        appearance.performAsCurrentDrawingAppearance {
            resolved = color.cgColor
        }
        return resolved
    }

    /// 窗格主内容背景
    static func paneBackground(in view: NSView?) -> NSColor {
        isDark(view)
            ? NSColor(calibratedWhite: 0.135, alpha: 1.0)
            : NSColor(calibratedWhite: 0.995, alpha: 1.0)
    }

    /// 窗格顶部标签栏底色（接近 QSpace Pro 柔和的浅灰/深灰铬条）
    static func tabBarBackground(activePane: Bool, in view: NSView?) -> NSColor {
        if isDark(view) {
            return activePane
                ? NSColor(calibratedWhite: 0.165, alpha: 1.0)
                : NSColor(calibratedWhite: 0.14, alpha: 1.0)
        } else {
            return activePane
                ? NSColor(calibratedWhite: 0.945, alpha: 1.0)
                : NSColor(calibratedWhite: 0.96, alpha: 1.0)
        }
    }

    /// 选中标签胶囊底色
    static func activeTabFill(activePane: Bool, in view: NSView?) -> NSColor {
        if isDark(view) {
            return activePane
                ? NSColor(calibratedWhite: 0.245, alpha: 1.0)
                : NSColor(calibratedWhite: 0.20, alpha: 1.0)
        } else {
            return activePane
                ? NSColor.white
                : NSColor(calibratedWhite: 0.985, alpha: 1.0)
        }
    }

    /// 悬停标签底色
    static func hoverTabFill(in view: NSView?) -> NSColor {
        isDark(view)
            ? NSColor(calibratedWhite: 1.0, alpha: 0.06)
            : NSColor(calibratedWhite: 0.0, alpha: 0.045)
    }

    /// 窗格路径/操作头栏底色
    static func paneHeaderBackground(activePane: Bool, in view: NSView?) -> NSColor {
        if isDark(view) {
            return activePane
                ? NSColor(calibratedWhite: 0.155, alpha: 1.0)
                : NSColor(calibratedWhite: 0.138, alpha: 1.0)
        } else {
            return activePane
                ? NSColor(calibratedWhite: 0.985, alpha: 1.0)
                : NSColor(calibratedWhite: 0.968, alpha: 1.0)
        }
    }

    /// 路径栏胶囊背景
    static func pathPillBackground(activePane: Bool, in view: NSView?) -> NSColor {
        if isDark(view) {
            return activePane
                ? NSColor(calibratedWhite: 0.205, alpha: 1.0)
                : NSColor(calibratedWhite: 0.175, alpha: 1.0)
        } else {
            return activePane
                ? NSColor(calibratedWhite: 0.935, alpha: 1.0)
                : NSColor(calibratedWhite: 0.945, alpha: 1.0)
        }
    }

    /// 状态栏底色
    static func statusBarBackground(in view: NSView?) -> NSColor {
        isDark(view)
            ? NSColor(calibratedWhite: 0.145, alpha: 1.0)
            : NSColor(calibratedWhite: 0.965, alpha: 1.0)
    }

    /// 柔和的 1pt 分割线
    static func hairlineColor(in view: NSView?) -> NSColor {
        isDark(view)
            ? NSColor(calibratedWhite: 1.0, alpha: 0.09)
            : NSColor(calibratedWhite: 0.0, alpha: 0.09)
    }

    /// 暂存架底条背景
    static func stashBarBackground(in view: NSView?) -> NSColor {
        isDark(view)
            ? NSColor(calibratedWhite: 0.16, alpha: 1.0)
            : NSColor(calibratedWhite: 0.955, alpha: 1.0)
    }

    /// 暂存架文件卡片底色
    static func stashChipBackground(in view: NSView?) -> NSColor {
        isDark(view)
            ? NSColor(calibratedWhite: 0.22, alpha: 1.0)
            : NSColor.white
    }
}
