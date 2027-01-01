import AppKit
import Foundation

/// 与 macOS 访达内部编号一一对应的标签颜色（_kMDItemUserTags 中的 0~7）。
enum FinderTagColor: Int, CaseIterable, Codable {
    case none = 0
    case gray = 1
    case green = 2
    case purple = 3
    case blue = 4
    case yellow = 5
    case red = 6
    case orange = 7

    /// 访达界面展示顺序：红、橙、黄、绿、蓝、紫、灰
    static let displayOrder: [FinderTagColor] = [.red, .orange, .yellow, .green, .blue, .purple, .gray]

    var nsColor: NSColor {
        switch self {
        case .none:   return .clear
        case .gray:   return NSColor(srgbRed: 0.56, green: 0.56, blue: 0.58, alpha: 1)
        case .green:  return NSColor(srgbRed: 0.20, green: 0.78, blue: 0.35, alpha: 1)
        case .purple: return NSColor(srgbRed: 0.69, green: 0.32, blue: 0.87, alpha: 1)
        case .blue:   return NSColor(srgbRed: 0.00, green: 0.48, blue: 1.00, alpha: 1)
        case .yellow: return NSColor(srgbRed: 1.00, green: 0.80, blue: 0.00, alpha: 1)
        case .red:    return NSColor(srgbRed: 1.00, green: 0.23, blue: 0.19, alpha: 1)
        case .orange: return NSColor(srgbRed: 1.00, green: 0.58, blue: 0.00, alpha: 1)
        }
    }

    var chineseName: String {
        switch self {
        case .none:   return "无"
        case .gray:   return "灰色"
        case .green:  return "绿色"
        case .purple: return "紫色"
        case .blue:   return "蓝色"
        case .yellow: return "黄色"
        case .red:    return "红色"
        case .orange: return "橙色"
        }
    }

    var englishName: String {
        switch self {
        case .none:   return "None"
        case .gray:   return "Gray"
        case .green:  return "Green"
        case .purple: return "Purple"
        case .blue:   return "Blue"
        case .yellow: return "Yellow"
        case .red:    return "Red"
        case .orange: return "Orange"
        }
    }

    var displayName: String { L(chineseName) }

    /// 兼容中文/英文访达默认标签名
    static func infer(from name: String) -> FinderTagColor {
        switch name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "红色", "red": return .red
        case "橙色", "orange": return .orange
        case "黄色", "yellow": return .yellow
        case "绿色", "green": return .green
        case "蓝色", "blue": return .blue
        case "紫色", "purple": return .purple
        case "灰色", "gray", "grey": return .gray
        default: return .none
        }
    }

    /// 渲染用于侧边栏和设置页的纯色圆点图标
    func dotImage(diameter: CGFloat = 12) -> NSImage {
        let size = NSSize(width: diameter, height: diameter)
        let image = NSImage(size: size)
        image.lockFocus()
        let rect = NSRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(ovalIn: rect)
        if self == .none {
            NSColor.tertiaryLabelColor.setStroke()
            path.lineWidth = 1.2
            path.stroke()
        } else {
            nsColor.setFill()
            path.fill()
            NSColor.black.withAlphaComponent(0.14).setStroke()
            path.lineWidth = 0.6
            path.stroke()
        }
        image.unlockFocus()
        image.isTemplate = false
        return image
    }
}

struct FinderTagItem: Codable, Equatable, Hashable {
    var name: String
    var colorIndex: Int
    var showInSidebar: Bool = true
    var isStandard: Bool = false

    var color: FinderTagColor {
        FinderTagColor(rawValue: colorIndex) ?? FinderTagColor.infer(from: name)
    }

    var displayName: String {
        isStandard ? color.displayName : name
    }

    /// 访达中同一标准色可能以中文或英文存储，匹配时兼容两种写法。
    func matches(_ otherName: String) -> Bool {
        if name.caseInsensitiveCompare(otherName) == .orderedSame { return true }
        if isStandard {
            return otherName.caseInsensitiveCompare(color.chineseName) == .orderedSame
                || otherName.caseInsensitiveCompare(color.englishName) == .orderedSame
        }
        return false
    }

    static var defaultTags: [FinderTagItem] {
        FinderTagColor.displayOrder.map {
            FinderTagItem(name: $0.chineseName, colorIndex: $0.rawValue, showInSidebar: true, isStandard: true)
        }
    }
}

