import Foundation

/// Stops launchd jobs before their plist is removed. A job lives in the domain its folder says: daemons in `system`,
/// agents once in the domains of every logged-in user. Nothing is removed while the job is still loaded.
struct LaunchJobs {
    var launchctl = "/bin/launchctl"
    var users: () -> [uid_t] = LaunchJobs.loggedInUsers
    /// Prefixes the command that writes the kept copy, so root never writes in a folder the user can change.
    var asUser: [String] = ["/usr/bin/sudo", "-n", "-u", "#\(getuid())"]
    /// A job may take a moment to exit after `bootout` returns.
    var checks = 20
    var pause: TimeInterval = 0.5

    /// Every domain the job of `plist` can be loaded in, or nil outside the folders launchd reads.
    func domains(for plist: URL) -> [String]? {
        switch plist.deletingLastPathComponent().lastPathComponent {
        case "LaunchDaemons": ["system"]
        case "LaunchAgents": users().flatMap { Self.domains(of: $0) }
        default: nil
        }
    }

    /// `user/` holds the agents that run without a graphical session.
    static func domains(of user: uid_t) -> [String] { ["gui/\(user)", "user/\(user)"] }

    /// The users with a session at the screen, and always the current one.
    static func loggedInUsers() -> [uid_t] {
        var users = [getuid()]
        setutxent()
        defer { endutxent() }
        func text<T>(_ field: T) -> String {
            withUnsafeBytes(of: field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
        while let entry = getutxent() {
            guard Int32(entry.pointee.ut_type) == USER_PROCESS, text(entry.pointee.ut_line) == "console",
                  let account = getpwnam(text(entry.pointee.ut_user)), !users.contains(account.pointee.pw_uid) else { continue }
            users.append(account.pointee.pw_uid)
        }
        return users
    }

    static func label(of plist: URL) -> String {
        NSDictionary(contentsOf: plist)?["Label"] as? String ?? plist.deletingPathExtension().lastPathComponent
    }

    /// Stops the current user's job, without root. Throws while it is still loaded.
    func stop(_ plist: URL) throws {
        let label = Self.label(of: plist)
        for domain in Self.domains(of: getuid()) {
            _ = Shell.run(launchctl, ["bootout", domain, plist.path], timeout: 30)
            var left = checks
            while Shell.run(launchctl, ["print", "\(domain)/\(label)"], timeout: 30).status == 0 {
                guard left > 0 else { throw Executor.Failure(String(localized: "Still running after being stopped")) }
                left -= 1
                Thread.sleep(forTimeInterval: pause)
            }
        }
    }

    /// The current user's domains the job of `plist` is loaded in.
    func loadedDomains(_ plist: URL) -> [String] {
        let label = Self.label(of: plist)
        return Self.domains(of: getuid()).filter { Shell.run(launchctl, ["print", "\($0)/\(label)"], timeout: 30).status == 0 }
    }

    /// Loads the job again where it was. False when it is not running in one of them afterwards.
    func start(_ plist: URL, domains: [String]) -> Bool {
        let label = Self.label(of: plist)
        return domains.map { domain in
            _ = Shell.run(launchctl, ["bootstrap", domain, plist.path], timeout: 30)
            return Shell.run(launchctl, ["print", "\(domain)/\(label)"], timeout: 30).status == 0
        }.allSatisfy { $0 }
    }

    /// The root script that stops the job, keeps a copy of `plist` at `copy` and only then removes it. It fails, with
    /// the plist in place, while the job is still loaded or when the copy could not be made.
    func removalScript(for plist: URL, domains: [String], copy: URL) -> String {
        let path = Executor.quote(plist.path), kept = Executor.quote(copy.path)
        let tool = Executor.quote(launchctl)
        // Read as root: some plists cannot be read by the user.
        let name = Executor.quote(plist.deletingPathExtension().lastPathComponent)
        var steps = ["label=$(/usr/bin/plutil -extract Label raw -o - \(path) 2>/dev/null) || label=\(name)"]
        for domain in domains {
            let d = Executor.quote(domain)
            steps.append("\(tool) bootout \(d) \(path) >/dev/null 2>&1")
            steps.append("n=0; while \(tool) print \(d)/\"$label\" >/dev/null 2>&1; do [ $n -lt \(checks) ] || exit 1; n=$((n+1)); /bin/sleep \(pause); done")
        }
        let write = (asUser + ["/usr/bin/tee", copy.path]).map(Executor.quote).joined(separator: " ")
        steps.append("/bin/cat \(path) | \(write) >/dev/null && /usr/bin/cmp -s \(path) \(kept) && /bin/rm -f \(path)")
        return steps.joined(separator: "; ")
    }
}
