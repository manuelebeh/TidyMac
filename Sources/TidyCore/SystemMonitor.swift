import Darwin
import Foundation
import IOKit
import IOKit.ps

/// Live readings for the menu bar's monitors
/// (Storage, Memory, Battery, CPU, Network) and its "Today's Recommendation" issues.
public enum SystemMonitor {

    // MARK: Storage

    public struct Storage: Sendable { public let name: String; public let total: Int64; public let available: Int64 }

    public static func storage() -> Storage {
        let root = URL(fileURLWithPath: "/")
        let v = try? root.resourceValues(forKeys: [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        return Storage(name: v?.volumeName ?? String(localized: "Macintosh HD"), total: Int64(v?.volumeTotalCapacity ?? 0),
                       available: v?.volumeAvailableCapacityForImportantUsage ?? 0)
    }

    // MARK: Memory

    public struct Memory: Sendable {
        public let total, active, wired, compressed, available, swapUsed: Int64
        /// kern.memorystatus_vm_pressure_level: 1 normal, 2 warning, 4 critical.
        public let pressureLevel: Int
        public var used: Int64 { total - available }
        public var pressure: String { pressureLevel >= 4 ? String(localized: "Critical") : pressureLevel >= 2 ? String(localized: "High") : String(localized: "Normal") }
    }

    /// Kept: each call of `mach_host_self` adds a reference to the port, which nothing gives back.
    private static let host = mach_host_self()

    /// Close to Activity Monitor's "available": free, inactive and purgeable. Speculative pages are already counted as
    /// free (`mach/vm_statistics.h`).
    static func availablePages(_ stats: vm_statistics64) -> Int64 {
        Int64(stats.free_count) + Int64(stats.inactive_count) + Int64(stats.purgeable_count)
    }

    public static func memory() -> Memory {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        // Not `vm_kernel_page_size`, a global Swift 6 refuses, nor `getpagesize`, which says 4096 under Rosetta.
        var pageSize = vm_size_t()
        host_page_size(host, &pageSize)
        let page = Int64(pageSize)
        let total = Int64(ProcessInfo.processInfo.physicalMemory)
        let active = Int64(stats.active_count) * page
        let wired = Int64(stats.wire_count) * page
        let compressed = Int64(stats.compressor_page_count) * page
        let available = availablePages(stats) * page

        var swap = xsw_usage(); var swapSize = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0)
        var level: Int32 = 1; var levelSize = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &levelSize, nil, 0)
        return Memory(total: total, active: active, wired: wired, compressed: compressed,
                      available: min(available, total), swapUsed: Int64(swap.xsu_used), pressureLevel: Int(level))
    }

    // MARK: CPU

    public struct CPU: Sendable { public let user, system, idle: Double; public let uptime: TimeInterval
        /// False while there is no load of the last seconds: none was read yet, or not for a while.
        public var isRecent = true
        public var load: Double { user + system }
    }

    /// The load since the last reading that counted, when that was a moment ago.
    ///
    /// A reading that comes too soon after it gets the same answer: a tick or two are all of one kind, and would read as a
    /// Mac doing nothing or working flat out. Its ticks are left for the next one. One that comes too long after it, or
    /// first, would be an average over hours: it only starts a new measure, and the last load stays meanwhile.
    struct LoadMeter {
        /// For each processor, on average: half a second and 5 seconds, at 100 ticks a second. In ticks and not on a
        /// clock, which goes on while the Mac sleeps.
        static let enoughTicks = 50, tooManyTicks = 500
        private var ticks: [UInt32] = []
        private var load = (user: 0.0, system: 0.0, idle: 1.0)
        /// Whether the load is of the last seconds, or there is none yet or only an old one.
        private(set) var isRecent = false

        mutating func read(_ now: [UInt32]) -> (user: Double, system: Double, idle: Double) {
            guard !now.isEmpty else { return load }
            let passed = zip(now, ticks).reduce(0) { $0 + Int($1.0 &- $1.1) } * Int(CPU_STATE_MAX) / now.count
            if now.count != ticks.count || passed > Self.tooManyTicks {
                ticks = now; isRecent = false
            } else if passed >= Self.enoughTicks {
                load = SystemMonitor.load(now, since: ticks)
                ticks = now; isRecent = true
            }
            return load
        }
    }

    nonisolated(unsafe) private static var meter = LoadMeter()
    private static let meterLock = NSLock()