/// 读写 macOS 访达原生颜色标签（com.apple.metadata:_kMDItemUserTags + URLResourceKey.tagNamesKey）。
enum FinderTags {
    private static let xattrName = "com.apple.metadata:_kMDItemUserTags"
    private static let queryQueue = DispatchQueue(label: "xspace.finderTagQuery", qos: .userInitiated)
    private static let tintedFolderCache = NSCache<NSNumber, NSImage>()
    private static let tintLock = NSLock()

    /// 返回访达展示的主标签颜色（取最后一个有效颜色标签，与访达行为一致）。
    static func primaryColor(for tags: [FinderTagItem]) -> FinderTagColor? {
        tags.last(where: { $0.color != .none })?.color
    }

    /// 参考 macOS 访达将文件夹图标按标签颜色着色的效果：保留原图标立体光影、边角高光与阴影，仅重映射色相与饱和度。
    static func tintedFolderIcon(base: NSImage, color: FinderTagColor) -> NSImage {
        guard color != .none else { return base }
        let key = NSNumber(value: color.rawValue)
        tintLock.lock()
        if let cached = tintedFolderCache.object(forKey: key) {
            tintLock.unlock()
            return cached
        }
        tintLock.unlock()

        let rendered = renderTintedFolder(base: base, color: color) ?? base
        tintLock.lock()
        tintedFolderCache.setObject(rendered, forKey: key)
        tintLock.unlock()
        return rendered
    }

    private static func renderTintedFolder(base: NSImage, color: FinderTagColor) -> NSImage? {
        let side = 256
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: side,
            pixelsHigh: side,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: side * 4,
            bitsPerPixel: 32
        ) else { return nil }
        rep.size = NSSize(width: 128, height: 128)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        base.draw(in: NSRect(x: 0, y: 0, width: 128, height: 128), from: .zero, operation: .copy, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()

        guard let data = rep.bitmapData else { return nil }
        let (targetH, targetS, lBias): (Double, Double, Double) = {
            switch color {
            case .red:    return (2.0 / 360.0,   0.78, -0.04)
            case .orange: return (28.0 / 360.0,  0.88, -0.01)
            case .yellow: return (46.0 / 360.0,  0.90,  0.04)
            case .green:  return (132.0 / 360.0, 0.62, -0.03)
            case .blue:   return (211.0 / 360.0, 0.85, -0.03)
            case .purple: return (282.0 / 360.0, 0.64, -0.02)
            case .gray:   return (210.0 / 360.0, 0.04, -0.02)
            case .none:   return (200.0 / 360.0, 0.70,  0.0)
            }
        }()

        let pixelCount = side * side
        for i in 0..<pixelCount {
            let offset = i * 4
            let a = Int(data[offset + 3])
            if a == 0 { continue }
            // NSBitmapImageRep 默认是预乘 alpha，先反预乘到 sRGB 0...1
            let af = Double(a) / 255.0
            let r = min(1.0, Double(data[offset]) / 255.0 / af)
            let g = min(1.0, Double(data[offset + 1]) / 255.0 / af)
            let b = min(1.0, Double(data[offset + 2]) / 255.0 / af)

            let maxC = max(r, g, b)
            let minC = min(r, g, b)
            let delta = maxC - minC
            let l = (maxC + minC) * 0.5
            let s = delta == 0 ? 0.0 : delta / (1.0 - abs(2.0 * l - 1.0))

            // 保留中性阴影/白边高光，仅对带色彩的文件夹本体着色
            if s < 0.08 { continue }

            let newS = color == .gray ? targetS : min(1.0, s * 0.35 + targetS * 0.65)
            let newL = max(0.06, min(0.95, l + lBias))
            let (nr, ng, nb) = hslToRGB(h: targetH, s: newS, l: newL)

            data[offset]     = UInt8(max(0, min(255, Int((nr * af * 255.0).rounded()))))
            data[offset + 1] = UInt8(max(0, min(255, Int((ng * af * 255.0).rounded()))))
            data[offset + 2] = UInt8(max(0, min(255, Int((nb * af * 255.0).rounded()))))
        }

        let image = NSImage(size: NSSize(width: 128, height: 128))
        image.addRepresentation(rep)
        return image
    }

