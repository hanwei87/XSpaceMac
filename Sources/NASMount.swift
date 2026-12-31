import Foundation
import AppKit
import Security
import NetFS
import CryptoKit
import IOKit
import Darwin

/// NAS 操作错误
struct NASError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// NAS 连接协议：支持局域网/自定义端口 SMB 以及外网飞牛等 NAS 常用的 WebDAV (HTTP / HTTPS)
enum NASProtocol: String, Codable, CaseIterable {
    case smb = "smb"
    case webdav = "http"
    case webdavs = "https"

    var title: String {
        switch self {
        case .smb: return "SMB (smb://)"
        case .webdav: return "WebDAV (http://)"
        case .webdavs: return "WebDAV HTTPS (https://)"
        }
    }

    var scheme: String { rawValue }
}

/// 一个已配置的 NAS 挂载点。只存非敏感信息，密码走 Keychain。
struct NASMount: Codable, Equatable {
    var id: UUID
    var host: String          // IP / 域名，可带端口，如 192.168.1.2 或 182.92.124.35:56789
    var share: String         // SMB 共享名，或 WebDAV 子路径（如 "" / "dav" / "个人文件"）
    var username: String
    var displayName: String   // 侧边栏显示名
    var proto: NASProtocol?   // 兼容旧版配置：nil 视为 .smb

    var effectiveProtocol: NASProtocol { proto ?? .smb }

    var displayAddress: String {
        let trimmedShare = share.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmedShare.isEmpty {
            return "\(effectiveProtocol.scheme)://\(host)"
        }
        return "\(effectiveProtocol.scheme)://\(host)/\(trimmedShare)"
    }
}

/// NAS 凭证本地加密保险库：
/// 自签名/本地编译 App 每次重新编译后二进制 CDHash 会变化，导致 macOS 登录钥匙串 ACL 失效并反复弹窗索要密码。
/// 因此改用本机硬件 UUID 派生的 AES-256-GCM 密文文件（权限 0600，仅当前用户可读写）保存 NAS 密码；
/// 对旧版已存在钥匙串里的条目，读取成功一次后立即自动迁移进本地加密库并删除旧钥匙串条目，之后永不再弹窗。
enum NASKeychain {
    private static let service = "com.workbuddy.xspace.nas"
    private static let lock = NSLock()

    private static var vaultURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = support.appendingPathComponent("XSpace", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("nas_credentials.vault")
    }

