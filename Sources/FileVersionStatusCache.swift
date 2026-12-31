import Foundation
import CoreServices

/// 由 AppKit 主线程访问。扫描在后台执行，结果可在窗格和目录切换之间复用。
final class FileVersionStatusCache {
    static let shared = FileVersionStatusCache()

    private struct Entry {
        let snapshot: FileVersionSnapshot
        var refreshAfter: Date
        var directoryStamp: Date?
        var access: UInt64
    }

    private final class Request {
        var invalidated = false
        var completions: [(FileVersionSnapshot?) -> Void]
        var directoryStamp: Date?

        init(completion: @escaping (FileVersionSnapshot?) -> Void) {
            completions = [completion]
        }
    }

    private struct Watch {
        let observer: WorkingCopyStatusWatch
        var access: UInt64
    }

    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "xspace.fileVersionStatus"
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 2
        return queue
    }()
    private let read: (URL, [URL]) -> FileVersionSnapshot
    private var entries: [String: Entry] = [:]
    private var pending: [String: Request] = [:]
    private var watches: [String: Watch] = [:]
    private var sequence: UInt64 = 0

    init(read: @escaping (URL, [URL]) -> FileVersionSnapshot = FileVersionSnapshot.read) {
        self.read = read
    }

    func snapshot(for directory: URL) -> FileVersionSnapshot? {
        let key = Self.key(directory)
        guard let entry = entries[key] else { return nil }
        sequence += 1
        entries[key]?.access = sequence
        for root in entry.snapshot.workingCopyRoots {
            watches[Self.key(root)]?.access = sequence
        }
        return entry.snapshot
    }

    /// 缓存新鲜时直接复用。同一目录只在后台运行一份扫描。
    @discardableResult
    func refresh(in directory: URL, children: [URL], directoryStamp: Date?, watchChanges: Bool,
                 foreground: Bool, completion: @escaping (FileVersionSnapshot?) -> Void) -> Bool {
        let key = Self.key(directory)
        if let entry = entries[key], entry.refreshAfter > Date(), entry.directoryStamp == directoryStamp {
            return false
        }
        if let request = pending[key] {
            if request.directoryStamp != directoryStamp { request.invalidated = true }
            request.completions.append(completion)
            return true
        }

        let request = Request(completion: completion)
        request.directoryStamp = directoryStamp
        pending[key] = request
        let reader = read
        let scan = BlockOperation { [weak self] in
            let snapshot = reader(directory, children)
            DispatchQueue.main.async { [weak self] in
                self?.finish(key: key, snapshot: snapshot, directoryStamp: directoryStamp, watchChanges: watchChanges)
            }
        }
        scan.queuePriority = foreground ? .high : .normal
        queue.addOperation(scan)
        return true
    }

    func invalidate(around directory: URL) {
        let path = Self.key(directory)
        for key in Array(entries.keys) where Self.overlaps(path, key) {
            entries[key]?.refreshAfter = .distantPast
        }
        for (key, request) in pending where Self.overlaps(path, key) {
            request.invalidated = true
        }
    }

    private func finish(key: String, snapshot: FileVersionSnapshot, directoryStamp: Date?, watchChanges: Bool) {
        guard let request = pending.removeValue(forKey: key) else { return }
        let cached = entries[key]?.snapshot
        let result = snapshot.isComplete ? snapshot : cached ?? snapshot
        sequence += 1
        if watchChanges {
            for root in result.workingCopyRoots { watch(root) }
        }
        // 事件负责及时失效，低频复核覆盖部分文件系统或仓库元数据未发送通知的情况。
        // 若扫描期间收到失效通知，仍先展示本次结果，但保持立即过期以便下一轮后台补刷。
        let interval: TimeInterval = snapshot.isComplete ? (result.workingCopyRoots.isEmpty ? 60 : 45) : 8
        let refreshAfter = request.invalidated ? .distantPast : Date().addingTimeInterval(interval)
        entries[key] = Entry(snapshot: result, refreshAfter: refreshAfter,
                             directoryStamp: directoryStamp, access: sequence)
        if entries.count > 120, let oldest = entries.min(by: { $0.value.access < $1.value.access })?.key {
            entries.removeValue(forKey: oldest)
        }
        for completion in request.completions { completion(result) }
    }

    private func watch(_ root: URL) {
        let key = Self.key(root)
        if watches[key] != nil {
            watches[key]?.access = sequence
            return
        }
        guard let observer = WorkingCopyStatusWatch(path: key, onChange: { [weak self] in
            self?.invalidate(around: root)
        }) else { return }
        watches[key] = Watch(observer: observer, access: sequence)
        if watches.count > 24, let oldest = watches.min(by: { $0.value.access < $1.value.access })?.key {
            watches.removeValue(forKey: oldest)
        }
    }

    private static func key(_ directory: URL) -> String {
        directory.standardizedFileURL.path.precomposedStringWithCanonicalMapping
    }

    private static func overlaps(_ lhs: String, _ rhs: String) -> Bool {
        lhs == rhs || lhs == "/" || rhs == "/" || lhs.hasPrefix(rhs + "/") || rhs.hasPrefix(lhs + "/")
    }
}

private final class WorkingCopyStatusWatch {
    private var stream: FSEventStreamRef?
    private let onChange: () -> Void

    init?(path: String, onChange: @escaping () -> Void) {
        self.onChange = onChange
        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(self).toOpaque()
        guard let stream = FSEventStreamCreate(nil, { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<WorkingCopyStatusWatch>.fromOpaque(info).takeUnretainedValue().onChange()
        }, &context, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.8,
           FSEventStreamCreateFlags(kFSEventStreamCreateFlagWatchRoot)) else { return nil }
        FSEventStreamSetDispatchQueue(stream, .main)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return nil
        }
        self.stream = stream
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