    private static func hslToRGB(h: Double, s: Double, l: Double) -> (Double, Double, Double) {
        if s == 0 { return (l, l, l) }
        let q = l < 0.5 ? l * (1.0 + s) : l + s - l * s
        let p = 2.0 * l - q
        func hue2rgb(_ tIn: Double) -> Double {
            var t = tIn
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6.0 { return p + (q - p) * 6.0 * t }
            if t < 1.0 / 2.0 { return q }
            if t < 2.0 / 3.0 { return p + (q - p) * (2.0 / 3.0 - t) * 6.0 }
            return p
        }
        return (hue2rgb(h + 1.0 / 3.0), hue2rgb(h), hue2rgb(h - 1.0 / 3.0))
    }

    /// 读取文件/文件夹上的访达标签（包含颜色编号）。
    static func readTags(for url: URL) -> [FinderTagItem] {
        if let rawEntries = readRawXattrTags(at: url.path) {
            return parseRawEntries(rawEntries)
        }
        if let names = (try? url.resourceValues(forKeys: [.tagNamesKey]))?.tagNames, !names.isEmpty {
            return names.map { name in
                let inferred = inferredColor(for: name)
                return FinderTagItem(name: name, colorIndex: inferred.rawValue, showInSidebar: true,
                                     isStandard: FinderTagColor.infer(from: name) != .none)
            }
        }
        return []
    }

    /// 切换选中文件上的指定标签：若全部已包含则移除，否则添加。
    @discardableResult
    static func toggleTag(_ tag: FinderTagItem, on urls: [URL]) -> Bool {
        guard !urls.isEmpty else { return false }
        let allHave = urls.allSatisfy { url in
            readTags(for: url).contains { tag.matches($0.name) }
        }
        var changed = false
        for url in urls {
            var current = readTags(for: url)
            if allHave {
                current.removeAll { tag.matches($0.name) }
            } else if !current.contains(where: { tag.matches($0.name) }) {
                current.append(tag)
            }
            if writeTags(current, to: url) { changed = true }
        }
        return changed
    }

    /// 清除文件上的所有标签。
    @discardableResult
    static func clearTags(on urls: [URL]) -> Bool {
        var changed = false
        for url in urls {
            if writeTags([], to: url) { changed = true }
        }
        return changed
    }

