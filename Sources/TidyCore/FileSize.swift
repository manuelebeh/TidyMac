import Foundation

public enum FileSize {
    /// Allocated size of a file or a whole directory tree. Does not follow symlinks, counts a file that has several
    /// names once, counts the data APFS clones share once, and leaves out volumes mounted inside the folder: what is on
    /// them takes no room here.
    public static func allocated(_ url: URL, fm: FileManager = .default) -> Int64 {
        measure(url, fm: fm).total
    }

    /// What several names or copies of the same data have in common, whatever name they are reached by.
    enum SharedKey: Hashable, Sendable {
        /// A file with more than one name.
        case link(device: Int32, inode: UInt64)
        /// APFS copies made by `clonefile` (Finder duplicates, `cp -c`): each has its own name and inode, but they hold
        /// the same blocks until one of them is changed.
        case clone(device: Int32, id: UInt64)
    }

    /// Smaller files are not asked about their clones: it takes a system call each, trees hold millions of them (it
    /// made `analyze` of a developer folder 25 % slower at 32 KB), and what they could share is too little to show.
    static let cloneMinimum: Int64 = 1_048_576

    /// The blocks a file shares with its APFS clones: the clone group and how much of the file's size they make up.
    static func cloneData(atPath path: String) -> (id: UInt64, bytes: Int64)? {
        var list = attrlist()
        list.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        list.fileattr = attrgroup_t(ATTR_FILE_DATAALLOCSIZE)
        list.forkattr = attrgroup_t(ATTR_CMNEXT_CLONEID | ATTR_CMNEXT_EXT_FLAGS)
        return withUnsafeTemporaryAllocation(of: UInt32.self, capacity: 7) { storage in
            let buffer = UnsafeMutableRawBufferPointer(storage)
            guard getattrlist(path, &list, buffer.baseAddress, buffer.count,
                              UInt32(FSOPT_NOFOLLOW | FSOPT_ATTR_CMN_EXTENDED)) == 0, storage[0] == UInt32(buffer.count) else { return nil }
            let data = buffer.loadUnaligned(fromByteOffset: 4, as: Int64.self)
            let id = buffer.loadUnaligned(fromByteOffset: 12, as: UInt64.self)
            let flags = buffer.loadUnaligned(fromByteOffset: 20, as: UInt64.self)
            guard data > 0, id != 0, flags & UInt64(EF_MAY_SHARE_BLOCKS) != 0 else { return nil }
            return (id, data)
        }
    }

    /// How far a measure has got, for whoever watches it: a read stuck behind a privacy prompt stops moving it.
    final class Progress: @unchecked Sendable {
        private let lock = NSLock()
        private var entries = 0, stopped = false, began = false
        var count: Int { lock.lock(); defer { lock.unlock() }; return entries }
        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
        /// The measure is running: before this it is only waiting for a thread, which says nothing about the disk.
        var hasStarted: Bool { lock.lock(); defer { lock.unlock() }; return began }
        func begin() { lock.lock(); began = true; lock.unlock() }
        func tick() { lock.lock(); entries += 1; lock.unlock() }
        func cancel() { lock.lock(); stopped = true; lock.unlock() }
    }

    /// What macOS refused to read while measuring.
    enum Denied: Sendable { case nothing, partly, wholly }

    private final class Refusals: @unchecked Sendable { var some = false, root = false }

    static func isRefusal(_ error: Error) -> Bool {
        let e = error as NSError
        func refusal(_ e: NSError) -> Bool {
            (e.domain == NSCocoaErrorDomain && (e.code == NSFileReadNoPermissionError || e.code == NSFileWriteNoPermissionError))
                || (e.domain == NSPOSIXErrorDomain && (e.code == Int(EPERM) || e.code == Int(EACCES)))
        }
        return refusal(e) || (e.userInfo[NSUnderlyingErrorKey] as? NSError).map(refusal) == true
    }

    /// `allocated`, with what is shared with other names or clones and how many bytes of it, so that several folders
    /// can count each of them once. A file with several names is shared in full; a clone shares its data blocks
    /// (what it holds of its own, such as a resource fork, still counts). The first one met pays for them.
    static func measure(_ url: URL, fm: FileManager = .default,
                        progress: Progress? = nil) -> (total: Int64, linked: [SharedKey: Int64], denied: Denied) {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isDirectoryKey, .isSymbolicLinkKey,
                                      .isRegularFileKey, .isVolumeKey, .linkCountKey]
        var linked: [SharedKey: Int64] = [:]
        var total: Int64 = 0
        // Clone groups met in this tree, with the names of files that have several (those are shared in full already).
        var cloneGroups = Set<SharedKey>()
        func add(_ u: URL, _ v: URLResourceValues?) {
            var counted = Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
            var info = stat()
            let named = v?.isDirectory != true && (v?.linkCount ?? 1) > 1
            if named {
                guard lstat(u.path, &info) == 0 else { total += counted; return }
                let key = SharedKey.link(device: info.st_dev, inode: info.st_ino)
                if linked[key] != nil { return }
                linked[key] = counted
            }
            if counted >= cloneMinimum, v?.isRegularFile == true, let clone = cloneData(atPath: u.path),
               named || lstat(u.path, &info) == 0 {
                let key = SharedKey.clone(device: info.st_dev, id: clone.id)
                let shared = min(counted, clone.bytes)
                if !cloneGroups.insert(key).inserted {
                    counted -= shared
                    if named { linked[.link(device: info.st_dev, inode: info.st_ino)] = counted }
                } else if !named {
                    linked[key] = shared
                }
            }
            total += counted
        }
        let top = try? url.resourceValues(forKeys: Set(keys))
        if top?.isDirectory != true || top?.isSymbolicLink == true {
            add(url, top)
            return (total, linked, .nothing)
        }
        let refusals = Refusals()
        let root = url.standardizedFileURL.path
        guard let e = fm.enumerator(at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { failed, error in
            if isRefusal(error) {
                refusals.some = true
                if failed.standardizedFileURL.path == root { refusals.root = true }
            }
            return true
        }) else {
            return (0, [:], .wholly)
        }
        var visited = 0
        for case let u as URL in e {
            progress?.tick()
            if progress?.isCancelled == true { break }
            // A scan that gave up, or was stopped, ends the walk. What it measured is not the size of the folder.
            visited += 1
            if visited & 255 == 0, Cancellation.isRequested { break }
            let v = try? u.resourceValues(forKeys: Set(keys))
            if v?.isDirectory == true, v?.isVolume == true { e.skipDescendants(); continue }
            add(u, v)
        }
        return (total, linked, refusals.root ? .wholly : refusals.some ? .partly : .nothing)
    }

    /// Sizes of several folders, measured side by side: big trees can hold hundreds of thousands of files.
    public static func allocated(all urls: [URL]) -> [Int64] {
        nonisolated(unsafe) var sizes = [Int64](repeating: 0, count: urls.count)
        let lock = NSLock()
        // The threads that do the work are not the one that was told to stop.
        let token = Cancellation.current
        DispatchQueue.concurrentPerform(iterations: urls.count) { i in
            let size = Cancellation.with(token) { allocated(urls[i]) }
            lock.lock(); sizes[i] = size; lock.unlock()
        }
        return sizes
    }

    public static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
