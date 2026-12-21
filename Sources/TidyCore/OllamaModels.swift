import Foundation

/// The models Ollama holds. A manifest, at `<host>/<namespace>/<model>/<tag>`, lists the blobs its model is made of,
/// and models built on the same base list the same ones.
enum OllamaModels {
    struct Model {
        /// What `ollama rm` takes.
        let name: String
        let manifest: URL
        /// The blobs no other model lists: what removing this one gives back.
        let own: Int64
        /// The blobs other models list too, which stay.
        let shared: Int64
        /// Each of those blobs, with the models (by name) that list it, this one included.
        let sharedBlobs: [(blob: String, bytes: Int64, users: Set<String>)]
    }

    /// Where Ollama keeps its models: `OLLAMA_MODELS` when it names a folder, else `~/.ollama/models`. An app opened from
    /// the Finder does not see the shell's variables, so the one the login session holds is read too.
    static func root(home: URL, environment: [String: String] = ProcessInfo.processInfo.environment,
                     session: () -> String? = { loginSessionModels }) -> URL {
        let standard = home.appendingPathComponent(".ollama/models")
        guard var custom = (environment["OLLAMA_MODELS"] ?? session())?.trimmingCharacters(in: .whitespacesAndNewlines),
              !custom.isEmpty else { return standard }
        if custom == "~" || custom.hasPrefix("~/") { custom = home.path + custom.dropFirst() }
        var isFolder: ObjCBool = false
        guard custom.hasPrefix("/"), FileManager.default.fileExists(atPath: custom, isDirectory: &isFolder), isFolder.boolValue
        else { return standard }
        return URL(fileURLWithPath: custom).standardizedFileURL
    }

    /// Read once: asking `launchctl` for each folder of a scan would be slow.
    private static let loginSessionModels = sessionValue("OLLAMA_MODELS")

    /// The models folder when `OLLAMA_MODELS` moves it away from the standard one.
    static func customRoot(home: URL, environment: [String: String] = ProcessInfo.processInfo.environment,
                           session: () -> String? = { loginSessionModels }) -> URL? {
        let found = root(home: home, environment: environment, session: session)
        return found == home.appendingPathComponent(".ollama/models").standardizedFileURL ? nil : found
    }

    private static func sessionValue(_ name: String) -> String? {
        let out = Shell.run("/bin/launchctl", ["getenv", name], timeout: 5)
        return out.status == 0 ? out.output.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }

