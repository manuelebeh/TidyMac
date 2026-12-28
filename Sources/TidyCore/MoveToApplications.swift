import Foundation

/// "Move to Applications folder" on first launch. Running from Downloads or a disk image breaks
/// Open at Login and updates, so TidyMac copies itself to /Applications and relaunches from there.
public enum MoveToApplications {
    public static let declinedKey = "TidyMac.moveToApplicationsDeclined"

    public static func shouldOffer(bundle: URL, home: URL = Paths.home, defaults: UserDefaults = .standard) -> Bool {
        guard bundle.pathExtension == "app", !defaults.bool(forKey: declinedKey) else { return false }
        let path = bundle.standardizedFileURL.resolvingSymlinksInPath().path
        let homeApps = home.appendingPathComponent("Applications").standardizedFileURL.path
        return !path.hasPrefix("/Applications/") && !path.hasPrefix(homeApps + "/")
    }

    public enum Failure: Error { case needsAdministrator }

    /// `move`, through the administrator prompt when /Applications cannot be written. For the window: copying the app takes
    /// a moment and the prompt stays open for as long as the person needs, so neither is waited for on the main thread.
    @discardableResult
    public static func install(_ bundle: URL, to applications: URL = URL(fileURLWithPath: "/Applications"),
                               trash: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
                               asAdministrator: @escaping @Sendable (URL, URL) throws -> URL = { try moveAsAdministrator($0, to: $1) }) async throws -> URL {
        try await Cancellation.offload(stopsReaders: false) {
            Result {
                do { return try move(bundle, to: applications, trash: trash) } catch Failure.needsAdministrator {
                    return try asAdministrator(bundle, applications)
                }
            }
        }.get()
    }

    /// Copies `bundle` into `applications`, sending an older copy there to the Trash first. The original is trashed when
    /// it can be (a disk image cannot), so the app is not left in two places. Tests pass their own `trash`.
    @discardableResult
    public static func move(_ bundle: URL, to applications: URL = URL(fileURLWithPath: "/Applications"), fm: FileManager = .default,
                            trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws -> URL {
        guard fm.isWritableFile(atPath: applications.path) else { throw Failure.needsAdministrator }
        let destination = applications.appendingPathComponent(bundle.lastPathComponent)
        if fm.fileExists(atPath: destination.path) { try trash(destination) }
        try fm.copyItem(at: bundle, to: destination)
        if fm.isDeletableFile(atPath: bundle.path) { try? trash(bundle) }
        return destination
    }

    /// The same for a standard account: /Applications belongs to admin users, so the copy goes through the administrator
    /// prompt. It has no Trash to send an older copy to, so the destination gets the check of any removal that skips it.
    @discardableResult
    public static func moveAsAdministrator(_ bundle: URL, to applications: URL = URL(fileURLWithPath: "/Applications")) throws -> URL {
        let destination = applications.appendingPathComponent(bundle.lastPathComponent)
        if let reason = RemovalGuard.refusal(for: destination, permanent: true) { throw Executor.Failure(reason) }
        let r = Shell.runAsAdministrator(administratorScript(from: bundle, to: destination))
        if r.status != 0 { throw Executor.Failure(Executor.adminFailure(r)) }
        if Executor.outputLines(r.output).contains("CHANGED") { throw Executor.Failure(String(localized: "Changed since the scan")) }
        return destination
    }

    /// Replaces only what is at the destination now: while the prompt was open, something else may have taken its place.
    static func administratorScript(from bundle: URL, to destination: URL) -> String {
        let path = Executor.quote(destination.path)
        let unchanged = FileIdentity.read(destination).map {
            "[ ! -L \(path) ] && [ \"$(/usr/bin/stat -f %d:%i \(path))\" = '\($0.device):\($0.inode)' ]"
        } ?? "[ ! -e \(path) ] && [ ! -L \(path) ]"
        let replace = Command("/bin/rm", "-rf", destination.path).shellText + " && "
            + Command("/usr/bin/ditto", bundle.path, destination.path).shellText
        return "if \(unchanged); then \(replace); else echo CHANGED; fi"
    }
}
