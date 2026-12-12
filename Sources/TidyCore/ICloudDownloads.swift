import Darwin
import Foundation

/// What was read about one iCloud file, fresh from disk.
struct ICloudFileState: Equatable, Sendable {
    var isRegularFile: Bool
    var isUbiquitous: Bool
    var isUploaded: Bool
    var hasConflicts: Bool
    var isDownloadedAndCurrent: Bool
    var allocatedBytes: Int64
    /// APFS `EF_IS_PURGEABLE`: the iCloud daemons set it on a downloaded copy they can drop and fetch again. A file set
    /// to Keep Downloaded, or one that shares its blocks with another, does not carry it.
    var isPurgeable: Bool
    var modified: Date?
    /// More than one name for the same file (`st_nlink` above 1).
    var hasOtherLinks = false

    /// Read afresh, past any value the scan cached. Nil when the file is gone.
    static func read(_ url: URL) -> ICloudFileState? {
        let path = url.standardizedFileURL.path
        // `lstat`, not resource values: a link must never stand in for a file.
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        let isRegular = info.st_mode & S_IFMT == S_IFREG
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [
            .isUbiquitousItemKey, .ubiquitousItemIsUploadedKey, .ubiquitousItemHasUnresolvedConflictsKey,
            .ubiquitousItemDownloadingStatusKey, .totalFileAllocatedSizeKey, .contentModificationDateKey,
        ])
        return ICloudFileState(
            isRegularFile: isRegular, isUbiquitous: values?.isUbiquitousItem == true,
            isUploaded: values?.ubiquitousItemIsUploaded == true, hasConflicts: values?.ubiquitousItemHasUnresolvedConflicts == true,
            isDownloadedAndCurrent: values?.ubiquitousItemDownloadingStatus == .current,
            allocatedBytes: Int64(values?.totalFileAllocatedSize ?? 0), isPurgeable: isRegular && hasPurgeableFlag(path),
            modified: values?.contentModificationDate, hasOtherLinks: isRegular && info.st_nlink > 1)
    }

    /// `EF_IS_PURGEABLE` from the file's extended flags, without following a link.
    static func hasPurgeableFlag(_ path: String) -> Bool {
        var request = attrlist(bitmapcount: u_short(ATTR_BIT_MAP_COUNT), reserved: 0, commonattr: 0, volattr: 0, dirattr: 0, fileattr: 0,
                               forkattr: attrgroup_t(ATTR_CMNEXT_EXT_FLAGS))
        // A 4-byte length, then the 8-byte flags, unaligned.
        var buffer = [UInt8](repeating: 0, count: 32)
        guard getattrlist(path, &request, &buffer, buffer.count, UInt32(FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW)) == 0 else { return false }
        let flags = buffer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt64.self) }
        return flags & UInt64(EF_IS_PURGEABLE) != 0
    }
}

/// Whether the copy of an iCloud file on this Mac may be dropped, which Finder calls Remove Download: the file stays in
/// iCloud and at its path, and opening it downloads it again. Nothing is deleted; the one way to lose data is to drop a
/// copy iCloud does not have yet, so every check is about that, and each runs again right before the removal.
enum ICloudDownloads {
    enum Decision: Equatable {
        case removable
        /// Gone, a folder or a link.
        case notAFile
        /// Another name for the same data, perhaps outside iCloud and open: it would become a placeholder too.
        case hasOtherLinks
        case notInICloud
        case hasConflicts
        /// iCloud does not have this version yet.
        case notUploaded
        /// Nothing on this Mac to remove, or only an older version.
        case notDownloaded
        /// macOS has not marked the copy as droppable: Keep Downloaded, or blocks shared with another file.
        case keptOnThisMac
        /// Changed in the last minutes, so it may still be on its way to iCloud.
        case changedRecently

        var reason: String? {
            switch self {
            case .removable: nil
            case .notAFile: String(localized: "Not a file")
            case .hasOtherLinks: String(localized: "Also linked from another place on this Mac")
            case .notInICloud: String(localized: "Not stored in iCloud")
            case .hasConflicts: String(localized: "Has a sync conflict")
            case .notUploaded: String(localized: "Not fully uploaded to iCloud yet")
            case .notDownloaded: String(localized: "Not downloaded on this Mac")
            case .keptOnThisMac: String(localized: "macOS keeps it on this Mac")
            case .changedRecently: String(localized: "Changed in the last few minutes")
            }
        }
    }