    /// Whether a server answers where `ollama rm` would ask: it only talks to a running one.
    static func serverIsRunning(environment: [String: String] = ProcessInfo.processInfo.environment,
                                session: () -> String? = { sessionValue("OLLAMA_HOST") }) -> Bool {
        var host = "127.0.0.1", port = "11434"
        if var set = (environment["OLLAMA_HOST"] ?? session())?.trimmingCharacters(in: .whitespaces), !set.isEmpty {
            if let range = set.range(of: "://") { set = String(set[range.upperBound...]) }
            set = set.split(separator: "/").first.map(String.init) ?? set
            let parts = set.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            if parts.count == 2 {
                if !parts[0].isEmpty, parts[0] != "0.0.0.0" { host = parts[0] }
                if parts[1].allSatisfy(\.isNumber), !parts[1].isEmpty { port = parts[1] }
            } else if parts.count == 1, !parts[0].isEmpty, parts[0] != "0.0.0.0" { host = parts[0] }
        }
        guard host.range(of: #"^[A-Za-z0-9.-]+$"#, options: .regularExpression) != nil else { return false }
        return Shell.run("/usr/bin/nc", ["-z", "-G", "2", host, port], timeout: 5).status == 0
    }

    private struct Entry {
        let name: String
        let manifest: URL
        let blobs: Set<String>
    }

    /// Ollama 0.40 writes in `manifests-v2`, as links to the manifest kept among the blobs; older versions wrote plain
    /// files in `manifests`. The newer one wins when a model is in both, as Ollama does.
    static func list(root: URL) -> [Model] {
        let blobs = root.appendingPathComponent("blobs")
        var order: [String] = [], entries: [String: Entry] = [:]
        // Every blob a model's manifests name, the shadowed ones included: none of them is another model's alone.
        var used: [String: Set<String>] = [:]
        for tree in ["manifests-v2", "manifests"] {
            for found in manifests(in: root.appendingPathComponent(tree)) {
                guard let listed = listedBlobs(found.url, blobs: blobs) else { continue }
                let key = found.name.lowercased()
                used[key, default: []].formUnion(listed)
                guard entries[key] == nil else { continue }
                order.append(key)
                entries[key] = Entry(name: found.name, manifest: found.url, blobs: listed)
            }
        }
        var users: [String: Int] = [:]
        for blob in used.values.flatMap({ $0 }) { users[blob, default: 0] += 1 }
        var sizes: [String: Int64] = [:]
        func size(_ blob: String) -> Int64 {
            if let known = sizes[blob] { return known }
            let read = FileSize.allocated(blobs.appendingPathComponent(blob))
            sizes[blob] = read
            return read
        }
        // The models that list each blob, by name.
        var namesOf: [String: Set<String>] = [:]
        for (key, blobs) in used { for blob in blobs { namesOf[blob, default: []].insert(entries[key]?.name ?? key) } }
        return order.compactMap { entries[$0] }.map { entry in
            var own: Int64 = 0, shared: Int64 = 0
            var sharedBlobs: [(blob: String, bytes: Int64, users: Set<String>)] = []
            for blob in entry.blobs {
                if users[blob] == 1 { own += size(blob) } else {
                    shared += size(blob)
                    sharedBlobs.append((blob, size(blob), namesOf[blob] ?? []))
                }
            }
            return Model(name: entry.name, manifest: entry.manifest, own: own, shared: shared, sharedBlobs: sharedBlobs)
        }
    }

    private static func manifests(in tree: URL) -> [(name: String, url: URL)] {
        func kids(_ url: URL) -> [URL] {
            Paths.children(url, hidden: true).sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        return kids(tree).flatMap { host in
            kids(host).flatMap { namespace in
                kids(namespace).flatMap { model in
                    kids(model).compactMap { tag in
                        name(host: host.lastPathComponent, namespace: namespace.lastPathComponent,
                             model: model.lastPathComponent, tag: tag.lastPathComponent).map { ($0, tag) }
                    }
                }
            }
        }
    }

    /// The name as Ollama shows it, or nil for what it does not accept, such as the `._27b` files macOS leaves on some
    /// disks.
    static func name(host: String, namespace: String, model: String, tag: String) -> String? {
        let host = host.replacingOccurrences(of: "%3A", with: ":")
        let valid = { (part: String) in part.range(of: #"^[A-Za-z0-9_][A-Za-z0-9_.:-]*$"#, options: .regularExpression) != nil }
        guard [host, namespace, model, tag].allSatisfy(valid) else { return nil }
        // The second is what `manifests-v2` calls the first.
        guard ["registry.ollama.ai", "ollama.com"].contains(host.lowercased()) else { return "\(host)/\(namespace)/\(model):\(tag)" }
        return namespace.lowercased() == "library" ? "\(model):\(tag)" : "\(namespace)/\(model):\(tag)"
    }

    /// The file names in `blobs` a manifest stands for, or nil when it cannot be read. A link is only followed to one
    /// of those.
    private static func listedBlobs(_ manifest: URL, blobs: URL) -> Set<String>? {
        var found: Set<String> = []
        var file = manifest
        if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: manifest.path) {
            let resolved = URL(fileURLWithPath: target, relativeTo: manifest.deletingLastPathComponent()).standardizedFileURL
            let name = resolved.lastPathComponent
            guard isBlob(name), RemovalGuard.resolved(resolved.deletingLastPathComponent().path) == RemovalGuard.resolved(blobs.path)
            else { return nil }
            found.insert(name)
            file = blobs.appendingPathComponent(name)
        }
        guard let json = object(file) else { return nil }
        // A list of manifests, one per runner, names each as a blob of its own.
        let children = json["manifests"] as? [[String: Any]] ?? []
        for child in children.compactMap(blobName) {
            found.insert(child)
            if let inner = object(blobs.appendingPathComponent(child)) { found.formUnion(parts(inner)) }
        }
        found.formUnion(parts(json))
        return found
    }

    private static func parts(_ manifest: [String: Any]) -> [String] {
        let layers = manifest["layers"] as? [[String: Any]] ?? []
        return (layers + [manifest["config"] as? [String: Any] ?? [:]]).compactMap(blobName)
    }

    private static func blobName(_ layer: [String: Any]) -> String? {
        (layer["digest"] as? String).map { $0.replacingOccurrences(of: ":", with: "-") }.flatMap { isBlob($0) ? $0 : nil }
    }

    private static func isBlob(_ name: String) -> Bool {
        name.range(of: #"^sha256-[0-9a-f]+$"#, options: .regularExpression) != nil
    }

    private static func object(_ url: URL) -> [String: Any]? {
        (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
}
