import ArgumentParser
import Foundation

/// The folder a command looks in.
enum Folder {
    static func url(_ path: String) -> URL { URL(fileURLWithPath: path).standardizedFileURL }

    static func validate(_ path: String) throws {
        var isFolder: ObjCBool = false
        if !FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) || !isFolder.boolValue {
            throw ValidationError("No folder at '\(path)'.")
        }
    }

    /// A folder that cannot be listed would give an empty result that reads as "nothing there".
    static func requireReadable(_ url: URL) throws {
        if (try? FileManager.default.contentsOfDirectory(atPath: url.path)) == nil {
            Output.error("Not allowed to read '\(Output.plain(url.path))'. See 'tidymac doctor'.")
            throw ExitCode(CommandLineTool.noPermission)
        }
    }
}

/// A size such as "500M" or "1.5G", in the decimal units the Finder shows.
struct ByteSize: ExpressibleByArgument {
    let bytes: Int64

    init(bytes: Int64) { self.bytes = bytes }

    init?(argument: String) {
        var text = argument.uppercased()
        if text.hasSuffix("B") { text.removeLast() }
        let units: [Character: Double] = ["K": 1e3, "M": 1e6, "G": 1e9, "T": 1e12]
        var factor = 1.0
        if let last = text.last, let unit = units[last] { factor = unit; text.removeLast() }
        guard let number = Double(text), number >= 0, number * factor < 1e18 else { return nil }
        bytes = Int64(number * factor)
    }

    var defaultValueDescription: String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}

/// An age such as "30d", "2w", "6m" or "1y".
struct Age: ExpressibleByArgument {
    let seconds: TimeInterval

    init?(argument: String) {
        let days: [Character: Double] = ["d": 1, "w": 7, "m": 30, "y": 365]
        guard let unit = argument.last.flatMap({ days[$0] }), let count = Int(argument.dropLast()), count > 0 else { return nil }
        seconds = Double(count) * unit * 86_400
    }
}