    /// For a screen, follow `ProcessorLoad` instead: every screen then shows the same.
    public static func cpu() -> CPU {
        // Held from the counters on: older ones metered after newer ones would look like years of work.
        meterLock.lock(); defer { meterLock.unlock() }
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        var cpus: natural_t = 0
        var now: [UInt32] = []
        if host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cpus, &info, &infoCount) == KERN_SUCCESS, let info {
            now = ticks(UnsafeBufferPointer(start: info, count: Int(infoCount)))
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride))
        }
        let load = meter.read(now)
        return CPU(user: load.user, system: load.system, idle: load.idle, uptime: uptime(), isRecent: meter.isRecent)
    }

    /// The kernel counts in 32 bits without a sign and hands the counters out as signed numbers: past half of them, after
    /// some 248 days without a restart, they look negative.
    static func ticks(_ info: some Sequence<integer_t>) -> [UInt32] { info.map { UInt32(bitPattern: $0) } }

    /// The share of time spent in each state between two readings, `CPU_STATE_MAX` counters per processor. Each counter
    /// starts again from zero on its own, so they are subtracted one by one, and only then added up.
    static func load(_ now: [UInt32], since before: [UInt32]) -> (user: Double, system: Double, idle: Double) {
        let before = before.count == now.count ? before : [UInt32](repeating: 0, count: now.count)
        var spent = [Double](repeating: 0, count: Int(CPU_STATE_MAX))
        for i in now.indices { spent[i % spent.count] += Double(now[i] &- before[i]) }
        let user = spent[Int(CPU_STATE_USER)] + spent[Int(CPU_STATE_NICE)], system = spent[Int(CPU_STATE_SYSTEM)], idle = spent[Int(CPU_STATE_IDLE)]
        let sum = max(user + system + idle, 1)
        return (user / sum, system / sum, idle / sum)
    }

    public static func uptime() -> TimeInterval {
        var boot = timeval(); var size = MemoryLayout<timeval>.size
        sysctlbyname("kern.boottime", &boot, &size, nil, 0)
        return Date().timeIntervalSince1970 - TimeInterval(boot.tv_sec)
    }

    // MARK: Battery

    public struct Battery: Sendable {
        public let percent: Int
        public let isCharging, isPluggedIn, isCharged: Bool
        public let minutesRemaining: Int?
        public let minutesToFull: Int?
        public let cycleCount: Int?
        public let healthPercent: Int?
        public let temperature: Double?

        public var status: String {
            if isCharged { return String(localized: "Fully charged") }
            if isCharging { return String(localized: "Charging") }
            if isPluggedIn { return String(localized: "Not charging") }
            guard let m = minutesRemaining else { return String(localized: "Calculating...") }
            return String(localized: "\(m / 60):\(String(format: "%02d", m % 60)) remaining")
        }

        /// The battery chart's heading and subtitle.
        public var chartStatus: (title: String, detail: String?) {
            func time(_ m: Int) -> String { m >= 60 ? String(localized: "\(m / 60) h \(m % 60) min") : String(localized: "\(m) min") }
            if isCharged { return (String(localized: "Fully Charged"), String(localized: "You're running from a power adapter")) }
            if isCharging { return (String(localized: "Charging"), minutesToFull.map { String(localized: "\(time($0)) until full") }) }
            if isPluggedIn { return (String(localized: "Not Charging"), String(localized: "You're running from a power adapter")) }
            return (String(localized: "Discharging"), minutesRemaining.map { String(localized: "About \(time($0)) until empty") })
        }
    }

    /// nil on Macs without a battery.
    /// Its health comes from `system_profiler`, which can take seconds. With `waits` false, for the main thread, it is what
    /// was last read, or nil before the first reading.
    public static func battery(waits: Bool = true) -> Battery? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let cur = d[kIOPSCurrentCapacityKey] as? Int ?? 0, max = d[kIOPSMaxCapacityKey] as? Int ?? 100
            let tte = d[kIOPSTimeToEmptyKey] as? Int, ttf = d[kIOPSTimeToFullChargeKey] as? Int
            let smart = smartBattery()
            // Recent Apple silicon Macs only publish the capacities inside the "BatteryData" dictionary.
            let data = smart["BatteryData"] as? [String: Any] ?? [:]
            func value(_ k: String) -> Int? { smart[k] as? Int ?? data[k] as? Int }
            let known = knownBatteryHealth
            var health = waits ? reportedBatteryHealth() : known.percent
            // Before the first reading ends, nothing is said rather than a figure about to change.
            if health == nil, waits || known.asked, let m = value("AppleRawMaxCapacity") ?? value("NominalChargeCapacity"),
               let design = value("DesignCapacity"), design > 0 { health = min(100, m * 100 / design) }
            return Battery(percent: max > 0 ? cur * 100 / max : cur,
                           isCharging: d[kIOPSIsChargingKey] as? Bool ?? false,
                           isPluggedIn: d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                           isCharged: d[kIOPSIsChargedKey] as? Bool ?? false,
                           minutesRemaining: (tte ?? -1) > 0 ? tte : nil, minutesToFull: (ttf ?? -1) > 0 ? ttf : nil,
                           cycleCount: smart["CycleCount"] as? Int, healthPercent: health,
                           temperature: (smart["Temperature"] as? Int).map { Double($0) / 100 })
        }
        return nil
    }

    private static let healthLock = NSLock()
    /// Held while the program runs, so that it runs once. Never taken by who does not wait.
    private static let healthReading = NSLock()
    nonisolated(unsafe) private static var healthRead: (at: Date, percent: Int?)?
    /// It was asked for, whether or not an answer came.
    nonisolated(unsafe) private static var healthAsked = false
    static var knownBatteryHealth: (asked: Bool, at: Date?, percent: Int?) { healthLock.lock(); defer { healthLock.unlock() }; return (healthAsked, healthRead?.at, healthRead?.percent) }

    /// The maximum capacity System Settings shows, which the raw capacities do not give. Read once an hour.
    static func reportedBatteryHealth(now: Date = Date()) -> Int? {
        healthReading.lock(); defer { healthReading.unlock() }
        let known = knownBatteryHealth
        if let at = known.at, now.timeIntervalSince(at) < 3_600 { return known.percent }
        let r = Shell.run("/usr/sbin/system_profiler", ["SPPowerDataType", "-json"], timeout: 10)
        let percent = maximumCapacity(Data(r.output.utf8))
        // A reading that ran out of time or was stopped is asked again next time, not trusted for an hour.
        healthLock.lock(); defer { healthLock.unlock() }
        healthAsked = true
        if r.status == 0 { healthRead = (now, percent) }
        return percent
    }

    static func maximumCapacity(_ report: Data) -> Int? {
        let root = (try? JSONSerialization.jsonObject(with: report)) as? [String: Any]
        for section in root?["SPPowerDataType"] as? [[String: Any]] ?? [] {
            let info = section["sppower_battery_health_info"] as? [String: Any]
            if let text = info?["sppower_battery_health_maximum_capacity"] as? String {
                return Int(text.filter(\.isNumber))
            }
        }
        return nil
    }

    static func smartBattery() -> [String: Any] {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return [:] }
        defer { IOObjectRelease(service) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS else { return [:] }
        return props?.takeRetainedValue() as? [String: Any] ?? [:]
    }

    // MARK: Recommendations

    public struct Issue: Identifiable, Sendable {
        public enum Kind: String, Sendable, CaseIterable {
            case lowDiskSpace, trashSize, trashedApps, heavyMemory, hungApps, bluetoothLow, externalFull, screenCleaning
        }
        public var id: String { kind.rawValue }
        public let kind: Kind
        public let title: String
        public let detail: String
    }

    /// - Parameter hungApps: names of the apps the window server reports as not responding.
    public static func issues(storage: Storage, memory: Memory, trashSize: Int64?, trashedApps: Int, screenCleaningDue: Bool = false,
                              limits: HealthAlerts.Settings = HealthAlerts.Settings(), hungApps: [String] = [], bluetooth: [BluetoothDevice] = [],
                              drives: [Drive] = []) -> [Issue] {
        var out: [Issue] = []
        if storage.total > 0, storage.available < limits.freeSpaceLimit {
            out.append(Issue(kind: .lowDiskSpace, title: String(localized: "The disk is almost full"),
                             detail: String(localized: "\(FileSize.format(storage.available)) left. Remove what is no longer used.")))
        }
        if let t = trashSize, t > limits.trashLimit {
            out.append(Issue(kind: .trashSize, title: String(localized: "The Trash exceeds \(FileSize.format(limits.trashLimit))"),
                             detail: String(localized: "It holds \(FileSize.format(t)). Empty it to get that space back.")))
        }
        if trashedApps > 0 {
            out.append(Issue(kind: .trashedApps, title: String(localized: "Removed apps may have left files"),
                             detail: String(localized: "\(trashedApps) apps are in the Trash.")))
        }
        if memory.pressureLevel >= 2 {
            out.append(Issue(kind: .heavyMemory, title: String(localized: "Memory is almost full"),
                             detail: String(localized: "Quitting the apps you do not use helps right away.")))
        }
        if !hungApps.isEmpty {
            out.append(Issue(kind: .hungApps, title: String(localized: "Not responding"),
                             detail: hungApps.count == 1
                                 ? String(localized: "\(hungApps[0]) is not responding. Wait for it to come back, or force it to quit.")
                                 : String(localized: "\(hungApps.joined(separator: ", ")) are not responding. Wait for them to come back, or force them to quit.")))
        }
        let low = bluetooth.filter { ($0.lowest ?? 100) <= HealthAlerts.bluetoothLowLevel }
        if !low.isEmpty {
            out.append(Issue(kind: .bluetoothLow, title: String(localized: "Devices almost out of battery"),
                             detail: String(localized: "\(low.map { "\($0.name) (\($0.lowest ?? 0)%)" }.joined(separator: ", ")). Charge them before they turn off.")))
        }
        let full = drives.filter(\.almostFull)
        if !full.isEmpty {
            out.append(Issue(kind: .externalFull, title: String(localized: "An external drive is almost full"),
                             detail: full.map { String(localized: "\($0.name): \(FileSize.format($0.available)) available") }.joined(separator: ", ") + "."))
        }
        if screenCleaningDue {
            out.append(Issue(kind: .screenCleaning, title: String(localized: "Your screen could use a wipe"),
                             detail: String(localized: "Not cleaned for two weeks or more.")))
        }
        return out
    }

    /// The Ignore menu on the menu's issues.
    public enum IgnoreOption: String, CaseIterable, Sendable {
        case untilTomorrow, day, threeDays, week, forever

        public var title: String {
            switch self {
            case .untilTomorrow: String(localized: "Until tomorrow")
            case .day: String(localized: "For a day")
            case .threeDays: String(localized: "For 3 days")
            case .week: String(localized: "For a week")
            case .forever: String(localized: "Forever")
            }
        }

        public func until(from now: Date, calendar: Calendar = .current) -> Date {
            switch self {
            case .untilTomorrow: calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: now) ?? now)
            case .day: now.addingTimeInterval(86_400)
            case .threeDays: now.addingTimeInterval(3 * 86_400)
            case .week: now.addingTimeInterval(7 * 86_400)
            case .forever: .distantFuture
            }
        }
    }

    /// Issues the user chose to ignore, by kind, with the date they come back.
    public struct IgnoredIssues: Codable, Equatable, Sendable {
        public var until: [String: Date] = [:]
        public init() {}

        public static let defaultsKey = "TidyMac.ignoredIssues"
        public static func load(_ d: UserDefaults = .standard) -> IgnoredIssues {
            d.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(IgnoredIssues.self, from: $0) } ?? IgnoredIssues()
        }
        public func save(_ d: UserDefaults = .standard) {
            if let data = try? JSONEncoder().encode(self) { d.set(data, forKey: Self.defaultsKey) }
        }

        public mutating func ignore(_ kind: Issue.Kind, _ option: IgnoreOption, now: Date = Date()) {
            until[kind.rawValue] = option.until(from: now)
        }

        public func visible(_ issues: [Issue], now: Date = Date()) -> [Issue] {
            issues.filter { (until[$0.kind.rawValue] ?? .distantPast) <= now }
        }
    }

}

