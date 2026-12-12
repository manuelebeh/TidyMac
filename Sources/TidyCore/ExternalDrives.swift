import Foundation

/// What the Finder and macOS scatter on a drive that is not the Mac's own: `.DS_Store` files, and the `._name` files
/// that macOS writes beside `name` on a drive that cannot keep a file's tags and extended attributes itself.
///
/// Only an external, writable drive counts (`diskutil info -plist`: `Internal` false, a bus that is not a network or a
/// disk image), and the Trash of a drive (`.Trashes`) is never looked into. Only the Toolbox's External Drives tool reads
/// these drives: no Cleanup scan does. What goes is deleted for good, since a drive's Trash stays on the drive.
enum ExternalDrives {
    struct Volume: Equatable, Sendable {
        let url: URL
        /// `FilesystemType` of the volume: `exfat`, `msdos`, `ntfs`, `apfs`, `hfs`.
        let format: String

        /// A drive of another format keeps no tags of its own: its `._name` files hold those of `name`.
        var keepsTagsInSideFiles: Bool { !["apfs", "hfs"].contains(format.lowercased()) }
    }

    /// Folders at the root of a drive that belong to macOS and are never looked into. `.TemporaryItems` has its own rule.
    static let rootFolders: Set<String> = [".Trashes", ".Spotlight-V100", ".fseventsd", ".DocumentRevisions-V100", ".AppInstallationStaging",
                                           ".TemporaryItems", ".PKInstallSandboxManager", ".MobileBackups", ".VolumeIcon.icns"]
    static let walkLimit = 500_000
    static let timeLimit: TimeInterval = 60
    /// A file in `.TemporaryItems` is a left-over only when nothing wrote to it for this long.
    static let temporaryAge: TimeInterval = 7 * 86_400
    private static let notDrives: Set<String> = ["Disk Image", "SMB", "NFS", "AFP", "CIFS", "WebDAV"]

    // MARK: Which volumes

    /// The volume `diskutil info -plist` describes, or nil when it is not an external, writable drive of its own.
    static func decide(plist: Data, url: URL) -> Volume? {
        guard let info = (try? PropertyListSerialization.propertyList(from: plist, format: nil)) as? [String: Any],
              let internalDisk = info["Internal"] as? Bool, !internalDisk,
              let bus = info["BusProtocol"] as? String, !bus.isEmpty, !notDrives.contains(bus),
              info["WritableVolume"] as? Bool == true,
              let format = info["FilesystemType"] as? String, !format.isEmpty else { return nil }
        return Volume(url: url, format: format)
    }

    static func volume(at url: URL) -> Volume? {
        let r = Shell.run("/usr/sbin/diskutil", ["info", "-plist", url.path])
        return r.status == 0 ? decide(plist: Data(r.output.utf8), url: url) : nil
    }

    /// The drives mounted directly under /Volumes, none of them a link (the startup disk is one).
    static func volumes() -> [Volume] {
        Paths.children(URL(fileURLWithPath: "/Volumes")).filter { !isLink($0) }.compactMap { volume(at: $0) }
    }

    private static func isLink(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeSymbolicLink
    }

    // MARK: What is found

    struct Found: Sendable {
        /// `._name` files with no `name` beside them.
        var orphans: [URL] = []
        /// `._name` files beside their `name`: on a drive of another format, they hold its tags.
        var companions: [URL] = []
        var finderFiles: [URL] = []
        /// What `.TemporaryItems` holds that nothing has written to for a week.
        var temporary: [URL] = []
        var isEmpty: Bool { orphans.isEmpty && companions.isEmpty && finderFiles.isEmpty && temporary.isEmpty }
    }

    private static let appleDoubleMagic: [UInt8] = [0x00, 0x05, 0x16, 0x07]
    private static let finderMagic = Array("Bud1".utf8)

