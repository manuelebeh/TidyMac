import Foundation
import TidyCore

/// The tool ships inside the app and has its version.
enum ToolVersion {
    static let current = Bundle.main.executableURL.flatMap(read(beside:))

    /// Reads `Contents/Info.plist` for a tool in `Contents/Helpers`, also when started through a link such as the one
    /// Homebrew makes. nil for a build outside the app.
    static func read(beside executable: URL) -> String? {
        let folder = executable.resolvingSymlinksInPath().deletingLastPathComponent()
        guard folder.lastPathComponent == "Helpers",
              let data = try? Data(contentsOf: folder.deletingLastPathComponent().appendingPathComponent("Info.plist")),
              let info = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              info["CFBundleIdentifier"] as? String == BundleMigration.bundleID else { return nil }
        return info["CFBundleShortVersionString"] as? String
    }
}
