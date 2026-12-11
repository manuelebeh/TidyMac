import ArgumentParser
import Foundation
import TidyCore

/// What `clean` would take out of a scan, and why it leaves the rest. Pure: nothing here reads or changes the disk,
/// so the rules that keep a script from removing too much are tested on their own.
struct CleanPlan {
    /// Why an item stays. The raw value is what the JSON says.
    enum Reason: String {
        /// Not ticked by the app, and not named with --item.
        case notPreselected = "not_preselected"
        /// "Check First" items need --include-review.
        case needsReview = "needs_include_review"
        /// What is deleted for good needs --permanent.
        case needsPermanent = "needs_permanent"
        /// Would ask for the administrator password, which the command line never does.
        case administrator
        /// Only the app does it: the item cannot go without someone choosing it there.
        case appOnly = "app_only"
        /// An open app is using its files.
        case appOpen = "app_open"

        var advice: String {
            switch self {
            case .notPreselected: "not ticked by the app. Name it with --item"
            case .needsReview: "Check First. Add --include-review"
            case .needsPermanent: "deleted for good. Add --permanent"
            case .administrator: "needs the administrator password. Use the app"
            case .appOnly: "only the app does this one"
            case .appOpen: "an open app uses it. Quit the app first"
            }
        }
    }

    struct Entry {
        let item: ResultItem
        /// Nil when the item is taken.
        let skipped: Reason?
        /// The open apps behind `appOpen`.
        var apps: [String] = []
    }

    let entries: [Entry]

    var taken: [ResultItem] { entries.filter { $0.skipped == nil }.map(\.item) }
    var left: [Entry] { entries.filter { $0.skipped != nil } }
    var takenBytes: Int64 { taken.reduce(0) { $0 + ($1.size ?? 0) } }

    /// `only` is the ids given with --item: an item named there is taken even when the app would not tick it, as
    /// long as everything else allows it. An id that no item has is an error: a typo must not clean nothing quietly.
    static func make(_ groups: [ResultGroup], includeReview: Bool, permanent: Bool, only: Set<String>? = nil,
                     open: [AppTerminator.App] = []) throws -> CleanPlan {
        // What only opens something is not cleaning.
        let items = groups.flatMap(\.items).filter { !$0.isInformation && !$0.action.isOpen }
        if let only {
            let unknown = only.subtracting(items.map(\.id)).sorted()
            if !unknown.isEmpty {
                throw ValidationError("No item '\(Output.plain(unknown[0]))' in this scan. 'tidymac clean --dry-run --json' lists the ids.")
            }
        }
        let entries = items.compactMap { item -> Entry? in
            let named = only?.contains(item.id) == true
            if only != nil, !named { return nil }
            let apps = AppTerminator.related(to: AppTerminator.removedURLs([item]), among: open)
            return Entry(item: item, skipped: reason(for: item, named: named, includeReview: includeReview, permanent: permanent,
                                                     appOpen: !apps.isEmpty),
                         apps: apps.map(\.name).sorted())
        }
        return CleanPlan(entries: entries)
    }

    /// The first thing that keeps an item from being taken, in the order a person would fix it.
    static func reason(for item: ResultItem, named: Bool, includeReview: Bool, permanent: Bool, appOpen: Bool) -> Reason? {
        if !named && !item.selectedByDefault { return .notPreselected }
        // A tool that trims its own cache is never ticked by a group: it takes naming it.
        let isPrune: Bool = if case .prune = item.action { true } else { false }
        if !Automations.runsUnattended(item.action) && !(isPrune && named) {
            // A Trash item that only root can delete falls back to the password prompt.
            let needsPassword: Bool = if case .delete = item.action { true } else { Executor.needsRoot(item.action) }
            return needsPassword ? .administrator : .appOnly
        }
        if item.level == .review && !includeReview { return .needsReview }
        if item.removal == .delete && !permanent { return .needsPermanent }
        if appOpen { return .appOpen }
        return nil
    }
}

extension ItemAction {
    var isOpen: Bool { if case .open = self { true } else { false } }
}
