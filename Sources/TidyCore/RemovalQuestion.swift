import Foundation

extension ItemAction {
    /// Whether History can bring back what this removes. Nil when nothing is lost here: a file that stays in iCloud, a
    /// login item to add again, something only opened. Every action is named, so that a new one has to be placed.
    public var canBePutBack: Bool? {
        switch self {
        case .trash, .trashFiles, .trashDuplicate, .removeLaunchItem(_, admin: false): true
        // A command says nothing about what it takes, even when it was not measured.
        case .delete, .deleteFiles, .adminDelete, .homebrewUninstall, .deleteSnapshot, .prune, .run, .removeLaunchItem(_, admin: true): false
        case .evict, .removeLoginItem, .open: nil
        }
    }
}

/// What the question before a removal may promise.
public struct RemovalQuestion: Sendable {
    public enum Promise: Sendable { case everythingComesBack, nothingComesBack, someComesBack }

    /// Goes to the Trash.
    public let moved: [ResultItem]
    /// Is gone for good.
    public let gone: [ResultItem]
    public let promise: Promise

    public init(_ items: [ResultItem]) {
        moved = items.filter { $0.action.canBePutBack == true }
        gone = items.filter { $0.action.canBePutBack == false }
        promise = moved.count == items.count ? .everythingComesBack : gone.count == items.count ? .nothingComesBack : .someComesBack
    }
}
