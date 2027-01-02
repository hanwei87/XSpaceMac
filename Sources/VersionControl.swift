import Foundation

enum VersionControlKind: String, CaseIterable {
    case git = "Git"
    case svn = "SVN"

    var executableName: String { rawValue.lowercased() }
    var marker: String { "." + executableName }
}

struct WorkingCopy: Equatable {
    let kind: VersionControlKind
    let root: URL

    static func at(_ location: URL, directory: Bool, kind: VersionControlKind) -> WorkingCopy? {
        let fileManager = FileManager.default
        var candidate = (directory ? location : location.deletingLastPathComponent()).standardizedFileURL
        while true {
            if fileManager.fileExists(atPath: candidate.appendingPathComponent(kind.marker, isDirectory: false).path) {
                return WorkingCopy(kind: kind, root: candidate)
            }
            let parent = candidate.deletingLastPathComponent()
            if parent.path == candidate.path || candidate.path == "/" { return nil }
            candidate = parent
        }
    }

    func relativePath(_ url: URL) -> String? {
        let path = url.standardizedFileURL.path
        if path == root.path { return "." }
        let prefix = root.path == "/" ? "/" : root.path + "/"
        guard path.hasPrefix(prefix) else { return nil }
        return String(path.dropFirst(prefix.count))
    }

    func run(_ arguments: [String]) throws -> VersionControlOutput {
        try VersionControlCommand.run(kind, directory: root, arguments: arguments)
    }

    func targets(_ paths: [String]) -> [String] {
        // 末尾的 @ 禁用 SVN peg revision，兼容名称内含 @ 的路径。
        let paths = paths.isEmpty ? ["."] : paths
        return ["--"] + (kind == .svn ? paths.map { $0 + "@" } : paths)
    }

    func changes(in paths: [String]) throws -> [VersionedChange] {
        switch kind {
        case .git:
            let output = try run(["status", "--porcelain=v1", "-z", "--untracked-files=all"] + targets(paths))
            return VersionedChange.gitChanges(output.data)
        case .svn:
            let output = try run(["status", "--xml", "--ignore-externals"] + targets(paths))
            return try VersionedChange.svnChanges(output.data)
        }
    }

    func differences(in paths: [String]) throws -> String {
        let targets = targets(paths)
        switch kind {
        case .git:
            let options = ["diff", "--no-ext-diff", "--no-textconv"]
            let staged = try run(options + ["--cached"] + targets).text
            let worktree = try run(options + targets).text
            return [(L("暂存区"), staged), (L("工作区"), worktree)]
                .filter { !$0.1.isEmpty }
                .map { "\($0.0)\n\n\($0.1)" }
                .joined(separator: "\n\n")
        case .svn:
            // 无修订参数的本地 diff 使用文件系统路径，不解析 peg revision。
            return try run(["diff", "--internal-diff", "--"] + (paths.isEmpty ? ["."] : paths)).text
        }
    }

    func history(in paths: [String]) throws -> VersionControlOutput {
        if kind == .git {
            return try run(["log", "-n", "50", "--date=short", "--format=%h  %ad  %an%n%s%n"] + targets(paths))
        }
        return try run(["log", "-r", "HEAD:1", "--limit", "50", "--verbose"] + targets(paths))
    }

    func stage(_ paths: [String]) throws -> VersionControlOutput {
        let command = kind == .git ? ["add"] : ["add", "--parents"]
        return try run(command + targets(paths))
    }

    func unstage(_ paths: [String]) throws -> VersionControlOutput {
        // reset -- <paths> 只操作暂存区，也兼容还没有首次提交的仓库。
        try run(["reset", "--quiet"] + targets(paths))
    }

    func stagedSnapshot() throws -> Data {
        try run(["diff", "--cached", "--raw", "--no-abbrev", "--no-renames", "-z"]).data
    }

    func commitStaged(message: String, snapshot: Data) throws -> VersionControlOutput {
        guard try stagedSnapshot() == snapshot else {
            throw VersionControlError(message: L("暂存内容已变化，请刷新后重新确认。"))
        }
        return try run(["commit", "-m", message])
    }