    /// Whether the file starts like an AppleDouble file (`._name`) or a Finder `.DS_Store`.
    static func looksLike(_ url: URL, name: String) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 8) else { return false }
        let bytes = [UInt8](head)
        if name == ".DS_Store" { return bytes.count == 8 && Array(bytes[4..<8]) == finderMagic }
        return bytes.count >= 4 && Array(bytes[0..<4]) == appleDoubleMagic
    }

    private static func isRegularFile(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeRegular
    }

    static func isMetadataName(_ name: String) -> Bool { name == ".DS_Store" || (name.hasPrefix("._") && name.count > 2) }

    /// What `volume` holds, or nil when it could not be looked through in time. Read with `readdir`: `FileManager` leaves
    /// `._name` files out of every listing, which are the ones wanted here.
    static func find(in volume: Volume, now: Date = Date(), limit: Int = walkLimit) -> Found? {
        var root = stat()
        guard lstat(volume.url.path, &root) == 0 else { return nil }
        let started = Date()
        var found = Found()
        var seen = 0
        var folders: [(path: String, atRoot: Bool)] = [(volume.url.path, true)]
        while let (folder, atRoot) = folders.popLast() {
            // A folder that cannot be opened is passed over.
            guard let stream = opendir(folder) else { continue }
            defer { closedir(stream) }
            while let entry = readdir(stream) {
                seen += 1
                if seen > limit { return nil }
                if seen % 2_000 == 0, Date().timeIntervalSince(started) > timeLimit { return nil }
                let name = withUnsafeBytes(of: &entry.pointee.d_name) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
                if name == "." || name == ".." { continue }
                let path = folder + "/" + name
                var type = entry.pointee.d_type
                var info = stat()
                if type == UInt8(DT_UNKNOWN), lstat(path, &info) == 0 {
                    type = info.st_mode & S_IFMT == S_IFDIR ? UInt8(DT_DIR) : info.st_mode & S_IFMT == S_IFREG ? UInt8(DT_REG) : UInt8(DT_LNK)
                }
                if type == UInt8(DT_DIR) {
                    if atRoot && rootFolders.contains(name) { continue }
                    // A package is a file to the Finder, and another volume mounted below is not this drive.
                    if (name as NSString).pathExtension == "app" { continue }
                    guard lstat(path, &info) == 0, info.st_dev == root.st_dev else { continue }
                    folders.append((path, false))
                } else if type == UInt8(DT_REG), isMetadataName(name) {
                    let url = URL(fileURLWithPath: path)
                    guard looksLike(url, name: name) else { continue }
                    if name == ".DS_Store" {
                        found.finderFiles.append(url)
                    } else {
                        var beside = stat()
                        let owner = folder + "/" + name.dropFirst(2)
                        if lstat(owner, &beside) == 0 { found.companions.append(url) } else { found.orphans.append(url) }
                    }
                }
            }
        }
        found.temporary = temporaryLeftovers(in: volume, now: now)
        return found
    }

    /// The entries of `.TemporaryItems` that nothing wrote to for a week. It may not be readable: then there are none.
    static func temporaryLeftovers(in volume: Volume, now: Date) -> [URL] {
        Paths.children(volume.url.appendingPathComponent(".TemporaryItems"), hidden: true).filter {
            !isLink($0) && newestChange($0).map { now.timeIntervalSince($0) >= temporaryAge } == true
        }
    }

    /// The newest change in `url` or below it; nil when it holds too many entries to look through.
    static func newestChange(_ url: URL, limit: Int = 20_000) -> Date? {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        var newest = (try? url.resourceValues(forKeys: keys))?.contentModificationDate ?? .distantFuture
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), errorHandler: { _, _ in true }) else { return newest }
        var count = 0
        for case let entry as URL in e {
            count += 1
            if count > limit { return nil }
            if let date = (try? entry.resourceValues(forKeys: keys))?.contentModificationDate, date > newest { newest = date }
        }
        return newest
    }

    // MARK: Before it goes

    /// Whether the path is of a kind this feature removes, judged on the text alone: `/Volumes/<drive>/…`, a `._name`
    /// or `.DS_Store` file, or something inside the drive's `.TemporaryItems`. Nothing in a Trash or another macOS folder.
    static func mayGoForGood(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard parts.count >= 3, parts[0] == "Volumes", !parts[1].isEmpty else { return false }
        let rest = Array(parts.dropFirst(2))
        if rest[0] == ".TemporaryItems" { return rest.count >= 2 }
        if rootFolders.contains(rest[0]) { return false }
        return isMetadataName(rest[rest.count - 1])
    }

    /// Why `url` must not be deleted now, or nil. `isExternal` says whether the drive it is on is still an external one.
    static func refusal(for url: URL, isExternal: (URL) -> Bool, now: Date = Date()) -> String? {
        let path = url.standardizedFileURL.path
        // Where it really is: the startup disk is also /Volumes/<name>, a link to "/".
        guard RemovalGuard.physicalPath(path) == path, mayGoForGood(path) else { return String(localized: "Protected folder") }
        let parts = path.split(separator: "/").map(String.init)
        let drive = URL(fileURLWithPath: "/Volumes/" + parts[1])
        guard !isLink(drive), isExternal(drive) else { return String(localized: "Not an external drive any more") }
        let name = url.lastPathComponent
        if parts[2] == ".TemporaryItems" {
            guard let last = newestChange(url), now.timeIntervalSince(last) >= temporaryAge else { return String(localized: "Changed since the scan") }
            return nil
        }
        return isRegularFile(url) && looksLike(url, name: name) ? nil : String(localized: "Changed since the scan")
    }
}

