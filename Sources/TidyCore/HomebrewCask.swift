import Foundation

/// An app Homebrew installed as a cask, read from the Caskroom: no `brew` process runs to find out.
public struct HomebrewCask: Hashable, Sendable {
    public let token: String
    /// `/opt/homebrew` on Apple silicon, `/usr/local` on Intel.
    public let prefix: URL

    public static let defaultPrefixes = [URL(fileURLWithPath: "/opt/homebrew"), URL(fileURLWithPath: "/usr/local")]

    /// The cask whose app link points at `app`. A cask that installed several apps is never an answer:
    /// `brew uninstall` would remove them all.
    public static func owner(of app: URL, prefixes: [URL] = defaultPrefixes, fm: FileManager = .default) -> HomebrewCask? {
        let wanted = app.standardizedFileURL.path
        let kids = { (u: URL) in (try? fm.contentsOfDirectory(atPath: u.path))?.filter { !$0.hasPrefix(".") } ?? [] }
        for prefix in prefixes where fm.isExecutableFile(atPath: prefix.appendingPathComponent("bin/brew").path) {
            let caskroom = prefix.appendingPathComponent("Caskroom")
            // The token reaches `brew`'s arguments, so a folder that could read as an option or a path is skipped.
            for token in kids(caskroom).sorted() where token.range(of: #"^[a-z0-9][a-z0-9@._+-]*$"#, options: .regularExpression) != nil {
                let cask = caskroom.appendingPathComponent(token)
                let apps = Set(kids(cask).flatMap { appLinks(in: cask.appendingPathComponent($0), depth: 2, fm: fm) })
                if apps == [wanted] { return HomebrewCask(token: token, prefix: prefix) }
            }
        }
        return nil
    }

    /// Where the `.app` links in a version folder point, when something is there. One folder down covers
    /// a `.localized` or vendor folder around the app.
    private static func appLinks(in folder: URL, depth: Int, fm: FileManager) -> [String] {
        guard depth > 0 else { return [] }
        return ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }.flatMap { name -> [String] in
            let entry = folder.appendingPathComponent(name)
            if let destination = try? fm.destinationOfSymbolicLink(atPath: entry.path) {
                let target = URL(fileURLWithPath: destination, relativeTo: folder).standardizedFileURL
                return target.pathExtension == "app" && fm.fileExists(atPath: target.path) ? [target.path] : []
            }
            return name.hasSuffix(".app") ? [] : appLinks(in: entry, depth: depth - 1, fm: fm)
        }
    }

    private func brew(_ arguments: [String], timeout: TimeInterval?) -> Shell.Result {
        Shell.run("/usr/bin/env", ["HOMEBREW_NO_AUTO_UPDATE=1", "HOMEBREW_NO_ANALYTICS=1", "HOMEBREW_NO_ENV_HINTS=1",
                                   prefix.appendingPathComponent("bin/brew").path] + arguments, timeout: timeout)
    }

    /// `brew uninstall --cask`, never with `--zap` or `--force`, then drops the cask's cached download. Only the
    /// Executor calls this.
    func uninstall() -> Shell.Result {
        let result = brew(["uninstall", "--cask", token], timeout: nil)
        if result.status == 0 { _ = brew(["cleanup", "--scrub", token], timeout: 120) }
        return result
    }
}
