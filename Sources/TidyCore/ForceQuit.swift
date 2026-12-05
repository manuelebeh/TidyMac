import Foundation

/// Force quitting loses unsaved work, so only the apps that were named to the user are ever killed, and only while
/// they are still not responding. The UI supplies the running apps.
public enum ForceQuit {
    /// One app as it was named to the user. The launch date tells it from a later process that took the same PID.
    public struct Target: Hashable, Sendable {
        public let pid: Int32
        public let name: String
        public let bundleID: String?
        public let launched: Date?

        public init(pid: Int32, name: String, bundleID: String?, launched: Date?) {
            self.pid = pid; self.name = name; self.bundleID = bundleID; self.launched = launched
        }

        /// Property list values only, so a notification can carry it.
        public var userInfo: [String: Any] {
            var info: [String: Any] = ["pid": Int(pid), "name": name]
            info["bundleID"] = bundleID
            info["launched"] = launched?.timeIntervalSinceReferenceDate
            return info
        }

        public init?(userInfo: [String: Any]) {
            guard let pid = (userInfo["pid"] as? Int).flatMap(Int32.init(exactly:)), pid > 0,
                  let name = userInfo["name"] as? String else { return nil }
            self.init(pid: pid, name: name, bundleID: userInfo["bundleID"] as? String,
                      launched: (userInfo["launched"] as? TimeInterval).map(Date.init(timeIntervalSinceReferenceDate:)))
        }
    }

    /// The confirmed apps that `hung`, read just now, still lists as the same process.
    public static func stillHung(confirmed: [Target], now hung: [Target]) -> [Target] {
        confirmed.filter { target in
            hung.contains { $0.pid == target.pid && $0.bundleID == target.bundleID && $0.launched == target.launched }
        }
    }
}
