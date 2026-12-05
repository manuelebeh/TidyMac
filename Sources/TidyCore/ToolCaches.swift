import Darwin
import Foundation

/// Caches a tool can trim itself, keeping what projects still use. The command deletes for good, so it is only offered
/// on a folder the tool confirms, and only run while the tool is idle.
struct ToolCaches: Sendable {
    struct Tool: Sendable {
        let name: String
        let prune: [String]
        /// The arguments that make the tool print the folder it works on.
        let whereArguments: [String]
        /// That folder must be one of these, or inside one, relative to the home folder.
        let roots: [String]
        /// Names of the executables and scripts that mean the tool is at work.
        let processNames: Set<String>
    }

    static let all = [
        Tool(name: "pnpm", prune: ["store", "prune"], whereArguments: ["store", "path"],
             roots: ["Library/pnpm/store", ".pnpm-store", ".cache/pnpm", ".local/share/pnpm/store"],
             processNames: ["pnpm", "pnpm.cjs", "pnpm.mjs", "pnpm.js", "pnpx", "pnpx.cjs"]),
        Tool(name: "uv", prune: ["cache", "prune"], whereArguments: ["cache", "dir"],
             roots: [".cache/uv"], processNames: ["uv", "uvx"]),
    ]

    /// The tool's absolute path, or nil when it is not installed.
    var executable: @Sendable (String) -> String?
    /// What a program printed, or nil when it failed.
    var output: @Sendable (String, [String]) -> String?
    /// nil when the running processes could not be read.
    var isRunning: @Sendable (Tool) -> Bool?

    static let live = ToolCaches(
        executable: { name in
            (Shell.environment()["PATH"] ?? "").split(separator: ":").map { "\($0)/\(name)" }
                .first { FileManager.default.isExecutableFile(atPath: $0) }
        },
        output: { path, arguments in
            // pnpm writes a probe file where it is started: an app's own folder is the read-only root of the disk.
            let r = Shell.run(path, arguments, in: Paths.home, timeout: 20)
            return r.status == 0 ? r.output : nil
        },
        isRunning: { RunningProcesses.isRunning($0.processNames) })

    /// The folder `tool` says it works on, when it is one TidyMac knows to be its cache.
    func root(of tool: Tool, at path: String, home: URL) -> URL? {
        // Warnings share the output: the folder is the last line that is a path.
        guard let line = output(path, tool.whereArguments)?.split(whereSeparator: \.isNewline)
            .map({ $0.trimmingCharacters(in: .whitespaces) }).last(where: { $0.hasPrefix("/") }) else { return nil }
        let found = RemovalGuard.resolved(line)
        let known = tool.roots.contains {
            let root = RemovalGuard.resolved(home.appendingPathComponent($0).path)
            return found == root || found.hasPrefix(root + "/")
        }
        return known && FileManager.default.fileExists(atPath: found) ? URL(fileURLWithPath: found) : nil
    }

    /// Never preselected, and without a size: only the tool knows what nothing uses.
    func items(home: URL) -> [ResultItem] {
        Self.all.compactMap { tool in
            guard let path = executable(tool.name), let root = root(of: tool, at: path, home: home) else { return nil }
            let command = Command(path, tool.prune[0], tool.prune[1])
            return ResultItem(id: "prune:\(tool.name)", title: String(localized: "\(tool.name): remove unused packages"),
                              subtitle: String(localized: "Keeps what is still used. What is removed cannot be put back."),
                              action: .prune(command, tool: tool.name, root: root),
                              selectedByDefault: false, badge: String(localized: "Deleted for Good"))
        }
    }

    /// Why the prune must wait, or nil. Throws when the tool no longer works on the folder it did at the scan.
    func busy(_ name: String, command: Command, root: URL, home: URL) throws -> String? {
        guard let tool = Self.all.first(where: { $0.name == name }),
              self.root(of: tool, at: command.executable, home: home) == root else {
            throw Executor.Failure(String(localized: "Changed since the scan"))
        }
        return switch isRunning(tool) {
        case true?: String(localized: "\(name) is running. Try again once it is done.")
        case false?: nil
        case nil: String(localized: "Could not check whether something is using it")
        }
    }
}

extension RunningProcesses {
    /// Whether a process runs one of `names`, as its program or as the script given to it; nil when none can be read.
    static func isRunning(_ names: Set<String>) -> Bool? {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let found = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        var read = false
        for pid in pids.prefix(max(Int(found), 0)) where pid > 0 && pid != getpid() {
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { continue }
            read = true
            if matches(names, executable: String(cString: path), arguments: arguments(of: pid)) { return true }
        }
        return read ? false : nil
    }

    /// The first two arguments count: `node /path/pnpm.cjs`, or a program that renamed itself "pnpm install".
    static func matches(_ names: Set<String>, executable: String, arguments: [String]) -> Bool {
        func name(_ path: String) -> String { (path as NSString).lastPathComponent }
        if names.contains(name(executable)) { return true }
        return arguments.prefix(2).contains { argument in
            names.contains(name(argument)) || names.contains(String(argument.prefix { $0 != " " }))
        }
    }

    /// A process's argument list, empty when it cannot be read.
    static func arguments(of pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        let count = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        // The count, the program's path, padding zeros, then the arguments, each ended by a zero.
        var rest = buffer[MemoryLayout<Int32>.size..<size].drop { $0 != 0 }.drop { $0 == 0 }
        var out: [String] = []
        while out.count < count, !rest.isEmpty {
            let argument = rest.prefix { $0 != 0 }
            out.append(String(decoding: argument, as: UTF8.self))
            rest = rest.dropFirst(argument.count + 1)
        }
        return out
    }
}
