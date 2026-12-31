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
