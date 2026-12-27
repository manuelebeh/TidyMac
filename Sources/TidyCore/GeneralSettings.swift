import Foundation

/// Settings › General, plus the menu's "Clean up junk automatically on ejection". Stored as plain keys so the Settings window can bind them with `@AppStorage`.
public enum GeneralSettings {
    public enum ReduceMotion: String, CaseIterable, Sendable {
        case system = "System", enabled = "Enabled", disabled = "Disabled"

        public var title: String {
            switch self {
            case .system: String(localized: "Same as macOS")
            case .enabled: String(localized: "Enabled")
            case .disabled: String(localized: "Disabled")
            }
        }
    }

    public enum Appearance: String, CaseIterable, Sendable {
        case system, light, dark

        public var title: String {
            switch self {
            case .system: String(localized: "Same as macOS")
            case .light: String(localized: "Light")
            case .dark: String(localized: "Dark")
            }
        }
    }

    static let prefix = "TidyMac.general"
    public static let soundsKey = "\(prefix).sounds"
    public static let reduceMotionKey = "\(prefix).reduceMotion"
    public static let keepInDockKey = "\(prefix).keepInDock"
    public static let assistantKey = "\(prefix).assistant"
    public static let cleanOnEjectKey = "\(prefix).cleanOnEject"
    public static let checkUpdatesKey = "\(prefix).checkUpdates"
    public static let installUpdatesKey = "\(prefix).installUpdates"
    public static let appearanceKey = "\(prefix).appearance"
    public static let showInMenuBarKey = "\(prefix).showInMenuBar"

    /// Defaults keep TidyMac as it was before these settings existed; cleaning on ejection deletes files and the update
    /// check goes over the network, so both are opt-in.
    public static var defaults: [String: Any] {
        [
            soundsKey: true, reduceMotionKey: ReduceMotion.system.rawValue, keepInDockKey: true, assistantKey: true, cleanOnEjectKey: false,
            checkUpdatesKey: false, installUpdatesKey: false, appearanceKey: Appearance.system.rawValue, showInMenuBarKey: true,
        ]
    }

    static func bool(_ key: String, _ d: UserDefaults) -> Bool { d.object(forKey: key) as? Bool ?? defaults[key] as? Bool ?? false }

    public static func playsSounds(_ d: UserDefaults = .standard) -> Bool { bool(soundsKey, d) }
    public static func keepsDockIcon(_ d: UserDefaults = .standard) -> Bool { bool(keepInDockKey, d) }
    public static func showsAssistant(_ d: UserDefaults = .standard) -> Bool { bool(assistantKey, d) }
    public static func cleansOnEject(_ d: UserDefaults = .standard) -> Bool { bool(cleanOnEjectKey, d) }
    public static func checksForUpdates(_ d: UserDefaults = .standard) -> Bool { bool(checkUpdatesKey, d) }
    /// Installing needs the check, so it never counts without it.
    public static func installsUpdates(_ d: UserDefaults = .standard) -> Bool { checksForUpdates(d) && bool(installUpdatesKey, d) }
    public static func showsMenuBarItem(_ d: UserDefaults = .standard) -> Bool { bool(showInMenuBarKey, d) }

    public static func appearance(_ d: UserDefaults = .standard) -> Appearance {
        d.string(forKey: appearanceKey).flatMap(Appearance.init(rawValue:)) ?? .system
    }

    public static func reduceMotion(_ d: UserDefaults = .standard) -> ReduceMotion {
        d.string(forKey: reduceMotionKey).flatMap(ReduceMotion.init(rawValue:)) ?? .system
    }

    /// "System" follows Accessibility › Display › Reduce motion, which the caller reads through AppKit.
    public static func reducesMotion(system: Bool, _ d: UserDefaults = .standard) -> Bool {
        switch reduceMotion(d) {
        case .system: system
        case .enabled: true
        case .disabled: false
        }
    }
}
