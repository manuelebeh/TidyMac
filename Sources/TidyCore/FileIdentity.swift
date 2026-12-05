import Darwin
import Foundation

/// What was at a path when the scan listed it, compared again right before the action: hours can pass in between.
public struct FileIdentity: Hashable, Codable, Sendable {
    let device: dev_t
    let inode: ino_t
    let type: mode_t
    private let born: [Int]
    /// Size and modification time. Empty for a folder, whose own change whenever something is written inside it.
    private let content: [Int]

    /// Reads without following a link at the end. Nil when nothing there can be read.
    static func read(_ url: URL) -> FileIdentity? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        let type = info.st_mode & S_IFMT
        return FileIdentity(
            device: info.st_dev, inode: info.st_ino, type: type,
            born: [info.st_birthtimespec.tv_sec, info.st_birthtimespec.tv_nsec],
            content: type == S_IFDIR ? [] : [Int(info.st_size), info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec])
    }

    /// Whether this is still the kind of thing `other` was, on the same volume.
    func isSameKind(as other: FileIdentity) -> Bool { device == other.device && type == other.type }
}
