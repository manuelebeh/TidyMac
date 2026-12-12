import ArgumentParser
import Foundation
import TidyCore

/// The app's ignore list. `add` and `remove` are the only things tidymac changes.
struct IgnoreCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "ignore",
        abstract: "The list of what scans leave out, shared with the app.",
        discussion: "Give a file or folder, or the 'id' a scan prints in its JSON.",
        subcommands: [List.self, Add.self, Remove.self],
        defaultSubcommand: List.self)

    struct Listing: TextReport {
        struct Item: Encodable {
            let id: String
            let title: String
            @Nullable var subtitle: String?
            let section: String
        }

        let schemaVersion = Output.schemaVersion
        let command = "ignore_list"
        @Nullable var version: String?
        let items: [Item]

        static func make(_ entries: [IgnoreList.Entry], version: String?) -> Listing {
            Listing(version: version, items: entries.map {
                Item(id: $0.id, title: $0.title, subtitle: $0.subtitle, section: $0.section.rawValue)
            })
        }

        func text(_ paint: Paint) -> String {
            items.isEmpty ? paint.dim("Nothing is ignored.") : items.map { Output.plain($0.id) }.joined(separator: "\n")
        }
    }

    /// Where the app keeps the list.
    static var appDefaults: UserDefaults {
        UserDefaults(suiteName: BundleMigration.bundleID) ?? .standard
    }

    /// What a scan would call it: a file or folder goes by its full path, other items by an id such as "task:dns".
    static func id(_ argument: String) -> String {
        if argument.hasPrefix("/") || argument.hasPrefix("~") || !argument.contains(":") {
            return Folder.url((argument as NSString).expandingTildeInPath).path
        }
        return argument
    }

    static func add(_ arguments: [String], to defaults: UserDefaults) throws -> [String] {
        let items = try arguments.map { argument -> ResultItem in
            let id = id(argument)
            guard id.hasPrefix("/") else { return ResultItem(id: id, title: id, action: .open(URL(fileURLWithPath: "/"))) }
            // A mistyped path would sit in the list and hide nothing.
            guard FileManager.default.fileExists(atPath: id) else { throw ValidationError("Nothing at '\(argument)'.") }
            let url = URL(fileURLWithPath: id)
            return ResultItem(id: id, title: url.lastPathComponent, subtitle: Paths.abbreviate(url.deletingLastPathComponent()),
                              url: url, action: .open(url))
        }
        IgnoreList.add(items, defaults: defaults)
        return items.map(\.id)
    }

    /// Returns what was taken off the list; nil when one of the arguments is not on it, and then nothing changes.
    static func remove(_ arguments: [String], from defaults: UserDefaults) -> [String]? {
        let listed = Set(IgnoreList.entries(defaults: defaults).map(\.id))
        let ids = arguments.map { listed.contains($0) ? $0 : id($0) }
        guard ids.allSatisfy(listed.contains) else { return nil }
        IgnoreList.remove(Set(ids), defaults: defaults)
        return ids
    }

    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Show the list.")

        @Flag(help: "Print JSON.")
        var json = false

        func run() throws {
            let listing = Listing.make(IgnoreList.entries(), version: ToolVersion.current)
            try Output.show(listing, json: json)
        }
    }

    struct Add: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Leave something out of scans from now on.")

        @Argument(help: "Files, folders or item ids.", completion: .file())
        var items: [String]

        func run() throws {
            for id in try IgnoreCommand.add(items, to: IgnoreCommand.appDefaults) {
                Output.show("Ignored " + Output.plain(id))
            }
        }
    }

    struct Remove: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Let scans show something again.")

        @Argument(help: "Files, folders or item ids, as 'ignore list' prints them.", completion: .file())
        var items: [String]

        func run() throws {
            guard let removed = IgnoreCommand.remove(items, from: IgnoreCommand.appDefaults) else {
                Output.error("Not on the ignore list. Nothing was changed. See 'tidymac ignore list'.")
                throw ExitCode.failure
            }
            for id in removed { Output.show("No longer ignored: " + Output.plain(id)) }
        }
    }
}
