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

    /// `allocated`, with what is shared with other names or clones and how many bytes of it, so that several folders
    /// can count each of them once. A file with several names is shared in full; a clone shares its data blocks
    /// (what it holds of its own, such as a resource fork, still counts). The first one met pays for them.
    static func measure(_ url: URL, fm: FileManager = .default) -> (total: Int64, linked: [SharedKey: Int64]) {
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
            return (total, linked)
        }
        guard let e = fm.enumerator(at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) else {
            return (0, [:])
        }
        for case let u as URL in e {
            let v = try? u.resourceValues(forKeys: Set(keys))
            if v?.isDirectory == true, v?.isVolume == true { e.skipDescendants(); continue }
            add(u, v)
        }
        return (total, linked)
    }

    /// Sizes of several folders, measured side by side: big trees can hold hundreds of thousands of files.
    public static func allocated(all urls: [URL]) -> [Int64] {
        var sizes = [Int64](repeating: 0, count: urls.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: urls.count) { i in
            let size = allocated(urls[i])
            lock.lock(); sizes[i] = size; lock.unlock()
        }
        return sizes
    }

    public static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
