import Foundation
import Security

/// What more than one app lives off, which uninstalling one of them must leave.
extension Uninstaller {
    /// Folders no uninstall offers: the sound libraries Apple's music apps share, and Steam's whole game library.
    static func neverOffered(_ url: URL, home: URL, system: URL) -> Bool {
        let real = { (u: URL) in u.resolvingSymlinksInPath().standardizedFileURL.path.lowercased() }
        let path = real(url)
        let shared = ["Library/Application Support/GarageBand", "Library/Application Support/Logic", "Library/Audio/Apple Loops"]
            .map { real(system.appendingPathComponent($0)) }
        return shared.contains { path == $0 || path.hasPrefix($0 + "/") }
            || path == real(home.appendingPathComponent("Library/Application Support/Steam"))
    }

    /// `jetbrains` in `com.jetbrains.intellij`.
    static func vendorPart(_ bundleID: String) -> String? {
        bundleID.split(separator: ".").dropFirst().first.map(String.init)
    }

    /// Whether `url` is a folder named after a vendor that has other apps here, such as Application Support/JetBrains.
    /// Each product's folder inside it is still matched on its own.
    static func isVendorFolder(_ url: URL, of vendors: Set<String>) -> Bool {
        ["Application Support", "Caches", "Logs"].contains(url.deletingLastPathComponent().lastPathComponent)
            && vendors.contains(url.lastPathComponent.lowercased())
    }

    /// The app groups declared by the signatures of an app and of what it embeds: an extension often declares a group
    /// its app does not.
    static func declaredAppGroups(of app: URL, fm: FileManager = .default) -> Set<String> {
        let embedded = ["PlugIns", "XPCServices", "Helpers", "Library/LoginItems"].flatMap {
            (try? fm.contentsOfDirectory(at: app.appendingPathComponent("Contents/" + $0), includingPropertiesForKeys: nil)) ?? []
        }
        return ([app] + embedded).reduce(into: Set<String>()) { groups, bundle in
            var code: SecStaticCode?
            var info: CFDictionary?
            guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess, let code,
                  SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
                  let entitlements = (info as? [String: Any])?[kSecCodeInfoEntitlementsDict as String] as? [String: Any],
                  let declared = entitlements["com.apple.security.application-groups"] as? [String] else { return }
            groups.formUnion(declared)
        }
    }
}
