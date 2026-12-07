import Foundation

public enum FileSize {
    /// Allocated size of a file or a whole directory tree. Does not follow symlinks, counts a file that has several
    /// names once, and leaves out volumes mounted inside the folder: what is on them takes no room here.
    public static func allocated(_ url: URL, fm: FileManager = .default) -> Int64 {
        measure(url, fm: fm).total
    }

    /// What tells one file from another, whatever name it is reached by.
    struct FileKey: Hashable, Sendable { let device: Int32; let inode: UInt64 }

    /// `allocated`, with the files that have other names, so that several folders can count each of them once.
    static func measure(_ url: URL, fm: FileManager = .default) -> (total: Int64, linked: [FileKey: Int64]) {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isDirectoryKey, .isSymbolicLinkKey,
                                      .isVolumeKey, .linkCountKey]
        var linked: [FileKey: Int64] = [:]
        var total: Int64 = 0
        func add(_ u: URL, _ v: URLResourceValues?) {
            let size = Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
            var info = stat()
            if v?.isDirectory != true, (v?.linkCount ?? 1) > 1, lstat(u.path, &info) == 0 {
                let key = FileKey(device: info.st_dev, inode: info.st_ino)
                if linked[key] != nil { return }
                linked[key] = size
            }
            total += size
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