    func commitSVN(message: String, paths: [String]) throws -> VersionControlOutput {
        guard !paths.isEmpty else { throw VersionControlError(message: L("请选择要提交的改动。")) }
        // depth empty 限定勾选范围。新文件所需的新增父目录也要纳入同一次提交。
        var parents = Set<String>()
        for path in paths {
            var parent = (path as NSString).deletingLastPathComponent
            while !parent.isEmpty && parent != "." && parent != "/" {
                parents.insert(parent)
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        var required: [String] = []
        if !parents.isEmpty {
            let output = try run(["status", "--depth", "empty", "--xml", "--ignore-externals"] + targets(parents.sorted()))
            required = try VersionedChange.svnChanges(output.data)
                .filter { $0.primary == "added" }.map(\.path)
        }
        let chosen = Set(paths).union(required).sorted()
        return try run(["commit", "--depth", "empty", "-m", message] + targets(chosen))
    }

    func update(_ paths: [String]) throws -> VersionControlOutput {
        if kind == .git { return try run(["pull", "--ff-only"]) }
        return try run(["update"] + targets(paths))
    }

    func push() throws -> VersionControlOutput {
        // 只推送当前分支到其配置的上游，限制仓库 push.default/mirror 等配置的影响范围。
        let branch = try run(["symbolic-ref", "--quiet", "--short", "HEAD"]).text.trimmingCharacters(in: .newlines)
        let remote = try run(["config", "--get-all", "branch.\(branch).remote"]).text.trimmingCharacters(in: .newlines)
        let destination = try run(["config", "--get-all", "branch.\(branch).merge"]).text.trimmingCharacters(in: .newlines)
        guard destination.hasPrefix("refs/heads/"), !destination.contains("\n"), !remote.isEmpty, !remote.contains("\n") else {
            throw VersionControlError(message: L("当前分支没有唯一的上游分支。"))
        }
        return try run(["push", "--no-mirror", "--no-follow-tags", "--", remote, "HEAD:" + destination])
    }

    // MARK: - 分支、合并与冲突处理

    func currentGitBranch() -> String? {
        guard kind == .git else { return nil }
        let out = try? run(["symbolic-ref", "--quiet", "--short", "HEAD"]).text.trimmingCharacters(in: .whitespacesAndNewlines)
        return (out?.isEmpty == false) ? out : nil
    }

    func gitBranches() -> [String] {
        guard kind == .git else { return [] }
        let current = currentGitBranch()
        guard let out = try? run(["for-each-ref", "--format=%(refname:short)", "refs/heads", "refs/remotes"]).text else {
            return []
        }
        return out.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != current && !$0.hasSuffix("/HEAD") }
    }

    var isGitMergeInProgress: Bool {
        guard kind == .git else { return false }
        return FileManager.default.fileExists(atPath: root.appendingPathComponent(".git/MERGE_HEAD").path)
    }

    func mergeGit(branch: String, strategy: GitMergeStrategy) throws -> VersionControlOutput {
        var args = ["merge"]
        switch strategy {
        case .standard: break
        case .noFastForward: args.append("--no-ff")
        case .squash: args.append("--squash")
        }
        args.append(contentsOf: ["--", branch])
        return try run(args)
    }

    func abortGitMerge() throws -> VersionControlOutput {
        try run(["merge", "--abort"])
    }

    func svnURL() -> String? {
        guard kind == .svn else { return nil }
        let out = try? run(["info", "--show-item", "url"]).text.trimmingCharacters(in: .whitespacesAndNewlines)
        return (out?.isEmpty == false) ? out : nil
    }

    func svnReposRootURL() -> String? {
        guard kind == .svn else { return nil }
        let out = try? run(["info", "--show-item", "repos-root-url"]).text.trimmingCharacters(in: .whitespacesAndNewlines)
        return (out?.isEmpty == false) ? out : nil
    }

    func mergeSVN(sourceURL: String, revisionRange: String, dryRun: Bool) throws -> VersionControlOutput {
        var args = ["merge", "--accept", "postpone"]
        if dryRun { args.append("--dry-run") }
        let rev = revisionRange.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rev.isEmpty {
            if rev.contains(":") {
                args.append(contentsOf: ["-r", rev])
            } else {
                args.append(contentsOf: ["-c", rev])
            }
        }
        args.append(contentsOf: ["--", sourceURL])
        return try run(args)
    }

    func markResolved(_ relativePath: String) throws -> VersionControlOutput {
        if kind == .git {
            return try run(["add"] + targets([relativePath]))
        }
        return try run(["resolve", "--accept", "working"] + targets([relativePath]))
    }

    func conflictedPaths(in paths: [String]) throws -> [String] {
        let all = try changes(in: paths)
        return all.filter(\.conflicted).map(\.path)
    }

    // MARK: - 双栏对比差异构建

    func fileDiffs(in paths: [String]) throws -> [FileDiffDocument] {
        let t = targets(paths)
        let rawPatch: String
        if kind == .git {
            let hasHead = (try? run(["rev-parse", "--verify", "--quiet", "HEAD"])) != nil
            if hasHead {
                rawPatch = (try? run(["diff", "--no-ext-diff", "--no-textconv", "-U999999", "HEAD"] + t).text) ?? ""
            } else {
                let staged = (try? run(["diff", "--no-ext-diff", "--no-textconv", "-U999999", "--cached"] + t).text) ?? ""
                let work = (try? run(["diff", "--no-ext-diff", "--no-textconv", "-U999999"] + t).text) ?? ""
                rawPatch = [staged, work].filter { !$0.isEmpty }.joined(separator: "\n")
            }
        } else {
            rawPatch = (try? run(["diff", "--internal-diff", "-x", "-U999999", "--"] + (paths.isEmpty ? ["."] : paths)).text) ?? ""
        }
        return UnifiedDiffParser.parse(rawPatch, kind: kind)
    }
}

enum GitMergeStrategy: Int, CaseIterable {
    case standard = 0
    case noFastForward = 1
    case squash = 2

