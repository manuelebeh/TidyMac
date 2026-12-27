import CryptoKit
import Foundation

/// Downloads a release, checks it is TidyMac signed by the same developer as the running copy, and swaps it in.
/// The swap waits for TidyMac to quit (a running bundle is never replaced), so an automatic update lands the next time
/// the app is closed, and "Restart to Update" lands right away.
public enum UpdateInstaller {
    public enum Failure: Error, Equatable {
        case noArchive, notSigned, wrongApp, wrongDeveloper, notNewer, damaged, folderNotWritable
    }

    /// The programs that say who signed an app. Only a test names others: no app it can make has a developer.
    struct Tools: Sendable {
        var codesign = "/usr/bin/codesign"
        var gatekeeper = "/usr/sbin/spctl"
    }

    static let stagedKey = "TidyMac.update.staged"
    static let stagedVersionKey = "TidyMac.update.stagedVersion"

    static var stagingRoot: URL { Paths.library.appendingPathComponent("Application Support/TidyMac/Update") }

    /// `TeamIdentifier=ABCDE12345` in the output of `codesign -dvv`.
    static func teamIdentifier(in output: String) -> String? {
        for line in output.split(separator: "\n") where line.hasPrefix("TeamIdentifier=") {
            let id = line.dropFirst("TeamIdentifier=".count).trimmingCharacters(in: .whitespaces)
            return id.isEmpty || id == "not set" ? nil : id
        }
        return nil
    }

    static func team(of app: URL, _ tools: Tools = Tools()) -> String? {
        teamIdentifier(in: Shell.run(tools.codesign, ["-dvv", app.path]).output)
    }

