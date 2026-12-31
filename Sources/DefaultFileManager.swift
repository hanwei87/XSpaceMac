import AppKit
import UniformTypeIdentifiers

enum DefaultFileManager {
    private static let finderID = "com.apple.finder"
    private static let viewerKey = "NSFileViewer" as CFString

    struct Change {
        let viewerApplied: Bool
        let folderApplied: Bool
        let diagnostics: [String]

        var title: String {
            if viewerApplied && folderApplied { return L("已设置默认文件管理器") }
            if viewerApplied || folderApplied { return L("已更新部分默认设置") }
            return L("无法完成默认文件管理器设置")
        }

        var summary: String {
            ([DefaultFileManager.statusText] + diagnostics).joined(separator: "\n")
        }
    }

    static var statusText: String {
        let viewer = configuredViewerID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
        let viewerName = viewer.map(appName) ?? L("访达")
        let folderName = NSWorkspace.shared.urlForApplication(toOpen: .folder).map(appName) ?? L("未知")
        return L("文件定位：\(viewerName) · 文件夹：\(folderName)")
    }

    static func setToXSpace(completion: @escaping (Change) -> Void) {
        set(Bundle.main.bundleURL, completion: completion)
    }

    static func setToFinder(completion: @escaping (Change) -> Void) {
        guard let finder = NSWorkspace.shared.urlForApplication(withBundleIdentifier: finderID) else {
            completion(Change(viewerApplied: false, folderApplied: false, diagnostics: [L("找不到访达应用。")]))
            return
        }
        set(finder, completion: completion)
    }

    static func set(_ application: URL, completion: @escaping (Change) -> Void) {
        guard let id = Bundle(url: application)?.bundleIdentifier else {
            completion(Change(viewerApplied: false, folderApplied: false, diagnostics: [L("找不到应用标识。")]))
            return
        }
        // 文件定位和文件夹关联由不同机制处理。系统拒绝关联时，仍可使用文件定位。
        let desiredViewer = id == finderID ? nil : id
        if configuredViewerID != desiredViewer {
            CFPreferencesSetValue(viewerKey, desiredViewer.map { $0 as CFString }, kCFPreferencesAnyApplication,
                                  kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            _ = CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        }
        let viewerApplied = configuredViewerID == desiredViewer
        let diagnostics = viewerApplied ? [] : [L("系统文件定位设置未能保存。")]

        if folderHandlerID == id {
            completion(Change(viewerApplied: viewerApplied, folderApplied: true, diagnostics: diagnostics))
            return
        }
        NSWorkspace.shared.setDefaultApplication(at: application, toOpen: .folder) { error in
            DispatchQueue.main.async {
                let folderApplied = folderHandlerID == id
                var messages = diagnostics
                if !folderApplied {
                    let message = L("macOS 未切换文件夹的默认打开方式。")
                    messages.append(error.map { message + " " + $0.localizedDescription } ?? message)
                }
                completion(Change(viewerApplied: viewerApplied, folderApplied: folderApplied, diagnostics: messages))
            }
        }
    }

    private static var configuredViewerID: String? {
        CFPreferencesCopyValue(viewerKey, kCFPreferencesAnyApplication,
                               kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String
    }

    private static var folderHandlerID: String? {
        NSWorkspace.shared.urlForApplication(toOpen: .folder).flatMap { Bundle(url: $0)?.bundleIdentifier }
    }

    private static func appName(_ url: URL) -> String {
        if Bundle(url: url)?.bundleIdentifier == finderID { return L("访达") }
        return (Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
    }
}