    var title: String {
        switch self {
        case .standard: return L("普通合并（允许快进）")
        case .noFastForward: return L("总是创建合并提交 (--no-ff)")
        case .squash: return L("压缩提交 (--squash)")
        }
    }
}

// MARK: - 双栏差异数据模型与统一 Diff 解析

enum DiffRowKind: Equatable {
    case unchanged
    case added
    case deleted
    case modified
    case info
}

struct DiffRow: Equatable {
    let leftLine: Int?
    let leftText: String
    let rightLine: Int?
    let rightText: String
    let kind: DiffRowKind
}

struct FileDiffDocument {
    let path: String
    let leftTitle: String
    let rightTitle: String
    let rows: [DiffRow]
    let additions: Int
    let deletions: Int
    let rawPatch: String

    /// 每个差异块首行的索引列表，用于「上一处 / 下一处差异」快速跳转。
    var hunkStartRows: [Int] {
        var result: [Int] = []
        var inDiff = false
        for (idx, row) in rows.enumerated() {
            let isDiff = (row.kind == .added || row.kind == .deleted || row.kind == .modified)
            if isDiff && !inDiff { result.append(idx) }
            inDiff = isDiff
        }
        return result
    }
}

enum UnifiedDiffParser {
    static func parse(_ patch: String, kind: VersionControlKind) -> [FileDiffDocument] {
        guard !patch.isEmpty else { return [] }
        let sections = splitSections(patch, kind: kind)
        return sections.compactMap { parseSection($0, kind: kind) }
    }

