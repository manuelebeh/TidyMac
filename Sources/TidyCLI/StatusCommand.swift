import ArgumentParser
import Foundation
import TidyCore

struct StatusReport: Encodable {
    struct Disk: Encodable {
        let name: String
        let totalBytes: Int64
        /// Free for a new file, counting what macOS can purge to make room.
        let availableBytes: Int64
        @Nullable var purgeableBytes: Int64?
    }

    struct Memory: Encodable {
        let totalBytes: Int64
        let usedBytes: Int64
        let swapUsedBytes: Int64
        /// "normal", "high" or "critical".
        let pressure: String
    }

    struct Battery: Encodable {
        let percent: Int
        let charging: Bool
        let pluggedIn: Bool
        @Nullable var healthPercent: Int?
        @Nullable var cycleCount: Int?
        @Nullable var temperatureCelsius: Double?
    }

    struct Trash: Encodable {
        let bytes: Int64
        let apps: Int
    }

    let schemaVersion = Output.schemaVersion
    let command = "status"
    @Nullable var version: String?
    let disk: Disk
    let memory: Memory
    /// null on a Mac without a battery.
    @Nullable var battery: Battery?
    /// null when the Trash cannot be read, which needs Full Disk Access.
    @Nullable var trash: Trash?
    let uptimeSeconds: Int

    static func current() -> StatusReport {
        let storage = SystemMonitor.storage()
        let memory = SystemMonitor.memory()
        return StatusReport(
            version: ToolVersion.current,
            disk: Disk(name: storage.name, totalBytes: storage.total, availableBytes: storage.available,
                       purgeableBytes: SpaceLens.purgeableSpace()),
            memory: Memory(totalBytes: memory.total, usedBytes: memory.used, swapUsedBytes: memory.swapUsed,
                           pressure: pressure(level: memory.pressureLevel)),
            battery: SystemMonitor.battery().map {
                Battery(percent: $0.percent, charging: $0.isCharging, pluggedIn: $0.isPluggedIn,
                        healthPercent: $0.healthPercent, cycleCount: $0.cycleCount, temperatureCelsius: $0.temperature)
            },
            trash: TrashSize.shared.read().map { Trash(bytes: $0.size, apps: $0.apps) },
            uptimeSeconds: Int(SystemMonitor.uptime()))
    }

    /// `kern.memorystatus_vm_pressure_level`: 1 normal, 2 warning, 4 critical.
    static func pressure(level: Int) -> String {
        level >= 4 ? "critical" : level >= 2 ? "high" : "normal"
    }

    var text: String {
        let size = FileSize.format
        var lines = ["Disk      \(size(disk.availableBytes)) available of \(size(disk.totalBytes)) on \(Output.plain(disk.name))"
                        + (disk.purgeableBytes.map { ", \(size($0)) of it purgeable" } ?? ""),
                     "Memory    \(size(memory.usedBytes)) used of \(size(memory.totalBytes)), pressure \(memory.pressure), "
                        + "swap \(size(memory.swapUsedBytes))"]
        if let battery {
            let state = battery.charging ? "charging" : battery.pluggedIn ? "plugged in" : "on battery"
            lines.append("Battery   \(battery.percent)%, \(state)"
                            + (battery.healthPercent.map { ", health \($0)%" } ?? "")
                            + (battery.cycleCount.map { ", \($0) cycles" } ?? ""))
        }
        lines.append("Trash     " + (trash.map { size($0.bytes) } ?? "unknown without Full Disk Access"))
        let hours = uptimeSeconds / 3600
        lines.append("Uptime    \(hours / 24) d \(hours % 24) h")
        return lines.joined(separator: "\n")
    }
}

struct StatusCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "status", abstract: "Disk, memory, battery and Trash.")

    @Flag(help: "Print JSON.")
    var json = false

    func run() throws {
        let report = StatusReport.current()
        Output.show(json ? try Output.json(report) : report.text)
    }
}
