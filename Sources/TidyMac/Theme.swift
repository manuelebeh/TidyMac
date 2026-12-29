import SwiftUI
import TidyCore

/// The pages of the window, in the order their scans are listed.
enum Module: String, CaseIterable, Identifiable {
    case smartCare, cleanup, protection, performance, applications, clutter, spaceLens, myTools, activity
    var id: String { rawValue }

    var name: String {
        switch self {
        case .smartCare: String(localized: "Overview")
        case .cleanup: String(localized: "Cleanup")
        case .protection: String(localized: "Privacy & Security")
        case .performance: String(localized: "Startup & Maintenance")
        case .applications: String(localized: "Applications")
        case .clutter: String(localized: "Files to Review")
        case .spaceLens: String(localized: "Storage Map")
        case .myTools: String(localized: "All Tools")
        case .activity: String(localized: "History")
        }
    }

    /// One line under the page's name before its first scan, and on hover in the sidebar.
    var tagline: String {
        switch self {
        case .smartCare: String(localized: "Free space, and what TidyMac can give back.")
        case .cleanup: String(localized: "Caches, logs and leftovers of tools.")
        case .protection: String(localized: "Protections, traces and permissions")
        case .performance: String(localized: "What opens with your Mac.")
        case .applications: String(localized: "Your apps, with everything they keep on your Mac.")
        case .clutter: String(localized: "You choose what goes.")
        case .spaceLens: String(localized: "One click to understand, two to go in.")
        case .myTools: String(localized: "Each check on its own.")
        case .activity: String(localized: "What TidyMac removed, with a receipt to put it back.")
        }
    }

    var symbol: String {
        switch self {
        case .smartCare: "house"
        case .cleanup: "bubbles.and.sparkles"
        case .protection: "shield.lefthalf.filled"
        case .performance: "power"
        case .applications: "macwindow"
        case .clutter: "doc.on.doc"
        case .spaceLens: "chart.pie"
        case .myTools: "wrench.and.screwdriver"
        case .activity: "clock.arrow.circlepath"
        }
    }

    func engine(clutterRoot: URL) -> any ScanEngine {
        switch self {
        case .cleanup: CleanupEngine()
        case .protection: ProtectionEngine()
        case .performance: PerformanceEngine()
        case .applications: ApplicationsEngine()
        case .clutter: ClutterEngine(root: clutterRoot)
        case .smartCare, .spaceLens, .myTools, .activity: SmartCareEngine()
        }
    }
}

/// Every curve of the window. Settings › General › Reduce Motion is read on each use, so a change applies at the next
/// redraw, and everything then appears where it ends up.
enum Motion {
    static var reduced: Bool { GeneralSettings.reducesMotion(system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) }
    /// The animation, or none when motion is reduced.
    static func animation(_ a: Animation) -> Animation? { reduced ? nil : a }

    /// What changes scale: the disk bar looking closer, a folder of the map filling it.
    static let zoom = Animation.timingCurve(0.7, 0, 0.3, 1, duration: zoomTime)
    static let zoomTime = 0.7
    /// Sizes and totals rolling to their new value.
    static let numbers = Animation.easeOut(duration: 0.4)
    static let page = Animation.timingCurve(0.2, 0.9, 0.3, 1, duration: 0.42)
    /// Rows folding, one after the other, as what they stood for leaves.
    static let fold = Animation.spring(response: 0.38, dampingFraction: 0.92)
    /// Ticks, switches and tabs.
    static let toggle = Animation.spring(response: 0.34, dampingFraction: 0.86)
    static let gauge = Animation.timingCurve(0.3, 1, 0.3, 1, duration: 0.6)
    static let popover = Animation.timingCurve(0.2, 1.2, 0.4, 1, duration: 0.26)
    static let push = Animation.timingCurve(0.2, 0.9, 0.3, 1, duration: pushTime)
    static let pushTime = 0.3
    static let hover = Animation.easeOut(duration: 0.15)
    static let fade = Animation.easeOut(duration: 0.22)
}

