import Foundation

/// The link that puts the app's command line tool on the user's PATH, for those who did not install with Homebrew.
/// It goes in the home folder, so no password is needed.
public enum CommandLineLink {
    public static var location: URL { Paths.home(".local/bin/tidymac") }
    private static let inside = "TidyMac.app/Contents/Helpers/tidymac"

    public enum State: Equatable, Sendable {
        /// This copy has no tool, or runs from a place that will not last, such as a disk image.
        case unavailable
        case absent
        case installed
        /// A link to the tool of a TidyMac that is somewhere else.
        case elsewhere
        /// Something that is not ours has the name; it stays.
        case occupied
    }

    public static func tool(in bundle: URL = Bundle.main.bundleURL, fm: FileManager = .default) -> URL? {
        let tool = bundle.appendingPathComponent("Contents/Helpers/tidymac")
        let path = tool.path
        guard fm.isExecutableFile(atPath: path), !path.hasPrefix("/Volumes/"), !path.contains("/AppTranslocation/") else { return nil }
        return tool
    }

    public static func state(tool: URL? = tool(), link: URL = location, fm: FileManager = .default) -> State {
        guard let tool else { return .unavailable }
        guard let destination = try? fm.destinationOfSymbolicLink(atPath: link.path) else {
            return fm.fileExists(atPath: link.path) ? .occupied : .absent
        }
        if destination == tool.path { return .installed }
        return destination.hasSuffix("/" + inside) ? .elsewhere : .occupied
    }

    public struct Occupied: LocalizedError {
        public var errorDescription: String? {
            String(localized: "Something else is already named tidymac there. It was left as it is.")
        }
    }

    /// Makes the link. The only thing it replaces is an older link to a TidyMac's tool.
    public static func install(tool: URL? = tool(), link: URL = location, fm: FileManager = .default) throws {
        guard let tool else { return }
        switch state(tool: tool, link: link, fm: fm) {
        case .installed, .unavailable: return
        case .occupied: throw Occupied()
        case .elsewhere: try fm.removeItem(at: link)
        case .absent: try fm.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try fm.createSymbolicLink(at: link, withDestinationURL: tool)
    }
}
