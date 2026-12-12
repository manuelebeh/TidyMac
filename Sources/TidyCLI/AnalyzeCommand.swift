import ArgumentParser
import Foundation
import TidyCore

/// What takes the space in a folder: the app's Storage Map, as text.
struct AnalyzeReport: Encodable {
    struct Entry: Encodable {
        let path: String
        let sizeBytes: Int64
        let folder: Bool
        /// What it holds that is counted for another item, whose name came first (other names, APFS clones).
        let sharedBytes: Int64
        /// Why it takes the room it does, when that is known.
        @Nullable var reason: String?
        /// What the tool that keeps it offers to shrink it.
        @Nullable var command: String?
        /// The biggest items inside, down to the depth asked for.
        let children: [Entry]
        /// How many smaller items are not listed.
        let more: Int
    }

    struct Culprit: Encodable {
        let path: String
        let sizeBytes: Int64
        /// Its part of the folder analyzed, from 0 to 1.
        let share: Double
    }

    let schemaVersion = Output.schemaVersion
    let command = "analyze"
    @Nullable var version: String?
    let path: String
    let scanStatus: String
    let fullDiskAccess: Bool
    let totalBytes: Int64
    let entries: [Entry]
    let more: Int
    /// Follows what holds more than half of its folder, as deep as that goes. null when nothing does.
    @Nullable var culprit: Culprit?
    /// Folders directly inside that could not be read: their size is missing.
    let unreadable: [String]
    /// Folders directly inside whose read stopped, as it does while macOS asks for permission in a window: their size is
    /// missing. Allow the terminal, then run the command again.
    let waitingForPermission: [String]
    /// Folders directly inside that have unreadable parts: their size is what could be read.
    let partlyReadable: [String]

    /// Folders that make one thing: pointing inside one would not help anybody.
    static let wholes = ClutterEngine.generatedFolders.union([".git"])

    static func make(_ root: URL, depth: Int, top: Int, fullDiskAccess: Bool, version: String?,
                     progress: (String) -> Void = { _ in }) async -> AnalyzeReport {
        progress(Paths.abbreviate(root))
        let nodes = await SpaceLens.children(of: root)
        let total = nodes.reduce(0) { $0 + $1.size }
        func paths(_ state: SpaceNode.State) -> [String] { nodes.filter { $0.state == state }.map(\.url.path).sorted() }
        let unreadable = paths(.unreadable), waiting = paths(.waitingForPermission), partly = paths(.partial)
        return AnalyzeReport(
            version: version, path: root.path, scanStatus: fullDiskAccess && unreadable.isEmpty && waiting.isEmpty ? "complete" : "partial",
            fullDiskAccess: fullDiskAccess, totalBytes: total,
            entries: await entries(nodes, depth: depth, top: top, progress: progress), more: max(nodes.count - top, 0),
            culprit: await culprit(nodes, total: total), unreadable: unreadable,
            waitingForPermission: waiting, partlyReadable: partly)
    }

    private static func entries(_ nodes: [SpaceNode], depth: Int, top: Int, progress: (String) -> Void) async -> [Entry] {
        var entries: [Entry] = []
        for node in nodes.prefix(top) {
            var inside: [SpaceNode] = []
            if depth > 1, node.isDirectory {
                progress(Paths.abbreviate(node.url))
                inside = await SpaceLens.children(of: node.url)
            }
            let reason = SpaceLens.reason(for: node)
            entries.append(Entry(path: node.url.path, sizeBytes: node.size, folder: node.isDirectory, sharedBytes: node.sharedBytes,
                                 reason: reason?.text, command: reason?.command,
                                 children: await self.entries(inside, depth: depth - 1, top: top, progress: progress),
                                 more: max(inside.count - top, 0)))
        }
        return entries
    }

