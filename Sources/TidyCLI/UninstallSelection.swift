import ArgumentParser
import Foundation
import TidyCore

/// Which of an app's leftovers `uninstall` takes. Pure, like `CleanPlan`: nothing here touches the disk.
struct UninstallSelection {
    enum Reason: String {
        /// Named with --keep.
        case kept
        /// The app would not tick it: shared data, or only a guess from the name.
        case notPreselected = "not_preselected"
        /// Would ask for the administrator password, which the command line never does.
        case administrator
        /// A safeguard refuses it: see the plan's `refused`.
        case refused

        var note: String {
            switch self {
            case .kept: "kept with --keep"
            case .notPreselected: "not ticked by the app. Add --include"
            case .administrator: "needs the administrator password. Use the app"
            case .refused: "refused by a safeguard"
            }
        }
    }

    struct Entry {
        let leftover: Leftover
        let skipped: Reason?
    }

    let entries: [Entry]

    var taken: [Leftover] { entries.filter { $0.skipped == nil }.map(\.leftover) }

    /// The leftovers as the plan should show them: ticked only when taken, and with the reason when not.
    var adjusted: [Leftover] {
        entries.map { entry in
            var leftover = entry.leftover
            leftover.selected = entry.skipped == nil
            if let reason = entry.skipped, leftover.note == nil || reason != .notPreselected { leftover.note = reason.note }
            return leftover
        }
    }

    static func path(_ argument: String) -> String { Folder.url((argument as NSString).expandingTildeInPath).path }

    /// A path that is not one of the app's leftovers is an error: a typo must not keep, or add, nothing quietly.
    static func make(_ leftovers: [Leftover], keep: [String], include: [String], home: URL = Paths.home) throws -> UninstallSelection {
        let keeping = Set(keep.map(path)), including = Set(include.map(path))
        let known = Set(leftovers.map { $0.url.standardizedFileURL.path })
        if let unknown = keeping.union(including).subtracting(known).sorted().first {
            throw ValidationError("'\(Output.plain(unknown))' is not one of the files the app lists. 'tidymac uninstall <app> --dry-run' lists them.")
        }
        if let both = keeping.intersection(including).sorted().first {
            throw ValidationError("'\(Output.plain(both))' is both kept and included.")
        }
        let entries = leftovers.map { leftover -> Entry in
            let path = leftover.url.standardizedFileURL.path
            let permanent = Executor.needsRoot(leftover.action)
            let reason: Reason? =
                keeping.contains(path) ? .kept
                : permanent ? .administrator
                : !leftover.action.paths.isEmpty && RemovalGuard.refusal(for: leftover.url, permanent: false, home: home) != nil ? .refused
                : !leftover.selected && !including.contains(path) ? .notPreselected
                : nil
            return Entry(leftover: leftover, skipped: reason)
        }
        return UninstallSelection(entries: entries)
    }
}