    static func identifier(of app: URL) -> String? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleIdentifier"] as? String
    }

    /// What an update must satisfy: this app, signed with a certificate Apple issued to this team. Neither value may
    /// hold anything that would change the sentence `codesign` reads.
    static func requirement(team: String, identifier: String) -> String? {
        func matches(_ value: String, _ pattern: String) -> Bool {
            value.range(of: pattern, options: .regularExpression) == value.startIndex..<value.endIndex
        }
        guard matches(team, "[A-Z0-9]{10}"), matches(identifier, "[A-Za-z0-9.-]+") else { return nil }
        return "identifier \"\(identifier)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
    }

    static func requirement(of app: URL, _ tools: Tools = Tools()) -> String? {
        guard let team = team(of: app, tools), let identifier = identifier(of: app) else { return nil }
        return requirement(team: team, identifier: identifier)
    }

    /// The running copy's identifier and developer, a valid signature on every file, and accepted by Gatekeeper (notarized).
    static func verify(_ app: URL, against current: URL, _ tools: Tools = Tools()) throws {
        guard let mine = team(of: current, tools), let id = identifier(of: current),
              let requirement = requirement(team: mine, identifier: id) else { throw Failure.notSigned }
        guard identifier(of: app) == id else { throw Failure.wrongApp }
        guard team(of: app, tools) == mine else { throw Failure.wrongDeveloper }
        guard Shell.run(tools.codesign, ["--verify", "--deep", "--strict", "-R", "=" + requirement, app.path]).status == 0,
              Shell.run(tools.gatekeeper, ["--assess", "--type", "execute", app.path]).status == 0 else { throw Failure.damaged }
    }

    /// Whether this copy can replace itself: it needs a developer to compare with and a folder it can write to.
    public static func canInstall(bundle: URL = Bundle.main.bundleURL, fm: FileManager = .default) -> Bool {
        requirement(of: bundle) != nil && fm.isWritableFile(atPath: bundle.deletingLastPathComponent().path)
    }

    /// A version names a folder of the staging root, so it cannot be a path.
    static func isPlainVersion(_ version: String) -> Bool {
        version.range(of: "[0-9]+(\\.[0-9]+)*(-[0-9A-Za-z.]+)?", options: .regularExpression) == version.startIndex..<version.endIndex
    }

    static func stagedApp(_ version: String, in root: URL) -> URL {
        root.appendingPathComponent(version).appendingPathComponent("TidyMac.app")
    }

    /// Whether `path` is where `stage` puts this version, with no link leading anywhere else. Any process of the user can
    /// write the preferences, and the swap copies that app over TidyMac.
    static func isStaged(_ path: String, version: String, root: URL) -> Bool {
        guard isPlainVersion(version) else { return false }
        let app = stagedApp(version, in: root)
        var info = stat()
        return path == app.path
            && lstat(root.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
            && !RemovalGuard.linkOnTheWay(app, home: Paths.home)
            && RemovalGuard.resolved(app.path) == RemovalGuard.resolved(root.path) + "/\(version)/TidyMac.app"
    }

    /// Whether the download is the file GitHub published. The signature is checked whatever this says.
    static func matches(_ file: URL, digest: String?) -> Bool {
        guard let digest else { return true }
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == digest
    }

    /// Downloads and checks the update, then remembers it for `apply`. Nothing of the running app is touched.
    @discardableResult
    public static func stage(_ release: SelfUpdate.Release, bundle: URL = Bundle.main.bundleURL, fm: FileManager = .default,
                             defaults: UserDefaults = .standard, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        try await stage(release, bundle: bundle, fm: fm, defaults: defaults, tools: Tools(), progress: progress)
    }

    /// Follows a download: the one made by the `async` call is only known once it is created.
    private final class Follower: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let progress: @Sendable (Double) -> Void
        private var watch: NSKeyValueObservation?
        init(_ progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            watch = task.progress.observe(\.fractionCompleted) { [progress] value, _ in progress(value.fractionCompleted) }
        }
    }

    static func stage(_ release: SelfUpdate.Release, bundle: URL, fm: FileManager, defaults: UserDefaults, tools: Tools,
                      progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        guard isPlainVersion(release.version) else { throw Failure.damaged }
        guard let archive = release.archive else { throw Failure.noArchive }
        guard fm.isWritableFile(atPath: bundle.deletingLastPathComponent().path) else { throw Failure.folderNotWritable }
        // An ad hoc signed copy has no developer to compare with: the download would always end in `notSigned`.
        // The checks run `codesign` and read the whole download, so not on the task pool. They are not cut short when the task is
        // cancelled: half a check would say the update is damaged.
        guard await Cancellation.offload(stopsReaders: false, { requirement(of: bundle, tools) }) != nil else { throw Failure.notSigned }
        if let ready = pending(defaults: defaults, fm: fm), ready.version == release.version { return ready.app }

        let (file, response) = try await URLSession.shared.download(for: URLRequest(url: archive, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120),
                                                                    delegate: Follower(progress))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.damaged }
        defer { try? fm.removeItem(at: file) }
        guard await Cancellation.offload(stopsReaders: false, { matches(file, digest: release.digest) }) else { throw Failure.damaged }

        try? fm.removeItem(at: stagingRoot)
        let folder = stagingRoot.appendingPathComponent(release.version)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        guard await Shell.run("/usr/bin/ditto", ["-x", "-k", file.path, folder.path], timeout: 120).status == 0 else { throw Failure.damaged }
        let app = stagedApp(release.version, in: stagingRoot)
        do {
            guard fm.fileExists(atPath: app.path) else { throw Failure.damaged }
            let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
            guard let version = info?["CFBundleShortVersionString"] as? String, version == release.version,
                  SelfUpdate.isNewer(version, than: SelfUpdate.currentVersion ?? "0") else { throw Failure.notNewer }
            try await Cancellation.offload(stopsReaders: false) { Result { try verify(app, against: bundle, tools) } }.get()
        } catch {
            try? fm.removeItem(at: stagingRoot)
            throw error
        }
        defaults.set(app.path, forKey: stagedKey)
        defaults.set(release.version, forKey: stagedVersionKey)
        return app
    }

    /// An update that is downloaded and checked, waiting for the next quit. Forgotten once it is no longer newer, or
    /// when what is remembered is not what `stage` put there.
    public static func pending(current: String = SelfUpdate.currentVersion ?? "0", defaults: UserDefaults = .standard,
                               fm: FileManager = .default) -> (version: String, app: URL)? {
        pending(current: current, defaults: defaults, fm: fm, root: stagingRoot)
    }

    static func pending(current: String, defaults: UserDefaults, fm: FileManager, root: URL) -> (version: String, app: URL)? {
        guard let path = defaults.string(forKey: stagedKey), let version = defaults.string(forKey: stagedVersionKey) else { return nil }
        guard isStaged(path, version: version, root: root), fm.fileExists(atPath: path),
              SelfUpdate.isNewer(version, than: current) else {
            clear(defaults: defaults, fm: fm, root: root)
            return nil
        }
        return (version, stagedApp(version, in: root))
    }

    public static func clear(defaults: UserDefaults = .standard, fm: FileManager = .default) {
        clear(defaults: defaults, fm: fm, root: stagingRoot)
    }

    /// Deletes the staging folder and nothing else, whatever the preferences say.
    static func clear(defaults: UserDefaults, fm: FileManager, root: URL) {
        defaults.removeObject(forKey: stagedKey)
        defaults.removeObject(forKey: stagedVersionKey)
        try? fm.removeItem(at: root)
    }

    /// Waits for `pid` to quit, then swaps the staged app in. It is checked before the swap, and what was copied is
    /// checked again, since the staging folder stays writable in between. Only the staging folder is ever deleted.
    /// Arguments: pid, staged app, target, relaunch, staging root, requirement, Trash, Gatekeeper tool.
    static let swapScript = """
    pid="$1"; staged="$2"; target="$3"; relaunch="$4"; root="$5"; requirement="$6"; trash="$7"; gatekeeper="$8"
    while kill -0 "$pid" 2>/dev/null; do sleep 0.3; done
    checks() { /usr/bin/codesign --verify --deep --strict -R "=$requirement" "$1" && "$gatekeeper" --assess --type execute "$1"; }
    reopen() { [ "$relaunch" = "1" ] && /usr/bin/open "$target"; }
    give_up() { /bin/rm -rf -- "$root"; reopen; exit 1; }
    checks "$staged" || give_up
    old="$trash/TidyMac (before update $(date +%s)).app"
    /bin/mv "$target" "$old" || give_up
    if ! /usr/bin/ditto "$staged" "$target" || ! checks "$target"; then
        /bin/rm -rf -- "$target"; /bin/mv "$old" "$target"; give_up
    fi
    /usr/bin/xattr -dr com.apple.quarantine "$target" 2>/dev/null
    /bin/rm -rf -- "$root"
    reopen
    exit 0
    """

    /// Starts the swap in a separate process, which waits for this one to quit. The old copy goes to the Trash (so it can
    /// be put back), and is restored if the new one cannot be copied or does not pass the checks. Returns whether the
    /// swap started, in which case the caller quits right after.
    @discardableResult
    public static func apply(bundle: URL = Bundle.main.bundleURL, relaunch: Bool, defaults: UserDefaults = .standard) -> Bool {
        apply(bundle: bundle, relaunch: relaunch, defaults: defaults, tools: Tools()) { try $0.run() }
    }

    static func apply(bundle: URL, relaunch: Bool, defaults: UserDefaults, tools: Tools, start: (Process) throws -> Void) -> Bool {
        guard let ready = pending(defaults: defaults) else { return false }
        guard let requirement = requirement(of: bundle, tools) else {
            clear(defaults: defaults)
            return false
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", swapScript, "sh", String(ProcessInfo.processInfo.processIdentifier), ready.app.path, bundle.path,
                       relaunch ? "1" : "0", stagingRoot.path, requirement, Paths.home(".Trash").path, tools.gatekeeper]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        do {
            try start(p)
            defaults.removeObject(forKey: stagedKey)
            defaults.removeObject(forKey: stagedVersionKey)
            return true
        } catch {
            Log.shell.error("could not start the update: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}
