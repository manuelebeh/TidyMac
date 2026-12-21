import Foundation

/// Why an item takes the room it does, and what to do about it: shown under each name in Storage Map.
public struct SpaceReason: Sendable, Equatable {
    public enum Kind: Sendable {
        /// Something macOS or the system needs.
        case system
        /// Another tool keeps this: it has its own way to shrink it.
        case managed
        /// Comes back by itself when needed.
        case rebuilds
        /// Probably no longer wanted.
        case unused
        /// The user's own; only the date is known.
        case yours
        /// Kept in iCloud: removing it removes it everywhere.
        case cloud
    }

    public let text: String
    public let kind: Kind
    /// What the tool that owns it offers, to run in a terminal.
    public var command: String?
    /// The TidyMac tool that deals with it (an id of `Toolbox`).
    public var tool: String?
}

extension SpaceLens {
    /// The reason for an item, from where it is, what it is called and when it was last opened. nil when nothing is known.
    public static func reason(for node: SpaceNode) -> SpaceReason? {
        reason(for: node, home: Paths.home, now: Date(), lastOpened: { Uninstaller.lastUsed($0) })
    }

    /// The more specific a rule, the earlier it comes. The order matters: a `node_modules` kept in iCloud says iCloud first,
    /// because removing it there removes it from every device.
    static func reason(for node: SpaceNode, home: URL, now: Date, lastOpened: (URL) -> Date?, inCloud: (URL) -> Bool = SpaceLens.isInCloud) -> SpaceReason? {
        guard !node.isUnmeasured else { return nil }
        let url = node.url.standardizedFileURL
        let path = url.path, h = home.standardizedFileURL.path
        let name = url.lastPathComponent
        let rel = path.hasPrefix(h + "/") ? String(path.dropFirst(h.count + 1)) : nil

        if rel == ".Trash" { return SpaceReason(text: String(localized: "Already in the Trash"), kind: .unused, tool: "trashBin") }
        if protection(of: url, home: home) == .essential {
            // Your own standard folders (Desktop, Documents…) cannot be removed from here, but they are not the system's.
            if let rel, !rel.contains("/"), rel != "Library" {
                return SpaceReason(text: String(localized: "One of your standard folders"), kind: .yours)
            }
            return SpaceReason(text: String(localized: "macOS and your apps need this"), kind: .system)
        }
        if inCloud(url) {
            return SpaceReason(text: String(localized: "Kept in iCloud: removing it removes it from all your devices"), kind: .cloud)
        }
        // `OLLAMA_MODELS` can put the models anywhere, outside the home folder included.
        if let custom = OllamaModels.customRoot(home: home), path == custom.path || path.hasPrefix(custom.path + "/") {
            return SpaceReason(text: String(localized: "Local AI models"), kind: .managed, command: "ollama rm <model>", tool: "aiClutter")
        }
        if let known = known(path: path, rel: rel, name: name) { return known }
        if let generated = generated(name: name, node: node) { return generated }
        if let file = file(url: url, node: node) { return file }
        guard let date = lastOpened(url) else { return nil }
        let days = now.timeIntervalSince(date) / 86_400
        let ago = RelativeDateTimeFormatter().localizedString(for: date, relativeTo: now)
        return SpaceReason(text: String(localized: "Last opened \(ago)"), kind: days > 182 ? .unused : .yours)
    }

