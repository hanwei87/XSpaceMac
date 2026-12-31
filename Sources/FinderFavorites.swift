import Foundation

enum FinderFavorites {
    private static let queue = DispatchQueue(label: "xspace.finderFavorites", qos: .utility)
    private(set) static var lastRead: [QuickAccessItem]?

    /// 只读访达「收藏夹」，在后台解析书签，避免等待网络卷。
    static func refresh(_ completion: @escaping ([QuickAccessItem]?) -> Void) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let directory = support?.appendingPathComponent("com.apple.sharedfilelist", isDirectory: true)
        queue.async {
            let items = directory.flatMap(read)
            DispatchQueue.main.async {
                if let items { lastRead = items }
                completion(items)
            }
        }
    }

    static func read(from directory: URL) -> [QuickAccessItem]? {
        for suffix in ["sfl4", "sfl3", "sfl2", "sfl"] {
            let file = directory.appendingPathComponent("com.apple.LSSharedFileList.FavoriteItems." + suffix)
            guard let data = try? Data(contentsOf: file), data.count <= 2_000_000,
                  let decoded = try? NSKeyedUnarchiver.unarchivedObject(
                    ofClasses: [NSDictionary.self, NSArray.self, NSString.self, NSData.self, NSNumber.self, NSDate.self],
                    from: data
                  ),
                  let root = decoded as? [String: Any],
                  let entries = root["items"] as? [[String: Any]] else { continue }
            return entries.compactMap { entry in
                guard let bytes = (entry["Bookmark"] ?? entry["bookmark"]) as? Data else { return nil }
                var stale = false
                let options: URL.BookmarkResolutionOptions = [.withoutUI, .withoutMounting]
                guard let url = try? URL(resolvingBookmarkData: bytes, options: options, relativeTo: nil,
                                         bookmarkDataIsStale: &stale), url.isFileURL, url.path.hasPrefix("/") else { return nil }
                let title = (entry["Name"] ?? entry["name"]) as? String
                return QuickAccessItem(title: title ?? url.lastPathComponent, path: url.path,
                                       icon: url.hasDirectoryPath ? "folder" : "doc",
                                       isDirectory: url.hasDirectoryPath)
            }
        }
        return nil
    }
}
