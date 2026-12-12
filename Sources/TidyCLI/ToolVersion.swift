import Foundation
import MachO

/// The version is written into the tool when `bundle.sh` links it, as the section `__TEXT,__tidymac_ver`. The tool
/// then knows it wherever it is: inside the app, behind a link that Homebrew makes, or copied on its own.
///
/// It is not an embedded Info.plist on purpose: that would give the tool a bundle identifier, and the code that spares
/// the app's own cache and settings reads `Bundle.main.bundleIdentifier`.
enum ToolVersion {
    static let segment = "__TEXT"
    static let section = "__tidymac_ver"

    /// nil for a build that did not go through `bundle.sh`, such as `swift build`.
    static let current: String? = embedded()

    /// The text of the section, or nil: no section, an empty one, or bytes that are not text.
    static func parse(_ bytes: [UInt8]) -> String? {
        guard let text = String(bytes: bytes, encoding: .utf8) else { return nil }
        let version = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        return version.isEmpty ? nil : version
    }

    private static func embedded() -> String? {
        // Image 0 is the program that is running.
        guard let header = _dyld_get_image_header(0) else { return nil }
        var size: UInt = 0
        let data = header.withMemoryRebound(to: mach_header_64.self, capacity: 1) {
            getsectiondata($0, segment, section, &size)
        }
        guard let data, size > 0 else { return nil }
        return parse(Array(UnsafeBufferPointer(start: data, count: Int(size))))
    }
}
