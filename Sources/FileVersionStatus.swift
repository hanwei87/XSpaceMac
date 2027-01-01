import Foundation

enum FileVersionState: Int {
    case ignored, clean, untracked, staged, added, modified, partlyStaged, removed, conflicted

    var symbol: String {
        switch self {
        case .clean: return "✓"
        case .ignored: return "–"
        case .untracked: return "?"
        case .staged: return "↑"
        case .added: return "+"
        case .modified: return "M"
        case .partlyStaged: return "±"
        case .removed: return "−"
        case .conflicted: return "!"
        }
    }

    var title: String {
        switch self {
        case .clean: return L("未修改")
        case .ignored: return L("已忽略")
        case .untracked: return L("未跟踪")
        case .staged: return L("已暂存")
        case .added: return L("新增")
        case .modified: return L("已修改")
        case .partlyStaged: return L("已暂存且有未暂存改动")
        case .removed: return L("删除或缺失")
        case .conflicted: return L("冲突")
        }
    }

    init(_ change: VersionedChange, kind: VersionControlKind) {
        if change.conflicted {
            self = .conflicted
            return
        }
        switch kind {
        case .git:
            if change.primary == "!" { self = .ignored }
            else if change.primary == "?" { self = .untracked }
            else if change.primary == "D" || change.secondary == "D" { self = .removed }
            else if change.isGitStaged && change.secondary != " " { self = .partlyStaged }
            else if change.isGitStaged { self = change.primary == "A" ? .added : .staged }
            else { self = .modified }
        case .svn:
            switch change.primary {
            case "ignored": self = .ignored
            case "unversioned": self = .untracked
            case "added": self = .added
            case "deleted", "missing": self = .removed
            case "obstructed", "incomplete": self = .conflicted
            case "normal", "none", "external":
                self = change.secondary == "modified" ? .modified : .clean
            default: self = .modified
            }
        }
    }
}

struct FileVersionBadge: Equatable {
    let kind: VersionControlKind
    let state: FileVersionState

    var symbol: String { (kind == .git ? "G" : "S") + state.symbol }
    var title: String { kind.rawValue + " " + state.title }
}

struct FileVersionSnapshot {
    let id = UUID()
    let badges: [String: [FileVersionBadge]]
    let workingCopyRoots: Set<URL>
    let isComplete: Bool

    static func read(directory: URL, childDirectories: [URL]) -> Self {
        var badges: [String: [FileVersionBadge]] = [:]
        var roots = Set<URL>()
        var isComplete = true
        for kind in VersionControlKind.allCases {
            var states: [String: FileVersionState] = [:]
            if let copy = WorkingCopy.at(directory, directory: true, kind: kind),
               let parent = copy.relativePath(directory) {
                let prefix = parent == "." ? "" : parent + "/"
                if let entries = try? status(copy, in: parent) {
                    if !entries.isEmpty || parent == "." {
                        roots.insert(copy.root)
                    }
                    for (path, state) in entries where path.hasPrefix(prefix) {
                        guard let child = path.dropFirst(prefix.count).split(separator: "/").first,
                              child != "." else { continue }
                        merge(state, at: String(child), into: &states)
                    }
                } else {
                    isComplete = false
                }
            }

            // 在仓库的上一级目录浏览时，工作副本文件夹本身也应显示汇总状态。
            for child in childDirectories {
                let marker = child.appendingPathComponent(kind.marker, isDirectory: false)
                guard FileManager.default.fileExists(atPath: marker.path) else { continue }
                let root = WorkingCopy(kind: kind, root: child.standardizedFileURL)
                roots.insert(root.root)
                guard let worst = try? summaryStatus(root) else {
                    isComplete = false
                    continue
                }
                merge(worst, at: child.lastPathComponent, into: &states)
            }

            for (name, state) in states {
                badges[name, default: []].append(FileVersionBadge(kind: kind, state: state))
            }
        }
        return Self(badges: badges, workingCopyRoots: roots, isComplete: isComplete)
    }

    private static func merge(_ state: FileVersionState, at path: String, into results: inout [String: FileVersionState]) {
        let key = path.precomposedStringWithCanonicalMapping
        if let previous = results[key], previous.rawValue >= state.rawValue { return }
        results[key] = state
    }

    private static func summaryStatus(_ copy: WorkingCopy) throws -> FileVersionState {
        let targets = copy.targets(["."])
        let changes: [VersionedChange]
        if copy.kind == .git {
            let changed = try copy.run([
                "--no-optional-locks", "status", "--porcelain=v1", "-z", "--untracked-files=normal"
            ] + targets)
            changes = VersionedChange.gitChanges(changed.data)
        } else {
            let output = try copy.run(["status", "--xml", "--ignore-externals"] + targets)
            changes = try VersionedChange.svnChanges(output.data)
        }
        var worst: FileVersionState = .clean
        for change in changes {
            let state = FileVersionState(change, kind: copy.kind)
            if state.rawValue > worst.rawValue { worst = state }
            if let previous = change.previousPath, previous != change.path,
               FileVersionState.removed.rawValue > worst.rawValue {
                worst = .removed
            }
        }
        return worst
    }

    private static func status(_ copy: WorkingCopy, in path: String) throws -> [String: FileVersionState] {
        let targets = copy.targets([path])
        var results: [String: FileVersionState] = [:]
        let changes: [VersionedChange]
        if copy.kind == .git {
            let tracked = try copy.run(["--no-optional-locks", "ls-files", "--cached", "-z"] + targets)
            for entry in tracked.data.split(separator: 0) {
                merge(.clean, at: String(decoding: entry, as: UTF8.self), into: &results)
            }
            let changed = try copy.run([
                "--no-optional-locks", "status", "--porcelain=v1", "-z", "--untracked-files=normal", "--ignored=matching"
            ] + targets)
            changes = VersionedChange.gitChanges(changed.data)
        } else {
            // 先查当前层（--depth immediates --verbose）获取受控/忽略/未跟踪状态，避免全仓 --verbose 输出海量 XML。
            let immediateOutput = try copy.run([
                "status", "--xml", "--verbose", "--depth", "immediates", "--no-ignore", "--ignore-externals"
            ] + targets)
            let immediate = try VersionedChange.svnChanges(immediateOutput.data)
            if path != "." {
                let trackedParent = immediate.contains {
                    $0.path == path && $0.primary != "unversioned" && $0.primary != "ignored"
                }
                guard trackedParent else { return [:] }
            }
            let recursiveOutput = try copy.run(["status", "--xml", "--ignore-externals"] + targets)
            changes = immediate + (try VersionedChange.svnChanges(recursiveOutput.data))
        }
        for change in changes {
            merge(FileVersionState(change, kind: copy.kind), at: change.path, into: &results)
            if let previous = change.previousPath, previous != change.path {
                merge(.removed, at: previous, into: &results)
            }
        }
        return results
    }
}