    /// How long a file has to lie unchanged: a save between the check and the removal is the one race left.
    static let quietPeriod: TimeInterval = 5 * 60
    static let minimumSize: Int64 = 50_000_000

    /// Pure, so that every branch can be tried without iCloud.
    static func decision(for state: ICloudFileState?, now: Date) -> Decision {
        guard let state, state.isRegularFile else { return .notAFile }
        guard !state.hasOtherLinks else { return .hasOtherLinks }
        guard state.isUbiquitous else { return .notInICloud }
        guard !state.hasConflicts else { return .hasConflicts }
        guard state.isUploaded else { return .notUploaded }
        guard state.isDownloadedAndCurrent, state.allocatedBytes > 0 else { return .notDownloaded }
        guard state.isPurgeable else { return .keptOnThisMac }
        // No date, or one in the future, has not lain quietly.
        guard let modified = state.modified, now.timeIntervalSince(modified) >= quietPeriod else { return .changedRecently }
        return .removable
    }

    /// iCloud Drive's own folder, which the usual walks skip with the rest of `~/Library`.
    static func driveRoot(home: URL) -> URL { home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs") }

    /// Large regular files directly or deeply inside iCloud Drive, hidden ones and packages left out. Without Full Disk
    /// Access macOS refuses the folder, and there is nothing to list.
    static func driveFiles(home: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey]
        guard let walk = FileManager.default.enumerator(at: driveRoot(home: home), includingPropertiesForKeys: keys,
                                                         options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in true }) else { return [] }
        return walk.compactMap { $0 as? URL }.filter { url in
            let v = try? url.resourceValues(forKeys: Set(keys))
            return v?.isRegularFile == true && Int64(v?.totalFileAllocatedSize ?? 0) >= minimumSize
        }
    }
}

/// Reads an iCloud file again right before its download is removed.
struct CloudFiles: Sendable {
    var state: @Sendable (URL) -> ICloudFileState?
    var now: @Sendable () -> Date = { Date() }

    static let live = CloudFiles(state: { ICloudFileState.read($0) })

    /// Why `url` must not lose its download now, or nil.
    func refusal(for url: URL) -> String? {
        ICloudDownloads.decision(for: state(url), now: now()).reason
    }
}

extension ClutterEngine {
    /// What Keep Only in iCloud may take: files of at least 50 MB in `files` (the usual index) and in iCloud Drive that
    /// every check says are droppable. Never ticked, never automatic, and what the Trash would do to them, deleting
    /// them from every device, is not offered.
    static func icloudDownloads(files: [FileInfo], home: URL, now: Date = Date(),
                                read: (URL) -> ICloudFileState? = { ICloudFileState.read($0) },
                                drive: [URL]? = nil) -> ResultGroup {
        var seen = Set<String>()
        let candidates = files.filter { $0.size >= ICloudDownloads.minimumSize }.map(\.url) + (drive ?? ICloudDownloads.driveFiles(home: home))
        let items = candidates.compactMap { url -> ResultItem? in
            guard seen.insert(RemovalGuard.resolved(url.path)).inserted else { return nil }
            let state = read(url)
            guard ICloudDownloads.decision(for: state, now: now) == .removable, let state else { return nil }
            let opened = state.modified.map { RelativeDateTimeFormatter().localizedString(for: $0, relativeTo: now) }
            return ResultItem(title: url.lastPathComponent,
                              subtitle: [Paths.abbreviate(url.deletingLastPathComponent()), opened.map { String(localized: "changed \($0)") }].compactMap { $0 }.joined(separator: " · "),
                              size: state.allocatedBytes, url: url, action: .evict(url), selectedByDefault: false)
        }
        return ResultGroup(id: "icloud-downloads", title: String(localized: "Keep Only in iCloud"),
                           description: String(localized: "Large iCloud files downloaded to this Mac. Removing the download frees the space: the file stays in iCloud and downloads again when you open it."),
                           symbol: "icloud.and.arrow.down", items: items.sorted { ($0.size ?? 0) > ($1.size ?? 0) }, verb: String(localized: "to review"))
    }
}