    private static func hardwareUUID() -> String {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        defer { if service != 0 { IOObjectRelease(service) } }
        guard service != 0,
              let prop = IORegistryEntryCreateCFProperty(service, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
              !prop.isEmpty else {
            return NSUserName()
        }
        return prop
    }

    private static let vaultKey: SymmetricKey = {
        let material = "com.workbuddy.xspace.nas.vault.v1::\(hardwareUUID())::\(NSUserName())"
        return SymmetricKey(data: SHA256.hash(data: Data(material.utf8)))
    }()

    /// 用 host + username + share 组成唯一 account，支持同一 NAS 不同共享用不同账号
    private static func account(host: String, username: String, share: String) -> String {
        "\(host)|\(username)|\(share)"
    }

    private static func readVaultLocked() -> [String: String] {
        guard let raw = try? Data(contentsOf: vaultURL), !raw.isEmpty,
              let box = try? AES.GCM.SealedBox(combined: raw),
              let plain = try? AES.GCM.open(box, using: vaultKey),
              let dict = try? JSONDecoder().decode([String: String].self, from: plain) else {
            return [:]
        }
        return dict
    }

    private static func writeVaultLocked(_ dict: [String: String]) {
        guard let plain = try? JSONEncoder().encode(dict),
              let sealed = try? AES.GCM.seal(plain, using: vaultKey),
              let combined = sealed.combined else { return }
        let url = vaultURL
        try? combined.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func removeLegacyKeychainItem(account acct: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: acct
        ]
        SecItemDelete(query as CFDictionary)
    }

    private static func loadFromLegacyKeychain(account acct: String) -> (password: String?, status: OSStatus) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: acct,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return (nil, status) }
        return (String(data: data, encoding: .utf8), status)
    }

    static func save(host: String, username: String, share: String, password: String) {
        let acct = account(host: host, username: username, share: share)
        lock.lock()
        var dict = readVaultLocked()
        dict[acct] = password
        writeVaultLocked(dict)
        lock.unlock()
        // 清理同账号的旧钥匙串条目，杜绝再次触发系统钥匙串弹窗
        removeLegacyKeychainItem(account: acct)
    }

    static func loadWithStatus(host: String, username: String, share: String) -> (password: String?, status: OSStatus) {
        let acct = account(host: host, username: username, share: share)
        lock.lock()
        let cached = readVaultLocked()[acct]
        lock.unlock()
        if let cached {
            return (cached, errSecSuccess)
        }

        // 仅对尚未迁移的旧配置回退读取一次系统钥匙串；一旦授权读取成功，立即迁移到本地加密库并移除旧钥匙串项
        let legacy = loadFromLegacyKeychain(account: acct)
        if let password = legacy.password, legacy.status == errSecSuccess {
            save(host: host, username: username, share: share, password: password)
            return (password, errSecSuccess)
        }
        return legacy
    }

    static func load(host: String, username: String, share: String) -> String? {
        loadWithStatus(host: host, username: username, share: share).password
    }

    static func remove(host: String, username: String, share: String) {
        let acct = account(host: host, username: username, share: share)
        lock.lock()
        var dict = readVaultLocked()
        dict.removeValue(forKey: acct)
        writeVaultLocked(dict)
        lock.unlock()
        removeLegacyKeychainItem(account: acct)
    }
}

/// 挂载管理器：检测共享、挂载、卸载、后台 5 秒静默重连。
final class NASManager {
    static let shared = NASManager()

    private let queue = DispatchQueue(label: "com.workbuddy.xspace.nas", qos: .utility)
    private var keepAliveTimer: Timer?
    private var isKeepingAlive = false
    /// 若用户拒绝了钥匙串访问，暂停该挂载点的后台自动重连，避免每 5 秒重复弹出钥匙串密码框
    private var pausedAuthMountIDs: Set<UUID> = []
    /// 后台静默重连失败后的冷却截止时间（避免离线时每 5 秒空跑 NetFS）
    private var retryCooldownUntil: [UUID: Date] = [:]
    /// 记录由 NetFS 实际挂载出来的路径（例如 /Volumes/个人存储空间）
    private var mountedPaths: [UUID: String] = [:]
    private let stateLock = NSLock()
    /// 后台健康巡检并发保护
    private var isCheckingHealth = false

    // MARK: - 工具

    /// 把用户名 / 密码 / 中文共享名按 RFC 3986 严格转义：
    /// 只能放行纯 ASCII 字母数字和 `- . _ ~`，不能用 Character.isLetter（会把 0xC0..0xFF 误判成拉丁字母导致中文共享名乱码）
    private func percentEncode(_ text: String) -> String {
        var result = ""
        for byte in text.utf8 {
            let isUnreserved =
                (byte >= 0x41 && byte <= 0x5A) || // A-Z
                (byte >= 0x61 && byte <= 0x7A) || // a-z
                (byte >= 0x30 && byte <= 0x39) || // 0-9
                byte == 0x2D || byte == 0x2E || byte == 0x5F || byte == 0x7E // - . _ ~
            if isUnreserved {
                result.append(Character(UnicodeScalar(byte)))
            } else {
                result += String(format: "%%%02X", byte)
            }
        }
        return result
    }

    /// 对路径段做 RFC 3986 编码（保留子路径中的 `/` 分隔符）
    private func percentEncodePath(_ path: String) -> String {
        path.split(separator: "/").map { percentEncode(String($0)) }.joined(separator: "/")
    }