extension SystemMonitor {
    /// Names of the apps in the Trash, without walking them; nil without Full Disk Access.
    public static func trashedApps(trash: URL = Paths.home(".Trash")) -> [String]? {
        guard let kids = try? FileManager.default.contentsOfDirectory(atPath: trash.path) else { return nil }
        return kids.filter { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) }.sorted()
    }

    /// The user's Trash on an external drive (`.Trashes/<uid>`), as items to delete for good.
    public static func driveTrash(_ drive: Drive, uid: uid_t = getuid()) -> [ResultItem] {
        let dir = drive.url.appendingPathComponent(".Trashes/\(uid)")
        let kids = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return kids.map { ResultItem(title: $0.lastPathComponent, subtitle: drive.name, size: FileSize.allocated($0), url: $0, action: .delete($0)) }
            .map { var i = $0; i.category = "trash"; return i }
    }

    /// Marketing name such as "MacBook Pro"; `hw.model` only gives the identifier ("Mac16,8").
    public static func machineName() -> String {
        let out = Shell.run("/usr/sbin/system_profiler", ["SPHardwareDataType", "-json"]).output
        guard let data = out.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hw = (json["SPHardwareDataType"] as? [[String: Any]])?.first,
              let name = hw["machine_name"] as? String else { return String(localized: "Mac") }
        return name
    }
}
