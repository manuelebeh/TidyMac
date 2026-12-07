import ArgumentParser
import Foundation
import TidyCore

/// Prints one command's groups, less what the app was told to ignore.
private func report(_ command: String, _ groups: [ResultGroup], since start: Date, json: Bool) throws {
    let report = ScanReport(command: command, groups: IgnoreList.apply(groups), fullDiskAccess: Permissions.hasFullDiskAccess,
                            duration: Date().timeIntervalSince(start), version: ToolVersion.current)
    Output.show(json ? try Output.json(report) : report.text)
}

struct LargeCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "large",
        abstract: "The biggest files in a folder.",
        discussion: """
        Looks at your own files, as the app's Declutter does: hidden files, ~/Library, source repositories and build \
        folders are left out. At most 300 files are listed.
        """)

    @Argument(help: ArgumentHelp("Default: your home folder.", valueName: "folder"), completion: .directory)
    var path: String?

    @Option(help: "The smallest file to list, such as 500M or 2G.")
    var minSize = ByteSize(bytes: 50_000_000)

    @Option(help: ArgumentHelp("Only files not opened for this long, such as 30d, 6m or 1y.", valueName: "age"))
    var unused: Age?

    @Flag(help: "Print JSON.")
    var json = false

    func validate() throws {
        if let path { try Folder.validate(path) }
    }

    func run() throws {
        let root = path.map(Folder.url) ?? Paths.home
        try Folder.requireReadable(root)
        let start = Date()
        Output.progress(Paths.abbreviate(root))
        var files = ClutterEngine.index(root)
        if let unused {
            let cutoff = start.addingTimeInterval(-unused.seconds)
            files = files.filter { ClutterEngine.lastOpened($0) < cutoff }
        }
        let found = ClutterEngine.largeAndOld(files, minSize: minSize.bytes)
        // The app's description names its own size limit.
        let group = ResultGroup(id: found.id, title: found.title,
                                description: "Files of at least \(FileSize.format(minSize.bytes)), the biggest first.",
                                symbol: found.symbol, items: found.items)
        try report("large", [group], since: start, json: json)
    }
}

struct DuplicatesCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "duplicates",
        abstract: "Identical copies of the same file in a folder.",
        discussion: """
        The most recent copy of each is kept and the others listed. Hidden files, ~/Library, source repositories and \
        build folders are left out.
        """)

    @Argument(help: ArgumentHelp("Default: your home folder.", valueName: "folder"), completion: .directory)
    var path: String?

    @Option(help: "The smallest file to compare, such as 100K or 5M.")
    var minSize = ByteSize(bytes: 100_000)

    @Flag(help: "Print JSON.")
    var json = false

    func validate() throws {
        if let path { try Folder.validate(path) }
    }

    func run() throws {
        let root = path.map(Folder.url) ?? Paths.home
        try Folder.requireReadable(root)
        let start = Date()
        Output.progress(Paths.abbreviate(root))
        let group = ClutterEngine.duplicates(ClutterEngine.index(root), minSize: minSize.bytes)
        try report("duplicates", [group], since: start, json: json)
    }
}

struct LeftoversCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "leftovers",
                                                    abstract: "Support files of apps that are no longer installed.")

    @Flag(help: "Print JSON.")
    var json = false

    func run() async throws {
        let start = Date()
        let groups = await ApplicationsEngine(updates: .off).scan { Output.progress($0) }
        try report("leftovers", groups.filter { $0.id == "leftovers" }, since: start, json: json)
    }
}