    /// 写入访达原生标签，确保访达与 XSpaceMac 实时同步。
    @discardableResult
    static func writeTags(_ tags: [FinderTagItem], to url: URL) -> Bool {
        var seen = Set<String>()
        let unique = tags.filter {
            let trimmed = $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return false }
            return seen.insert(trimmed.lowercased()).inserted
        }
        let plainNames = unique.map(\.name)
        do {
            try (url as NSURL).setResourceValue(plainNames, forKey: .tagNamesKey)
        } catch {
            // 某些文件系统不支持 setResourceValue 时继续尝试 xattr
        }
        if unique.isEmpty {
            _ = url.path.withCString { cPath in
                removexattr(cPath, xattrName, 0)
            }
            try? (url as NSURL).setResourceValue(0, forKey: .labelNumberKey)
            return true
        }
        let rawStrings = unique.map { tag -> String in
            let colorIdx = tag.color.rawValue
            return colorIdx > 0 ? "\(tag.name)\n\(colorIdx)" : tag.name
        }
        guard let plistData = try? PropertyListSerialization.data(
            fromPropertyList: rawStrings, format: .binary, options: 0
        ) else { return false }
        let result = url.path.withCString { cPath in
            plistData.withUnsafeBytes { buf -> Int32 in
                guard let base = buf.baseAddress else { return -1 }
                return setxattr(cPath, xattrName, base, plistData.count, 0, 0)
            }
        }
        if let primary = primaryColor(for: unique) {
            try? (url as NSURL).setResourceValue(primary.rawValue, forKey: .labelNumberKey)
        }
        return result == 0
    }

    /// 使用 Spotlight（mdfind）异步查询带有指定标签的本地文件/文件夹。
    static func queryTaggedURLs(for tag: FinderTagItem, completion: @escaping ([URL]) -> Void) {
        queryQueue.async {
            let escaped = escapeSpotlight(tag.name)
            var predicate = "kMDItemUserTags == '\(escaped)'"
            if tag.isStandard {
                let zh = escapeSpotlight(tag.color.chineseName)
                let en = escapeSpotlight(tag.color.englishName)
                predicate = "kMDItemUserTags == '\(zh)' || kMDItemUserTags == '\(en)'"
            }
            let urls = runMdfind(arguments: [predicate], limit: 400)
            DispatchQueue.main.async { completion(urls) }
        }
    }

    /// 使用 Spotlight（mdfind）异步查询「最近使用」文件（参考访达「最近使用」）。
    static func queryRecentURLs(completion: @escaping ([URL]) -> Void) {
        queryQueue.async {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let predicate = "kMDItemLastUsedDate >= $time.today(-30) && kMDItemContentTypeTree != 'public.folder'"
            let urls = runMdfind(arguments: ["-onlyin", home, predicate], limit: 200)
            DispatchQueue.main.async { completion(urls) }
        }
    }

    /// 使用 Spotlight（mdfind）按文件名在整台 Mac 中搜索。
    static func queryMacSearch(query: String, completion: @escaping ([URL]) -> Void) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            DispatchQueue.main.async { completion([]) }
            return
        }
        queryQueue.async {
            let urls = runMdfind(arguments: ["-name", trimmed], limit: 300)
            DispatchQueue.main.async { completion(urls) }
        }
    }

    private static func runMdfind(arguments: [String], limit: Int) -> [URL] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return []
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let output = String(data: data, encoding: .utf8) else { return [] }
        let fm = FileManager.default
        var results: [URL] = []
        results.reserveCapacity(min(limit, 128))
        for line in output.split(separator: "\n") {
            let path = String(line)
            guard !path.isEmpty, fm.fileExists(atPath: path) else { continue }
            // 排除系统隐藏缓存目录
            if path.contains("/Library/Caches/") || path.contains("/.Trash/") { continue }
            results.append(URL(fileURLWithPath: path))
            if results.count >= limit { break }
        }
        return results
    }

    private static func escapeSpotlight(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
    }

    private static func readRawXattrTags(at path: String) -> [String]? {
        let length = path.withCString { cPath in
            getxattr(cPath, xattrName, nil, 0, 0, 0)
        }
        guard length > 0, length <= 65_536 else { return nil }
        var data = Data(count: length)
        let readLen = path.withCString { cPath in
            data.withUnsafeMutableBytes { buf -> ssize_t in
                guard let base = buf.baseAddress else { return -1 }
                return getxattr(cPath, xattrName, base, length, 0, 0)
            }
        }
        guard readLen == length else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String]
    }

    private static func parseRawEntries(_ entries: [String]) -> [FinderTagItem] {
        var result: [FinderTagItem] = []
        for raw in entries {
            let parts = raw.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            guard let first = parts.first else { continue }
            let name = String(first)
            guard !name.isEmpty else { continue }
            let standardColor = FinderTagColor.infer(from: name)
            let explicitColor = parts.count > 1 ? Int(parts[1]).flatMap(FinderTagColor.init(rawValue:)) : nil
            let color: FinderTagColor
            if standardColor != .none {
                // 访达中“红色”等标准色标签名可能携带旧的编号（如 1），以标准标签名对应颜色为准
                color = standardColor
            } else if let explicitColor, explicitColor != .none {
                color = explicitColor
            } else {
                color = inferredColor(for: name)
            }
            result.append(FinderTagItem(name: name, colorIndex: color.rawValue, showInSidebar: true,
                                        isStandard: standardColor != .none))
        }
        return result
    }

    private static func inferredColor(for name: String) -> FinderTagColor {
        let standard = FinderTagColor.infer(from: name)
        if standard != .none { return standard }
        if let configured = AppSettings.finderTags.first(where: { $0.matches(name) }) {
            return configured.color
        }
        return .none
    }
}

/// 访达风格的彩色标签圆点组（最多显示 3 个重叠圆点，尺寸与访达一致）。
final class FileTagDotsView: NSView {
    var dotDiameter: CGFloat = 11 {
        didSet { if dotDiameter != oldValue { needsDisplay = true } }
    }

    var tags: [FinderTagItem] = [] {
        didSet {
            let visible = tags.filter { $0.color != .none }
            let oldVisible = oldValue.filter { $0.color != .none }
            guard visible != oldVisible else { return }
            isHidden = visible.isEmpty
            needsDisplay = true
        }
    }

    private var coloredTags: [FinderTagItem] {
        Array(tags.filter { $0.color != .none }.prefix(3))
    }

