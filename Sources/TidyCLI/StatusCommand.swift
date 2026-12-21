import ArgumentParser
import Foundation
import TidyCore

struct StatusReport: TextReport {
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

    func text(_ paint: Paint) -> String {
        let size = FileSize.format
        let width = 24
        /// A labeled meter, its part as a percentage, then the details.
        func meter(_ label: String, _ fraction: Double, color: (String) -> String, _ details: String) -> String {
            let percent = String(Int((min(max(fraction, 0), 1) * 100).rounded()))
            let padded = String(repeating: " ", count: max(3 - percent.count, 0)) + percent + "%"
            return paint.dim(label) + paint.bar(fraction, width: width, color: color) + "  " + color(padded) + "   " + details
        }
        let used = max(disk.totalBytes - disk.availableBytes, 0)
        let diskFull = disk.totalBytes > 0 ? Double(used) / Double(disk.totalBytes) : 0
        var lines = [meter("Disk      ", diskFull, color: paint.fill(diskFull),
                           paint.bold(size(disk.availableBytes)) + paint.dim(" free of ") + size(disk.totalBytes)
                            + (disk.purgeableBytes.map { paint.separator + size($0) + paint.dim(" purgeable") } ?? "")
                            + paint.separator + paint.dim(Output.plain(disk.name)))]
        let memoryUsed = memory.totalBytes > 0 ? Double(memory.usedBytes) / Double(memory.totalBytes) : 0
        let pressure: (String) -> String = switch memory.pressure {
        case "critical": paint.red
        case "high": paint.amber
        default: paint.green
        }
        lines.append(meter("Memory    ", memoryUsed, color: pressure,
                           paint.bold(size(memory.usedBytes)) + paint.dim(" used of ") + size(memory.totalBytes)
                            + paint.separator + paint.dim("pressure ") + pressure(memory.pressure)
                            + paint.separator + paint.dim("swap ") + size(memory.swapUsedBytes)))
        if let battery {
            let state = battery.charging ? "charging" : battery.pluggedIn ? "plugged in" : "on battery"
            let charge: (String) -> String = if battery.charging { paint.accent } else if battery.percent <= 20 { paint.red }
                else if battery.percent <= 40 { paint.amber } else { paint.green }
            lines.append(meter("Battery   ", Double(battery.percent) / 100, color: charge,
                               state + (battery.healthPercent.map { paint.separator + paint.dim("health ") + "\($0)%" } ?? "")
                                + (battery.cycleCount.map { paint.separator + "\($0)" + paint.dim(" cycles") } ?? "")))
        }
        lines.append(paint.dim("Trash     ") + (trash.map { paint.bold(size($0.bytes)) } ?? paint.amber("unknown without Full Disk Access")))
        let hours = uptimeSeconds / 3600
        lines.append(paint.dim("Uptime    ") + "\(hours / 24) d \(hours % 24) h")
        lines += paint.hints([("tidymac scan", "what can go"), ("tidymac analyze", "where the space is"), ("tidymac doctor", "what tidymac can read")])
        return lines.joined(separator: "\n")
    }
}

struct StatusCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "status", abstract: "Disk, memory, battery and Trash.")

    @Flag(help: "Print JSON.")
    var json = false

    func run() throws {
        let report = StatusReport.current()
        try Output.show(report, json: json)
    }
}