/// How the drive a file is on is judged again right before it goes.
struct ExternalVolumes: Sendable {
    var isExternal: @Sendable (URL) -> Bool

    static let live = ExternalVolumes(isExternal: { ExternalDrives.volume(at: $0) != nil })
}

extension ExternalDrives {
    static func groups() -> [ResultGroup] { groups(volumes: volumes()) }

    /// One group for all drives: per drive, up to four lines. A drive that could not be looked through in time says so.
    static func groups(volumes: [Volume], now: Date = Date(), limit: Int = walkLimit) -> [ResultGroup] {
        var items: [ResultItem] = []
        for volume in volumes {
            let name = volume.url.lastPathComponent
            guard let found = find(in: volume, now: now, limit: limit) else {
                items.append(ResultItem(id: "external:\(name):incomplete", title: name, subtitle: String(localized: "Too many files to look through in time: nothing is offered"),
                                        size: nil, action: .open(volume.url), selectedByDefault: false))
                continue
            }
            func item(_ kind: String, _ title: String, _ urls: [URL], ticked: Bool) {
                guard !urls.isEmpty else { return }
                let sizes = urls.map { FileSize.allocated($0) }
                items.append(ResultItem(id: "external:\(name):\(kind)", title: "\(name): \(title)",
                                        subtitle: String(localized: "\(urls.count) files, deleted for good"), size: sizes.reduce(0, +),
                                        url: volume.url, action: .deleteFiles(urls), selectedByDefault: ticked))
            }
            item("orphans", String(localized: "Orphaned ._ files"), found.orphans, ticked: true)
            item("finder", String(localized: ".DS_Store files"), found.finderFiles, ticked: true)
            item("temporary", String(localized: "Old temporary items"), found.temporary, ticked: true)
            // On a drive that keeps no tags itself, these hold the tags and extended attributes of the file beside them.
            item("companions", String(localized: "._ files of files still there"), found.companions, ticked: !volume.keepsTagsInSideFiles)
        }
        guard !items.isEmpty else { return [] }
        return [ResultGroup(id: "external-drives", title: String(localized: "External Drives"),
                            description: String(localized: "Finder and macOS leftovers on drives you plugged in: .DS_Store files and ._ files macOS writes beside files on a drive of another format. They are deleted for good, since a drive's Trash stays on the drive. A ._ file beside its file holds that file's tags on such a drive, so it is not ticked. The Trash of a drive is never touched."),
                            symbol: "externaldrive", items: items, verb: String(localized: "to review"))]
    }
}