    var dotsSize: NSSize {
        let count = coloredTags.count
        guard count > 0 else { return .zero }
        let step = max(5, dotDiameter * 0.58)
        let width = dotDiameter + CGFloat(count - 1) * step
        return NSSize(width: ceil(width), height: ceil(dotDiameter))
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let items = coloredTags
        guard !items.isEmpty else { return }
        let d = min(dotDiameter, bounds.height)
        let step = max(5, d * 0.58)
        let y = (bounds.height - d) / 2
        let multi = items.count > 1
        for (index, tag) in items.enumerated() {
            let inset: CGFloat = multi ? 0.5 : 0.25
            let rect = NSRect(x: CGFloat(index) * step, y: y, width: d, height: d).insetBy(dx: inset, dy: inset)
            let oval = NSBezierPath(ovalIn: rect)
            tag.color.nsColor.setFill()
            oval.fill()
            if multi {
                NSColor.controlBackgroundColor.setStroke()
                oval.lineWidth = 1.0
                oval.stroke()
            } else {
                NSColor.black.withAlphaComponent(0.12).setStroke()
                oval.lineWidth = 0.5
                oval.stroke()
            }
        }
    }
}

/// 右键菜单里的访达风格颜色标签点选行：点击任意圆点即切换对应标签。
final class ContextMenuTagPickerView: NSView {
    private let tags: [FinderTagItem]
    private let activeNames: Set<String>
    private let onSelectTag: (FinderTagItem) -> Void
    private let caption = NSTextField(labelWithString: "")
    private var dotFrames: [NSRect] = []
    private var hoveredIndex: Int? {
        didSet {
            if hoveredIndex != oldValue {
                updateCaption()
                needsDisplay = true
            }
        }
    }

    init(tags: [FinderTagItem], activeTags: [FinderTagItem], onSelect: @escaping (FinderTagItem) -> Void) {
        self.tags = Array(tags.filter { $0.color != .none }.prefix(7))
        self.activeNames = Set(activeTags.map { $0.name.lowercased() })
        self.onSelectTag = onSelect
        super.init(frame: NSRect(x: 0, y: 0, width: 216, height: 42))

        caption.font = NSFont.systemFont(ofSize: 11)
        caption.textColor = .secondaryLabelColor
        caption.frame = NSRect(x: 16, y: 2, width: 184, height: 15)
        addSubview(caption)
        updateCaption()

        let startX: CGFloat = 16
        let spacing: CGFloat = 26
        let y: CGFloat = 20
        dotFrames = self.tags.indices.map { i in
            NSRect(x: startX + CGFloat(i) * spacing, y: y, width: 18, height: 18)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways],
            owner: self,
            userInfo: nil
        ))
    }

    private func isTagActive(_ tag: FinderTagItem) -> Bool {
        activeNames.contains(tag.name.lowercased())
            || (tag.isStandard && (activeNames.contains(tag.color.chineseName.lowercased())
                                   || activeNames.contains(tag.color.englishName.lowercased())))
    }

    private func updateCaption() {
        if let idx = hoveredIndex, tags.indices.contains(idx) {
            let tag = tags[idx]
            caption.stringValue = isTagActive(tag) ? L("移除“\(tag.displayName)”") : L("添加“\(tag.displayName)”")
        } else {
            caption.stringValue = L("标签…")
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        hoveredIndex = dotFrames.firstIndex { $0.insetBy(dx: -3, dy: -3).contains(p) }
    }

    override func mouseExited(with event: NSEvent) {
        hoveredIndex = nil
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let idx = dotFrames.firstIndex(where: { $0.insetBy(dx: -3, dy: -3).contains(p) }),
              tags.indices.contains(idx) else { return }
        let chosen = tags[idx]
        enclosingMenuItem?.menu?.cancelTracking()
        onSelectTag(chosen)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        for (idx, frame) in dotFrames.enumerated() {
            let tag = tags[idx]
            let active = isTagActive(tag)
            let hovered = hoveredIndex == idx

            if hovered {
                let ring = NSBezierPath(ovalIn: frame.insetBy(dx: -1.5, dy: -1.5))
                NSColor.controlAccentColor.withAlphaComponent(0.35).setStroke()
                ring.lineWidth = 2
                ring.stroke()
            }

            let dotRect = frame.insetBy(dx: 2, dy: 2)
            let dot = NSBezierPath(ovalIn: dotRect)
            tag.color.nsColor.setFill()
            dot.fill()
            NSColor.black.withAlphaComponent(0.15).setStroke()
            dot.lineWidth = 0.6
            dot.stroke()

            if active {
                let cfg = NSImage.SymbolConfiguration(pointSize: 8.5, weight: .bold)
                    .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
                if let img = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
                    .withSymbolConfiguration(cfg) {
                    let s = img.size
                    img.draw(in: NSRect(x: dotRect.midX - s.width / 2, y: dotRect.midY - s.height / 2,
                                        width: s.width, height: s.height))
                }
            }
        }
    }
}