/// Changes something with one of the curves above, or at once when motion is reduced.
@MainActor func animate<Result>(_ curve: Animation, _ change: () throws -> Result) rethrows -> Result {
    try withAnimation(Motion.animation(curve), change)
}

/// "Play sounds for main TidyMac actions": a system sound when a scan or a cleanup finishes.
enum Sounds {
    static func scanFinished() { play("Tink") }
    static func cleanupFinished() { play("Glass") }
    private static func play(_ name: String) { if GeneralSettings.playsSounds() { NSSound(named: name)?.play() } }
}

/// Keeps the last answer for as long as what it was worked out from stays the same. A view's body runs again for each
/// change of anything it watches, a pointer passing over it included.
@MainActor
final class Memo<Key: Equatable, Value> {
    private var last: (key: Key, value: Value)?
    nonisolated init() {}

    func callAsFunction(_ key: Key, _ work: () -> Value) -> Value {
        if let last, last.key == key { return last.value }
        let value = work()
        last = (key, value)
        return value
    }
}

extension MacHealth.State {
    var isGood: Bool {
        switch self {
        case .excellent, .good, .normal: true
        case .requiresAttention, .critical: false
        }
    }
}

/// A size as the window writes it: one decimal in gigabytes, none below. The same number of digits everywhere keeps
/// the columns still while the figures roll.
func formatSize(_ bytes: Int64) -> String {
    let (value, digits, unit): (Double, Int, UnitInformationStorage) = switch bytes {
    case 999_950_000_000...: (Double(bytes) / 1e12, bytes % 1_000_000_000_000 == 0 ? 0 : 1, .terabytes)
    case 999_500_000...: (Double(bytes) / 1e9, 1, .gigabytes)
    case 1_000_000...: (Double(bytes) / 1e6, 0, .megabytes)
    case 1...: (max(Double(bytes) / 1e3, 1), 0, .kilobytes)
    default: (0, 0, .gigabytes)
    }
    // The narrow space French puts before a unit closes up in some of the system's fonts.
    return Measurement(value: value, unit: unit).formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(digits))))
        .replacingOccurrences(of: "\u{202F}", with: "\u{A0}")
}

/// A size known in whole units, such as the memory of a Mac or a limit someone chose: "24 GB", not "24.0 GB".
func formatWhole(_ bytes: Int64) -> String {
    let gigabytes = Double(bytes) / 1e9, whole = gigabytes.rounded()
    guard bytes >= 1_000_000_000, bytes < 999_950_000_000, abs(gigabytes - whole) < 0.05 else { return formatSize(bytes) }
    return Measurement(value: whole, unit: UnitInformationStorage.gigabytes)
        .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0)))).replacingOccurrences(of: "\u{202F}", with: "\u{A0}")
}

/// Where something is, with `~` for the home folder, the demo's included.
func shortPath(_ url: URL) -> String {
    let path = Paths.abbreviate(url), made = SpaceLensDemo.home.path
    return !demoHomeIsReal && (path + "/").hasPrefix(made + "/") ? "~" + path.dropFirst(made.count) : path
}
/// Someone's account can have the name of the demo's.
private let demoHomeIsReal = FileManager.default.fileExists(atPath: SpaceLensDemo.home.path)

/// "Today at 11:02", "17 December at 20:46".
@MainActor func dayAndTime(_ date: Date) -> String {
    // Making one takes half a millisecond, and a log has a line for each file. TidyMac runs for weeks: a trip changes the hours.
    dayAndTimeFormat("\(TimeZone.current.identifier) \(Locale.current.identifier)") {
        let format = DateFormatter()
        format.dateStyle = .long; format.timeStyle = .short; format.doesRelativeDateFormatting = true
        return format
    }.string(from: date)
}
@MainActor private let dayAndTimeFormat = Memo<String, DateFormatter>()

/// "3 days ago", in the words of the person's language.
func relative(_ date: Date, now: Date = Date()) -> String {
    let age = now.timeIntervalSince(date)
    guard age >= 60 else { return String(localized: "just now") }
    let format = RelativeDateTimeFormatter()
    format.unitsStyle = age < 3600 ? .short : .full
    return format.localizedString(for: date, relativeTo: now)
}