    private static func culprit(_ nodes: [SpaceNode], total: Int64) async -> Culprit? {
        var nodes = nodes, parent = total
        var found: SpaceNode?
        while let biggest = nodes.first, biggest.size > parent / 2 {
            found = biggest
            guard biggest.isDirectory, !wholes.contains(biggest.name) else { break }
            parent = biggest.size
            nodes = await SpaceLens.children(of: biggest.url)
        }
        return found.map { Culprit(path: $0.url.path, sizeBytes: $0.size, share: total > 0 ? Double($0.size) / Double(total) : 0) }
    }

    var text: String {
        var lines = ["\(FileSize.format(totalBytes)) in \(Output.plain(Paths.abbreviate(URL(fileURLWithPath: path))))"]
        func add(_ entries: [Entry], more: Int, indent: String) {
            for entry in entries {
                let name = URL(fileURLWithPath: entry.path).lastPathComponent + (entry.folder ? "/" : "")
                let shared = entry.sharedBytes > 0 ? " (\(FileSize.format(entry.sharedBytes)) shared, counted elsewhere)" : ""
                let why = entry.reason.map { "  · " + Output.plain($0) + (entry.command.map { " (" + Output.plain($0) + ")" } ?? "") } ?? ""
                lines.append(indent + FileSize.format(entry.sizeBytes) + "  " + Output.plain(name) + shared + why)
                add(entry.children, more: entry.more, indent: indent + "   ")
            }
            if more > 0 { lines.append(indent + "… \(more) smaller") }
        }
        add(entries, more: more, indent: "   ")
        if let culprit {
            lines.append("Mostly: \(Output.plain(Paths.abbreviate(URL(fileURLWithPath: culprit.path)))), "
                            + "\(FileSize.format(culprit.sizeBytes)), \(Int(culprit.share * 100))% of it")
        }
        if !unreadable.isEmpty {
            lines.append("Not readable, so not counted: "
                            + unreadable.map { Output.plain(Paths.abbreviate(URL(fileURLWithPath: $0))) }.joined(separator: ", "))
        }
        if !waitingForPermission.isEmpty {
            lines.append("Waiting for permission, so not counted: "
                            + waitingForPermission.map { Output.plain(Paths.abbreviate(URL(fileURLWithPath: $0))) }.joined(separator: ", ")
                            + ". Allow the terminal in the window macOS shows, then run this again.")
        }
        if !partlyReadable.isEmpty {
            lines.append("Partly not readable, so counted for what could be read: "
                            + partlyReadable.map { Output.plain(Paths.abbreviate(URL(fileURLWithPath: $0))) }.joined(separator: ", "))
        }
        if !fullDiskAccess {
            lines.append("Partial: this terminal has no Full Disk Access. See 'tidymac doctor'.")
        }
        return lines.joined(separator: "\n")
    }
}

struct AnalyzeCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "analyze",
        abstract: "What takes the space in a folder.",
        discussion: """
        Hidden items are counted. A file with several names is counted once, with the first folder by name that holds \
        it, and so is what APFS copies (clones) share. Volumes mounted inside the folder are left out.
        """)

    @Argument(help: ArgumentHelp("Default: your home folder.", valueName: "folder"), completion: .directory)
    var path: String?

    @Option(help: "How many levels to list, from 1 to 5.")
    var depth = 1

    @Option(help: "How many items to list in each folder.")
    var top = 20

    @Flag(help: "Print JSON.")
    var json = false

    func validate() throws {
        if let path { try Folder.validate(path) }
        if !(1...5).contains(depth) { throw ValidationError("--depth goes from 1 to 5.") }
        if top < 1 { throw ValidationError("--top is at least 1.") }
    }

    func run() async throws {
        let root = path.map(Folder.url) ?? Paths.home
        try Folder.requireReadable(root)
        let report = await AnalyzeReport.make(root, depth: depth, top: top, fullDiskAccess: Permissions.hasFullDiskAccess,
                                              version: ToolVersion.current) { Output.progress($0) }
        Output.show(json ? try Output.json(report) : report.text)
    }
}