    private static func known(path: String, rel: String?, name: String) -> SpaceReason? {
        func under(_ prefix: String) -> Bool { rel.map { $0 == prefix || $0.hasPrefix(prefix + "/") } ?? false }
        func make(_ text: String, _ kind: SpaceReason.Kind, command: String? = nil, tool: String? = nil) -> SpaceReason {
            SpaceReason(text: text, kind: kind, command: command, tool: tool)
        }
        if path == "/opt/homebrew" || path == "/usr/local/Cellar" || path == "/usr/local/Homebrew" || under("Library/Caches/Homebrew") {
            return make(String(localized: "Homebrew manages this: old versions can be removed"), .managed, command: "brew cleanup")
        }
        if under("Library/Developer/Xcode/DerivedData") {
            return make(String(localized: "Xcode build products: rebuilt on the next build"), .rebuilds, tool: "developerJunk")
        }
        if under("Library/Developer/Xcode/Archives") {
            return make(String(localized: "Archives of apps you built: keep the ones you may still need"), .unused, tool: "developerJunk")
        }
        if under("Library/Developer/Xcode/iOS DeviceSupport") {
            return make(String(localized: "Debug symbols for a device: Xcode fetches them again"), .rebuilds, tool: "developerJunk")
        }
        if under("Library/Developer/CoreSimulator") {
            return make(String(localized: "Simulators and their data"), .managed, command: "xcrun simctl delete unavailable", tool: "developerJunk")
        }
        if under("Library/Developer") { return make(String(localized: "Developer tools data"), .managed, tool: "developerJunk") }
        if under("Library/Caches") {
            return make(String(localized: "Caches: apps rebuild them when they need them"), .rebuilds, tool: "systemJunk")
        }
        if under("Library/Logs") { return make(String(localized: "Logs apps wrote"), .rebuilds, tool: "systemJunk") }
        if under("Library/Application Support/MobileSync/Backup") {
            return make(String(localized: "Backups of your iPhone or iPad"), .unused, tool: "deviceFiles")
        }
        if under("Library/Containers/com.docker.docker") || under(".docker") {
            return make(String(localized: "Docker's disk: it only shrinks when Docker is told to"), .managed, command: "docker system prune")
        }
        if under(".ollama") { return make(String(localized: "Local AI models"), .managed, command: "ollama rm <model>", tool: "aiClutter") }
        if under(".lmstudio") || under(".cache/lm-studio") {
            return make(String(localized: "Local AI models"), .managed, tool: "aiClutter")
        }
        if under(".cache/huggingface") {
            return make(String(localized: "Local AI models"), .managed, command: "huggingface-cli delete-cache", tool: "aiClutter")
        }
        if under(".npm") { return make(String(localized: "npm's download cache"), .rebuilds, command: "npm cache clean --force") }
        if under(".gradle") { return make(String(localized: "Gradle's downloads and caches: fetched again when needed"), .rebuilds) }
        if under(".cargo/registry") { return make(String(localized: "Rust crates downloaded by Cargo: fetched again when needed"), .rebuilds) }
        if under(".rustup") { return make(String(localized: "Rust toolchains"), .managed, command: "rustup toolchain list") }
        if under(".nvm") { return make(String(localized: "Node versions installed by nvm"), .managed, command: "nvm ls") }
        if under(".pyenv") { return make(String(localized: "Python versions installed by pyenv"), .managed, command: "pyenv versions") }
        if name.hasSuffix(".photoslibrary") { return make(String(localized: "Your Photos library: manage it in Photos"), .managed) }
        return nil
    }

    private static func generated(name: String, node: SpaceNode) -> SpaceReason? {
        guard node.isDirectory else { return nil }
        let text: String?
        switch name {
        case "node_modules": text = String(localized: "Rebuilds with npm install")
        case "Pods": text = String(localized: "Rebuilds with pod install")
        case "DerivedData": text = String(localized: "Xcode build products: rebuilt on the next build")
        case "venv", ".venv": text = String(localized: "A Python environment: recreate it with pip install")
        case "__pycache__": text = String(localized: "Python's compiled files: written again when needed")
        case ".git": return SpaceReason(text: String(localized: "A project's Git history: removing it loses the history"), kind: .yours)
        default: text = ClutterEngine.generatedFolders.contains(name) ? String(localized: "Generated by a build: the project makes it again") : nil
        }
        return text.map { SpaceReason(text: $0, kind: .rebuilds) }
    }

    private static func file(url: URL, node: SpaceNode) -> SpaceReason? {
        guard !node.isDirectory else { return nil }
        switch url.pathExtension.lowercased() {
        case "dmg", "pkg", "xip", "iso":
            return SpaceReason(text: String(localized: "An installer: not needed once the app is installed"), kind: .unused)
        case "zip", "tar", "gz", "tgz", "rar", "7z":
            guard url.deletingLastPathComponent().lastPathComponent == "Downloads" else { return nil }
            return SpaceReason(text: String(localized: "A downloaded archive: not needed once it is unpacked"), kind: .unused)
        default: return nil
        }
    }
}