    private static func splitSections(_ patch: String, kind: VersionControlKind) -> [String] {
        let lines = patch.components(separatedBy: "\n")
        var sections: [[String]] = []
        var current: [String] = []
        for line in lines {
            let isHeader = (kind == .git && line.hasPrefix("diff --git "))
                || (kind == .svn && line.hasPrefix("Index: "))
            if isHeader, !current.isEmpty {
                sections.append(current)
                current = [line]
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty { sections.append(current) }
        return sections.map { $0.joined(separator: "\n") }
    }

    private static func parseSection(_ section: String, kind: VersionControlKind) -> FileDiffDocument? {
        let lines = section.components(separatedBy: "\n")
        var path = ""
        var leftLabel = kind == .git ? "HEAD" : "BASE"
        var rightLabel = L("工作区")
        var rows: [DiffRow] = []
        var additions = 0
        var deletions = 0
        var leftNo = 0
        var rightNo = 0
        var inHunk = false
        var pendingDeleted: [(Int, String)] = []
        var pendingAdded: [(Int, String)] = []

        func flushPending() {
            let count = max(pendingDeleted.count, pendingAdded.count)
            guard count > 0 else { return }
            for i in 0..<count {
                let d = i < pendingDeleted.count ? pendingDeleted[i] : nil
                let a = i < pendingAdded.count ? pendingAdded[i] : nil
                switch (d, a) {
                case let (del?, add?):
                    rows.append(DiffRow(leftLine: del.0, leftText: del.1, rightLine: add.0, rightText: add.1, kind: .modified))
                case let (del?, nil):
                    rows.append(DiffRow(leftLine: del.0, leftText: del.1, rightLine: nil, rightText: "", kind: .deleted))
                case let (nil, add?):
                    rows.append(DiffRow(leftLine: nil, leftText: "", rightLine: add.0, rightText: add.1, kind: .added))
                case (nil, nil):
                    break
                }
            }
            pendingDeleted.removeAll(keepingCapacity: true)
            pendingAdded.removeAll(keepingCapacity: true)
        }

        for line in lines {
            if line.hasPrefix("Index: ") {
                path = String(line.dropFirst("Index: ".count))
                continue
            }
            if line.hasPrefix("diff --git ") {
                let comps = line.split(separator: " ")
                if comps.count >= 4 {
                    let bPart = String(comps[3])
                    path = bPart.hasPrefix("b/") ? String(bPart.dropFirst(2)) : bPart
                }
                continue
            }
            if line.hasPrefix("--- ") {
                let raw = String(line.dropFirst(4))
                if raw != "/dev/null" {
                    let cleaned = raw.hasPrefix("a/") ? String(raw.dropFirst(2)) : raw
                    if path.isEmpty { path = cleaned.components(separatedBy: "\t").first ?? cleaned }
                    leftLabel = raw
                } else {
                    leftLabel = L("（新增文件）")
                }
                continue
            }
            if line.hasPrefix("+++ ") {
                let raw = String(line.dropFirst(4))
                if raw != "/dev/null" {
                    let cleaned = raw.hasPrefix("b/") ? String(raw.dropFirst(2)) : raw
                    if path.isEmpty { path = cleaned.components(separatedBy: "\t").first ?? cleaned }
                    rightLabel = raw
                } else {
                    rightLabel = L("（已删除文件）")
                }
                continue
            }
            if line.hasPrefix("Binary files ") || line.hasPrefix("Cannot display: file marked as a binary type") {
                flushPending()
                rows.append(DiffRow(leftLine: nil, leftText: line, rightLine: nil, rightText: line, kind: .info))
                continue
            }
            if line.hasPrefix("@@ ") {
                flushPending()
                if let parsed = parseHunkHeader(line) {
                    leftNo = parsed.leftStart
                    rightNo = parsed.rightStart
                }
                inHunk = true
                continue
            }
            guard inHunk else { continue }
            if line.hasPrefix("\\ No newline at end of file") { continue }
            if line.hasPrefix("-") {
                pendingDeleted.append((leftNo, String(line.dropFirst())))
                leftNo += 1
                deletions += 1
            } else if line.hasPrefix("+") {
                pendingAdded.append((rightNo, String(line.dropFirst())))
                rightNo += 1
                additions += 1
            } else if line.hasPrefix(" ") {
                flushPending()
                let text = String(line.dropFirst())
                rows.append(DiffRow(leftLine: leftNo, leftText: text, rightLine: rightNo, rightText: text, kind: .unchanged))
                leftNo += 1
                rightNo += 1
            }
        }
        flushPending()
        guard !path.isEmpty || !rows.isEmpty else { return nil }
        return FileDiffDocument(
            path: path.isEmpty ? L("差异") : path,
            leftTitle: leftLabel,
            rightTitle: rightLabel,
            rows: rows,
            additions: additions,
            deletions: deletions,
            rawPatch: section
        )
    }

    private static func parseHunkHeader(_ line: String) -> (leftStart: Int, rightStart: Int)? {
        // @@ -12,7 +12,9 @@ ...
        let parts = line.split(separator: " ")
        guard parts.count >= 3 else { return nil }
        let leftRaw = parts[1].dropFirst().split(separator: ",").first.flatMap { Int($0) } ?? 1
        let rightRaw = parts[2].dropFirst().split(separator: ",").first.flatMap { Int($0) } ?? 1
        return (leftRaw, rightRaw)
    }
}

// MARK: - VS Code 风格冲突标记解析与合并引擎

enum ConflictResolution: Equatable {
    case unresolved
    case acceptCurrent
    case acceptIncoming
    case acceptBothCurrentFirst
    case acceptBothIncomingFirst
}

struct ConflictHunk: Equatable {
    let index: Int
    let startLine: Int
    let currentLabel: String
    let incomingLabel: String
    let currentLines: [String]
    let baseLines: [String]?
    let incomingLines: [String]
    var resolution: ConflictResolution = .unresolved

    func resolvedLines() -> [String] {
        switch resolution {
        case .unresolved:
            var raw: [String] = ["<<<<<<< \(currentLabel)"]
            raw.append(contentsOf: currentLines)
            if let baseLines {
                raw.append("||||||| base")
                raw.append(contentsOf: baseLines)
            }
            raw.append("=======")
            raw.append(contentsOf: incomingLines)
            raw.append(">>>>>>> \(incomingLabel)")
            return raw
        case .acceptCurrent:
            return currentLines
        case .acceptIncoming:
            return incomingLines
        case .acceptBothCurrentFirst:
            return currentLines + incomingLines
        case .acceptBothIncomingFirst:
            return incomingLines + currentLines
        }
    }
}

struct ConflictDocument {
    enum Segment: Equatable {
        case common([String])
        case conflict(Int) // index into hunks
    }

    let segments: [Segment]
    var hunks: [ConflictHunk]

    static func parse(_ content: String) -> ConflictDocument {
        let lines = content.components(separatedBy: "\n")
        var segments: [Segment] = []
        var hunks: [ConflictHunk] = []
        var common: [String] = []

        var i = 0
        while i < lines.count {
            let line = lines[i]
            if line.hasPrefix("<<<<<<<") {
                if !common.isEmpty {
                    segments.append(.common(common))
                    common.removeAll(keepingCapacity: true)
                }
                let startLine = i + 1
                let currentLabel = String(line.dropFirst(7)).trimmingCharacters(in: .whitespaces)
                var currentLines: [String] = []
                var baseLines: [String]? = nil
                var incomingLines: [String] = []
                var incomingLabel = ""
                var phase = 0 // 0=current, 1=base, 2=incoming
                var closed = false
                i += 1
                while i < lines.count {
                    let cur = lines[i]
                    if phase == 0, cur.hasPrefix("|||||||") {
                        baseLines = []
                        phase = 1
                    } else if phase < 2, cur.hasPrefix("=======") {
                        phase = 2
                    } else if phase == 2, cur.hasPrefix(">>>>>>>") {
                        incomingLabel = String(cur.dropFirst(7)).trimmingCharacters(in: .whitespaces)
                        closed = true
                        i += 1
                        break
                    } else {
                        if phase == 0 { currentLines.append(cur) }
                        else if phase == 1 { baseLines?.append(cur) }
                        else { incomingLines.append(cur) }
                    }
                    i += 1
                }
                if closed {
                    let idx = hunks.count
                    hunks.append(ConflictHunk(
                        index: idx,
                        startLine: startLine,
                        currentLabel: currentLabel.isEmpty ? "HEAD" : currentLabel,
                        incomingLabel: incomingLabel.isEmpty ? "Incoming" : incomingLabel,
                        currentLines: currentLines,
                        baseLines: baseLines,
                        incomingLines: incomingLines
                    ))
                    segments.append(.conflict(idx))
                } else {
                    common.append(line)
                    common.append(contentsOf: currentLines)
                    if let baseLines { common.append(contentsOf: baseLines) }
                    common.append(contentsOf: incomingLines)
                }
            } else {
                common.append(line)
                i += 1
            }
        }
        if !common.isEmpty { segments.append(.common(common)) }
        return ConflictDocument(segments: segments, hunks: hunks)
    }

    func renderResult() -> String {
        var out: [String] = []
        for seg in segments {
            switch seg {
            case .common(let lines): out.append(contentsOf: lines)
            case .conflict(let idx): out.append(contentsOf: hunks[idx].resolvedLines())
            }
        }
        return out.joined(separator: "\n")
    }

    /// 供冲突解决器上方左右双栏同步展示（左：当前更改，右：传入更改，自动补齐对齐行）。
    func alignedComparisonRows() -> [DiffRow] {
        var rows: [DiffRow] = []
        var leftNo = 1
        var rightNo = 1
        for seg in segments {
            switch seg {
            case .common(let lines):
                for line in lines {
                    rows.append(DiffRow(leftLine: leftNo, leftText: line, rightLine: rightNo, rightText: line, kind: .unchanged))
                    leftNo += 1
                    rightNo += 1
                }
            case .conflict(let idx):
                let hunk = hunks[idx]
                rows.append(DiffRow(
                    leftLine: nil,
                    leftText: "── 冲突 #\(idx + 1) · 当前 (\(hunk.currentLabel)) ──",
                    rightLine: nil,
                    rightText: "── 冲突 #\(idx + 1) · 传入 (\(hunk.incomingLabel)) ──",
                    kind: .info
                ))
                let count = max(hunk.currentLines.count, hunk.incomingLines.count)
                for k in 0..<max(1, count) {
                    let hasL = k < hunk.currentLines.count
                    let hasR = k < hunk.incomingLines.count
                    rows.append(DiffRow(
                        leftLine: hasL ? leftNo : nil,
                        leftText: hasL ? hunk.currentLines[k] : "",
                        rightLine: hasR ? rightNo : nil,
                        rightText: hasR ? hunk.incomingLines[k] : "",
                        kind: (hasL && hasR) ? .modified : (hasL ? .deleted : .added)
                    ))
                    if hasL { leftNo += 1 }
                    if hasR { rightNo += 1 }
                }
            }
        }
        return rows
    }

    var unresolvedCount: Int {
        hunks.filter { $0.resolution == .unresolved }.count
    }

    static func containsConflictMarkers(_ text: String) -> Bool {
        text.contains("<<<<<<<") && text.contains("=======") && text.contains(">>>>>>>")
    }
}

struct VersionedChange {
    let path: String
    let previousPath: String?
    let primary: String
    let secondary: String
    let conflicted: Bool

    var isGitStaged: Bool { !conflicted && primary != " " && primary != "?" && primary != "!" }

    var canCommitSVN: Bool {
        !conflicted && (["added", "deleted", "modified", "replaced"].contains(primary) || secondary == "modified")
    }

    var targetPaths: [String] { [path] + (previousPath.map { [$0] } ?? []) }

    func displayStatus(kind: VersionControlKind) -> String {
        if conflicted { return L("冲突") }
        if kind == .git {
            if primary == "?" { return L("未跟踪") }
            if primary != " " && secondary != " " { return "\(primary) / \(secondary)" }
            return primary == " " ? "– / \(secondary)" : "\(primary) / –"
        }
        switch primary {
        case "added": return L("新增")
        case "deleted": return L("已删除")
        case "replaced": return L("替换")
        case "unversioned": return L("未跟踪")
        case "missing": return L("缺失")
        case "modified": return L("已修改")
        case "normal" where secondary == "modified": return L("属性已修改")
        default: return primary
        }
    }

    static func gitChanges(_ data: Data) -> [VersionedChange] {
        var entries = data.split(separator: 0).makeIterator()
        var result: [VersionedChange] = []
        while let record = entries.next() {
            let text = String(decoding: record, as: UTF8.self)
            guard text.count >= 4 else { continue }
            let primary = String(text.prefix(1))
            let secondary = String(text.dropFirst().prefix(1))
            let hasPrevious = ["R", "C"].contains(primary) || ["R", "C"].contains(secondary)
            let previous = hasPrevious ? entries.next().map { String(decoding: $0, as: UTF8.self) } : nil
            let conflicted = ["DD", "AU", "UD", "UA", "DU", "AA", "UU"].contains(primary + secondary)
            result.append(VersionedChange(path: String(text.dropFirst(3)), previousPath: previous,
                                         primary: primary, secondary: secondary, conflicted: conflicted))
        }
        return result
    }

    static func svnChanges(_ data: Data) throws -> [VersionedChange] {
        let document = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
        return try document.nodes(forXPath: "//entry").compactMap { node in
            guard let entry = node as? XMLElement, let path = entry.attribute(forName: "path")?.stringValue,
                  let status = entry.elements(forName: "wc-status").first,
                  let item = status.attribute(forName: "item")?.stringValue else { return nil }
            let props = status.attribute(forName: "props")?.stringValue ?? ""
            let conflicted = item == "conflicted" || props == "conflicted"
                || status.attribute(forName: "tree-conflicted")?.stringValue == "true"
            return VersionedChange(path: path, previousPath: nil, primary: item,
                                   secondary: props, conflicted: conflicted)
        }
    }
}

struct VersionControlOutput {
    let data: Data
    let diagnostics: String

    var text: String { String(decoding: data, as: UTF8.self) }
    var combined: String { [text, diagnostics].filter { !$0.isEmpty }.joined(separator: "\n") }
}

struct VersionControlError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

enum VersionControlCommand {
    /// 同一进程内的版本控制操作按顺序执行，避免多个窗口并发修改暂存区或工作副本。
    static let queue = DispatchQueue(label: "xspace.versionControl", qos: .userInitiated)

    static func run(_ kind: VersionControlKind, directory: URL, arguments: [String]) throws -> VersionControlOutput {
        let fileManager = FileManager.default
        var environment = ProcessInfo.processInfo.environment
        let search = ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin", "/usr/bin"]
            + (environment["PATH"] ?? "").split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
        let path = search.map { $0 + "/" + kind.executableName }.first { fileManager.isExecutableFile(atPath: $0) }
        guard let path else {
            throw VersionControlError(message: L("找不到 \(kind.rawValue) 命令行工具。"))
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.currentDirectoryURL = directory
        process.arguments = (kind == .git ? ["--no-pager", "--literal-pathspecs"] : ["--non-interactive"]) + arguments
        for key in ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR",
                    "GIT_OBJECT_DIRECTORY", "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_PREFIX"] {
            environment.removeValue(forKey: key)
        }
        environment["PATH"] = search.joined(separator: ":")
        environment["GIT_TERMINAL_PROMPT"] = "0"
        process.environment = environment
        process.standardInput = FileHandle.nullDevice

        // stdout 保持机器可读，stderr 写入独立文件，避免两个管道因缓冲区写满互相等待。
        let scratch = fileManager.temporaryDirectory.appendingPathComponent("XSpaceVCS-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fileManager.removeItem(at: scratch) }
        let errors = scratch.appendingPathComponent("stderr")
        guard fileManager.createFile(atPath: errors.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let errorFile = try FileHandle(forWritingTo: errors)
        defer { try? errorFile.close() }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = errorFile

        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let diagnostics = (try? String(contentsOf: errors, encoding: .utf8)) ?? ""
        let result = VersionControlOutput(data: data, diagnostics: diagnostics)
        guard process.terminationStatus == 0 else {
            let detail = result.combined.trimmingCharacters(in: .whitespacesAndNewlines)
            let exitCode = process.terminationStatus
            throw VersionControlError(message: detail.isEmpty ? L("命令已退出（状态码 \(exitCode)）。") : detail)
        }
        return result
    }
}