    /// 挂载点路径：放在应用自己的目录下（无需 /Volumes 的管理员权限），由侧边栏主动列出
    func mountPath(for mount: NASMount) -> String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("XSpace/NASMounts", isDirectory: true)
        let folderName = mount.share.trimmingCharacters(in: CharacterSet(charactersIn: "/")).isEmpty
            ? mount.displayName.replacingOccurrences(of: "/", with: "_")
            : mount.share.replacingOccurrences(of: "/", with: "_")
        return base.appendingPathComponent(folderName, isDirectory: true).path
    }

    /// 该挂载点是否已经挂载（同时检查 NetFS 挂载到 /Volumes 与应用目录 NASMounts）
    func isMounted(_ mount: NASMount) -> Bool {
        resolvedMountedPath(for: mount) != nil
    }

    /// 返回当前实际生效的 SMB / WebDAV 挂载路径（纯内存查内核挂载表，绝不触发网络 stat/IO，可安全在主线程调用）
    func resolvedMountedPath(for mount: NASMount) -> String? {
        let mounts = currentNetworkMounts()
        stateLock.lock()
        let recorded = mountedPaths[mount.id]
        stateLock.unlock()

        if let recorded, isPath(recorded, inMounts: mounts) {
            return recorded
        }
        let shareLeaf = mount.share.split(separator: "/").last.map(String.init) ?? ""
        if !shareLeaf.isEmpty {
            let volPath = "/Volumes/\(shareLeaf)"
            if isPath(volPath, inMounts: mounts) {
                stateLock.lock()
                mountedPaths[mount.id] = volPath
                stateLock.unlock()
                return volPath
            }
        }
        let appPath = mountPath(for: mount)
        if isPath(appPath, inMounts: mounts) {
            stateLock.lock()
            mountedPaths[mount.id] = appPath
            stateLock.unlock()
            return appPath
        }
        // 在当前全部网络挂载表里按 host + share 匹配
        if let discovered = findMountedNetworkPath(mount: mount, inMounts: mounts) {
            stateLock.lock()
            mountedPaths[mount.id] = discovered
            stateLock.unlock()
            return discovered
        }
        return nil
    }

    /// 纯字符串路径归一化：绝不调用 URL(fileURLWithPath:)（无 isDirectory 参数时会同步触发 stat()，离线 SMB 下卡死主线程）
    private func normalizedPath(_ path: String) -> String {
        var std = (path as NSString).standardizingPath
        while std.count > 1 && std.hasSuffix("/") {
            std.removeLast()
        }
        return std.precomposedStringWithCanonicalMapping
    }

    private func isPath(_ path: String, inMounts mounts: [NetworkMountSnapshot]) -> Bool {
        let target = normalizedPath(path)
        return mounts.contains { normalizedPath($0.point) == target }
    }

    func isSMBMounted(at path: String) -> Bool {
        isPath(path, inMounts: currentNetworkMounts())
    }

    /// 判断给定路径是否位于网络挂载点（NASMounts 目录或当前内核挂载表中的 smbfs / webdav / afpfs / nfs 卷）。
    /// 纯内存读取内核挂载表（MNT_NOWAIT），绝不触发网络 I/O。
    func isNetworkPath(_ path: String) -> Bool {
        let norm = normalizedPath(path)
        let nasRoot = normalizedPath(
            (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true))
                .appendingPathComponent("XSpace/NASMounts", isDirectory: true).path
        )
        if norm == nasRoot || norm.hasPrefix(nasRoot + "/") {
            return true
        }
        for entry in currentNetworkMounts() {
            let mp = normalizedPath(entry.point)
            if norm == mp || norm.hasPrefix(mp + "/") {
                return true
            }
        }
        return false
    }

    private struct NetworkMountSnapshot {
        let source: String
        let point: String
        let fs: String
        let capacity: VolumeCapacity?
    }

    /// 读取内核已有的网络卷容量，避免对离线卷发起同步查询。
    func cachedNetworkCapacities() -> [String: VolumeCapacity] {
        var capacities: [String: VolumeCapacity] = [:]
        for mount in currentNetworkMounts() {
            capacities[normalizedPath(mount.point)] = mount.capacity
        }
        return capacities
    }

    /// 直接通过 POSIX `getfsstat(..., MNT_NOWAIT)` 读取内核挂载表，不触发网络 stat()。
    private func currentNetworkMounts() -> [NetworkMountSnapshot] {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return [] }
        var stats = Array<statfs>(repeating: statfs(), count: Int(count) + 8)
        let bufSize = Int32(stats.count * MemoryLayout<statfs>.stride)
        let filled = stats.withUnsafeMutableBufferPointer { ptr in
            getfsstat(ptr.baseAddress, bufSize, MNT_NOWAIT)
        }
        guard filled > 0 else { return [] }

        var list: [NetworkMountSnapshot] = []
        let networkFS: Set<String> = ["smbfs", "webdav", "afpfs", "nfs", "cifs"]
        for i in 0..<min(Int(filled), stats.count) {
            let st = stats[i]
            let fsName = withUnsafePointer(to: st.f_fstypename) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MFSTYPENAMELEN)) {
                    String(cString: $0).lowercased()
                }
            }
            guard networkFS.contains(fsName) else { continue }
            let src = withUnsafePointer(to: st.f_mntfromname) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) {
                    String(cString: $0)
                }
            }
            let point = withUnsafePointer(to: st.f_mntonname) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) {
                    String(cString: $0)
                }
            }
            let blockSize = UInt64(st.f_bsize)
            let (total, overflow) = st.f_blocks.multipliedReportingOverflow(by: blockSize)
            let capacity: VolumeCapacity?
            if !overflow, let bytes = Int64(exactly: total), bytes > 0 {
                let available = Int64(min(st.f_bavail, st.f_blocks) * blockSize)
                capacity = VolumeCapacity(total: bytes, available: available)
            } else {
                capacity = nil
            }
            list.append(NetworkMountSnapshot(source: src, point: point, fs: fsName, capacity: capacity))
        }
        return list
    }

    private func findMountedNetworkPath(mount: NASMount, inMounts mounts: [NetworkMountSnapshot]? = nil) -> String? {
        let hostOnly = mount.host.split(separator: ":").first.map(String.init) ?? mount.host
        let cleanShare = mount.share.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let targetShare = cleanShare.precomposedStringWithCanonicalMapping
        let encodedShare = percentEncodePath(cleanShare).lowercased()
        let wantWebDAV = mount.effectiveProtocol != .smb

        for entry in (mounts ?? currentNetworkMounts()) {
            if wantWebDAV && entry.fs != "webdav" { continue }
            if !wantWebDAV && entry.fs != "smbfs" { continue }
            let srcNorm = entry.source.precomposedStringWithCanonicalMapping
            let srcDecoded = (entry.source.removingPercentEncoding ?? entry.source).precomposedStringWithCanonicalMapping
            guard srcNorm.contains(mount.host) || srcDecoded.contains(mount.host) || srcDecoded.contains(hostOnly) else { continue }
            if targetShare.isEmpty {
                return entry.point
            }
            if srcDecoded.hasSuffix("/\(targetShare)") || srcDecoded.hasSuffix("/\(targetShare)/") ||
               entry.source.lowercased().hasSuffix("/\(encodedShare)") || entry.source.lowercased().hasSuffix("/\(encodedShare)/") {
                return entry.point
            }
        }
        return nil
    }

    /// 快速非阻塞 TCP 端口连通性检测（默认 1.2 秒超时），用于快速判断 NAS 是否可达，避免离线时 NetFS/SMB 卡住几十秒
    func isHostReachable(host rawHost: String, defaultPort: Int, timeoutMs: Int32 = 1200) -> Bool {
        let parts = rawHost.split(separator: ":", maxSplits: 1).map(String.init)
        let host = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let port = (parts.count > 1 ? Int(parts[1]) : nil) ?? defaultPort
        guard !host.isEmpty, port > 0, port <= 65535 else { return false }

        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        hints.ai_family = AF_UNSPEC
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &res) == 0, let first = res else { return false }
        defer { freeaddrinfo(res) }

        var cur: UnsafeMutablePointer<addrinfo>? = first
        while let info = cur {
            let sock = Darwin.socket(info.pointee.ai_family, info.pointee.ai_socktype, info.pointee.ai_protocol)
            if sock >= 0 {
                defer { Darwin.close(sock) }
                let flags = fcntl(sock, F_GETFL, 0)
                _ = fcntl(sock, F_SETFL, flags | O_NONBLOCK)
                let rc = Darwin.connect(sock, info.pointee.ai_addr, info.pointee.ai_addrlen)
                if rc == 0 { return true }
                if errno == EINPROGRESS {
                    var pfd = pollfd(fd: sock, events: Int16(POLLOUT), revents: 0)
                    let polled = Darwin.poll(&pfd, 1, timeoutMs)
                    if polled > 0 {
                        var soErr: Int32 = 0
                        var len = socklen_t(MemoryLayout<Int32>.size)
                        if getsockopt(sock, SOL_SOCKET, SO_ERROR, &soErr, &len) == 0 && soErr == 0 {
                            return true
                        }
                    }
                }
            }
            cur = info.pointee.ai_next
        }
        return false
    }

    private func defaultPort(for proto: NASProtocol) -> Int {
        switch proto {
        case .smb: return 445
        case .webdav: return 80
        case .webdavs: return 443
        }
    }

    // MARK: - 检测共享列表

    /// 列出 NAS 上的共享文件夹。用户名密码可选；有凭据时认证访问，没凭据时 guest 访问。
    /// 返回 (共享名, 类型) 数组，已剔除 IPC$ 等系统共享。
    func listShares(host: String, username: String?, password: String?, completion: @escaping (Result<[(name: String, type: String)], NASError>) -> Void) {
        queue.async {
            var args: [String] = ["view"]
            if let u = username, let p = password {
                // smbutil view 支持 //user:pass@server，凭据里的特殊字符要转义
                let url = "//\(self.percentEncode(u)):\(self.percentEncode(p))@\(host)"
                args.append(url)
            } else {
                args += ["-g", "//\(host)"]
            }
            let result = self.run("/usr/bin/smbutil", args: args)
            guard result.code == 0 else {
                let msg = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                completion(.failure(NASError(message: msg.isEmpty ? L("无法连接到 NAS，请检查 IPv4 地址和网络") : msg)))
                return
            }
            // smbutil 的列用空格对齐，中文共享名会占多个字节，按空格切分会拆坏名字；
            // 用正则捕获「名字 + 类型」，没类型的行（如“共享文件”）也能兜底取到名字。
            let pattern = #"^\s*(.+?)\s+(Disk|Pipe|Printer|IPC)(?:\s+.*)?$"#
            let regex = try? NSRegularExpression(pattern: pattern, options: [])
            var shares: [(name: String, type: String)] = []
            for rawLine in result.stdout.split(separator: "\n").dropFirst(2) {
                let line = String(rawLine)
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty else { continue }
                var name = trimmed
                var type = ""
                let nsRange = NSRange(line.startIndex..., in: line)
                if let match = regex?.firstMatch(in: line, range: nsRange),
                   let nameRange = Range(match.range(at: 1), in: line),
                   let typeRange = Range(match.range(at: 2), in: line) {
                    name = String(line[nameRange]).trimmingCharacters(in: .whitespaces)
                    type = String(line[typeRange])
                }
                if name == "IPC$" || name == "ADMIN$" || name == "C$" { continue }
                shares.append((name, type))
            }
            if shares.isEmpty {
                completion(.failure(NASError(message: L("没有找到可添加的共享文件夹"))))
            } else {
                completion(.success(shares))
            }
        }
    }

    // MARK: - 挂载 / 卸载

    /// 根据挂载路径（或其子路径）查找对应的已配置 NAS，用于工作区还原时自动挂载
    func mount(matchingPath path: String) -> NASMount? {
        let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
        for m in AppSettings.nasMounts {
            let root = mountPath(for: m)
            if normalized == root || normalized.hasPrefix(root + "/") {
                return m
            }
            let vol = "/Volumes/\(m.share)"
            if normalized == vol || normalized.hasPrefix(vol + "/") {
                return m
            }
        }
        return nil
    }

    /// 优先返回已挂载的实际路径（/Volumes/<share> 或应用管理的 NASMounts/<share>）
    func effectiveURL(for mount: NASMount) -> URL {
        if let existing = resolvedMountedPath(for: mount) {
            return URL(fileURLWithPath: existing)
        }
        return URL(fileURLWithPath: mountPath(for: mount))
    }

    /// 挂载单个共享（优先走 macOS 原生 NetFSMountURLSync，与访达 / QSpace Pro 一致；失败时回退 mount_smbfs 并返回具体原因）
    @discardableResult
    func mount(_ mount: NASMount, interactive: Bool = false) -> Bool {
        mountDetailed(mount, interactive: interactive).ok
    }

    func mountDetailed(_ mount: NASMount, interactive: Bool = false) -> (ok: Bool, url: URL, error: String?) {
        if let existing = resolvedMountedPath(for: mount) {
            return (true, URL(fileURLWithPath: existing), nil)
        }
        if !interactive, pausedAuthMountIDs.contains(mount.id) {
            return (false, effectiveURL(for: mount), L("钥匙串访问已暂停，请点击侧边栏 NAS 重试"))
        }
        if !interactive, let until = retryCooldownUntil[mount.id], Date() < until {
            return (false, effectiveURL(for: mount), nil)
        }

        // 先做 1.2 秒快速 TCP 端口探测：离开公司局域网或 NAS 关机时立刻返回，绝不让 NetFS 阻塞几十秒
        let proto = mount.effectiveProtocol
        if !isHostReachable(host: mount.host, defaultPort: defaultPort(for: proto), timeoutMs: interactive ? 2500 : 1200) {
            if !interactive {
                retryCooldownUntil[mount.id] = Date().addingTimeInterval(30)
            }
            return (false, effectiveURL(for: mount), L("无法连接到服务器 \(mount.host)（请确认处于同一局域网或网络可达）"))
        }

        let loaded = NASKeychain.loadWithStatus(host: mount.host, username: mount.username, share: mount.share)
        guard let password = loaded.password else {
            if loaded.status == errSecUserCanceled || loaded.status == errSecAuthFailed || loaded.status == errSecInteractionNotAllowed {
                pausedAuthMountIDs.insert(mount.id)
                return (false, effectiveURL(for: mount), L("未获得钥匙串读取授权（OSStatus \(loaded.status)）"))
            }
            return (false, effectiveURL(for: mount), L("钥匙串中未找到该 NAS 密码（OSStatus \(loaded.status)），请在偏好设置移除后重新添加"))
        }
        pausedAuthMountIDs.remove(mount.id)

        // 方式 1：macOS 原生 NetFS 挂载（同时支持 SMB 含自定义端口 与 WebDAV HTTP/HTTPS）
        let cleanShare = mount.share.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let encodedShare = percentEncodePath(cleanShare)
        let remoteURLString: String
        if encodedShare.isEmpty {
            remoteURLString = "\(proto.scheme)://\(mount.host)/"
        } else {
            remoteURLString = "\(proto.scheme)://\(mount.host)/\(encodedShare)"
        }

        var netfsErrorCode: Int32 = -1
        if let cfURL = URL(string: remoteURLString) {
            let openOptions = NSMutableDictionary()
            openOptions[kNAUIOptionKey] = kNAUIOptionNoUI
            let mountOptions = NSMutableDictionary()
            mountOptions[kNetFSSoftMountKey] = true

            var mountPointsRef: Unmanaged<CFArray>?
            let status = NetFSMountURLSync(
                cfURL as CFURL,
                nil,
                mount.username as CFString,
                password as CFString,
                openOptions,
                mountOptions,
                &mountPointsRef
            )
            netfsErrorCode = status
            if status == 0 {
                if let arr = mountPointsRef?.takeRetainedValue() as? [String], let first = arr.first {
                    stateLock.lock()
                    mountedPaths[mount.id] = first
                    stateLock.unlock()
                    return (true, URL(fileURLWithPath: first, isDirectory: true), nil)
                }
                if let existing = resolvedMountedPath(for: mount) {
                    return (true, URL(fileURLWithPath: existing), nil)
                }
            }
        }

        // WebDAV 不走 mount_smbfs，直接返回 NetFS 错误
        if proto != .smb {
            if !interactive {
                retryCooldownUntil[mount.id] = Date().addingTimeInterval(30)
            }
            return (false, effectiveURL(for: mount), "WebDAV 挂载失败（NetFS=\(netfsErrorCode)，地址：\(remoteURLString)）")
        }

        // 方式 2：SMB 兜底使用 /sbin/mount_smbfs 挂到应用目录
        let url = "//\(percentEncode(mount.username)):\(percentEncode(password))@\(mount.host)/\(encodedShare)"
        let mountPoint = mountPath(for: mount)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: mountPoint, isDirectory: &isDir) && !isSMBMounted(at: mountPoint) {
            try? FileManager.default.removeItem(atPath: mountPoint)
        }
        if !FileManager.default.fileExists(atPath: mountPoint) {
            try? FileManager.default.createDirectory(atPath: mountPoint, withIntermediateDirectories: true)
        }
        let result = run("/sbin/mount_smbfs", args: ["-N", "-o", "soft", url, mountPoint])
        if result.code == 0, let existing = resolvedMountedPath(for: mount) {
            return (true, URL(fileURLWithPath: existing), nil)
        }
        let stderr = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = stderr.isEmpty ? "NetFS=\(netfsErrorCode), mount_smbfs=\(result.code)" : "\(stderr) (NetFS=\(netfsErrorCode))"
        if !interactive {
            retryCooldownUntil[mount.id] = Date().addingTimeInterval(30)
        }
        return (false, effectiveURL(for: mount), detail)
    }

    /// 用户主动点击打开某个 NAS：异步挂载并在主线程回调结果、路径与具体错误信息
    func mountAsync(_ mount: NASMount, completion: @escaping (Bool, URL, String?) -> Void) {
        queue.async {
            self.pausedAuthMountIDs.remove(mount.id)
            self.retryCooldownUntil.removeValue(forKey: mount.id)
            let outcome = self.mountDetailed(mount, interactive: true)
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .xspaceCustomPathsChanged, object: nil)
                completion(outcome.ok, outcome.url, outcome.error)
            }
        }
    }

    /// 卸载单个共享
    func unmount(_ mount: NASMount) {
        if let existing = resolvedMountedPath(for: mount) {
            unmountPath(existing)
        }
        unmountPath(mountPath(for: mount))
        stateLock.lock()
        mountedPaths.removeValue(forKey: mount.id)
        stateLock.unlock()
    }

    /// 卸载指定挂载路径。离线死挂载普通 umount 会超时，失败时自动降级 `umount -f` 强制卸载。
    func unmountPath(_ path: String, force: Bool = false) {
        guard isSMBMounted(at: path) else { return }
        let args = force ? ["-f", path] : [path]
        let res = run("/sbin/umount", args: args)
        if !force && res.code != 0 && isSMBMounted(at: path) {
            _ = run("/sbin/umount", args: ["-f", path])
        }
    }

    /// 清理「已经挂载、但配置里已不存在」的孤儿 SMB 挂载点。
    /// 用户删除 NAS 连接后，若卸载失败（旧版本用了错误的 umount 路径）会残留挂载，
    /// 侧边栏的通用卷列表会把它当成磁盘显示出来。启动时和每次保活都清理一次。
    func cleanupOrphanMounts() {
        let configured = Set(AppSettings.nasMounts.map { mountPath(for: $0) })
        // 只清理由本 App 管理的 NASMounts 目录，绝不碰系统其它挂载
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("XSpace/NASMounts", isDirectory: true).path
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: base) else { return }
        for name in names {
            let path = (base as NSString).appendingPathComponent(name)
            if isSMBMounted(at: path) && !configured.contains(path) {
                unmountPath(path)
                try? FileManager.default.removeItem(atPath: path)
            }
        }
    }

    private func run(_ path: String, args: [String]) -> (stdout: String, stderr: String, code: Int32) {
        let task = Process()
        task.launchPath = path
        task.arguments = args
        let out = Pipe(), err = Pipe()
        task.standardOutput = out
        task.standardError = err
        do { try task.run() } catch {
            return ("", error.localizedDescription, -1)
        }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return (String(data: outData, encoding: .utf8) ?? "",
                String(data: errData, encoding: .utf8) ?? "",
                task.terminationStatus)
    }

    // MARK: - 后台保活

    /// 启动 5 秒一次的静默重连 + 睡眠唤醒断线检测；成功失败都不提示
    func startKeepAlive() {
        guard !isKeepingAlive else { return }
        isKeepingAlive = true
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(systemDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        connectAll()
        let timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.connectAll()
        }
        RunLoop.main.add(timer, forMode: .common)
        keepAliveTimer = timer
    }

    @objc private func systemDidWake() {
        // 睡眠唤醒后（如从公司合盖带回家），立即重置冷却并检测断线的僵尸 SMB 挂载
        queue.async {
            self.retryCooldownUntil.removeAll()
        }
        connectAll()
    }

    func stopKeepAlive() {
        keepAliveTimer?.invalidate()
        keepAliveTimer = nil
        isKeepingAlive = false
        NSWorkspace.shared.notificationCenter.removeObserver(self, name: NSWorkspace.didWakeNotification, object: nil)
    }

    /// 对所有已配置 NAS 做后台健康巡检：
    /// 1) 已经挂载但服务器已不可达（如切换 Wi-Fi 离开公司局域网）→ 后台强制卸载僵尸挂载，防止内核 I/O 拖死 UI；
    /// 2) 尚未挂载且服务器可达 → 自动静默重连。
    private func connectAll() {
        let mounts = AppSettings.nasMounts
        queue.async {
            guard !self.isCheckingHealth else { return }
            self.isCheckingHealth = true
            defer { self.isCheckingHealth = false }

            var changed = false
            // 先清理已删除配置的残留挂载（配置为空时也要清），避免侧边栏继续显示旧 NAS
            self.cleanupOrphanMounts()
            for mount in mounts {
                if let mountedPath = self.resolvedMountedPath(for: mount) {
                    // 服务器不可达时及时强制卸载僵尸挂载点，避免系统内核卡死在 SMB 超时等待
                    if !self.isHostReachable(host: mount.host, defaultPort: self.defaultPort(for: mount.effectiveProtocol), timeoutMs: 1200) {
                        self.unmountPath(mountedPath, force: true)
                        self.stateLock.lock()
                        self.mountedPaths.removeValue(forKey: mount.id)
                        self.stateLock.unlock()
                        self.retryCooldownUntil[mount.id] = Date().addingTimeInterval(30)
                        changed = true
                    }
                    continue
                }
                if self.mount(mount) { changed = true }
            }
            if changed {
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .xspaceCustomPathsChanged, object: nil)
                }
            }
        }
    }
}
