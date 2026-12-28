import Foundation

/// Tells work that runs on a plain thread (not in a Swift task) that it should stop. `Task.isCancelled` says nothing
/// there, and work that blocks on files or on a program must not hold one of the few threads of the task pool.
final class CancelToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    /// Whether it stops a program that only reads something, as well as one the user asked for. A scan that is stopped or
    /// gives up wants both. A removal in progress does not: stopping `launchctl print` half way would read as "not loaded".
    let stopsReaders: Bool

    init(stopsReaders: Bool) { self.stopsReaders = stopsReaders }

    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
}

enum Cancellation {
    private static let key = "TidyMac.cancelToken"

    /// The token of the work running on this thread, if it was started by `offload` or `withDeadline`.
    static var current: CancelToken? { Thread.current.threadDictionary[key] as? CancelToken }

    /// Whether the work running here was asked to stop: its task was cancelled, or its token.
    static var isRequested: Bool { Task.isCancelled || current?.isCancelled == true }

    /// Runs `work` with `token` as the one it checks. Threads of a pool are reused, so it is taken off afterwards.
    static func with<T>(_ token: CancelToken?, _ work: () -> T) -> T {
        let previous = current
        Thread.current.threadDictionary[key] = token
        defer { Thread.current.threadDictionary[key] = previous }
        return work()
    }

    /// Carries a closure or a result across a thread hop. The caller is the one who knows it is safe.
    final class Unchecked<Value>: @unchecked Sendable {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    /// Runs blocking `work` on a Dispatch thread and waits for it without holding a thread of the task pool. When the task
    /// is cancelled the work's token is cancelled, which stops the programs and folder walks it started.
    static func offload<T>(stopsReaders: Bool, _ work: @escaping () -> T) async -> T {
        let token = CancelToken(stopsReaders: stopsReaders)
        let job = Unchecked(work)
        let result = Unchecked<T?>(nil)
        await withTaskCancellationHandler {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    result.value = with(token) { job.value() }
                    done.resume()
                }
            }
        } onCancel: { token.cancel() }
        return result.value!
    }
}

/// Runs blocking work that only reads something (files, a program) on a thread of its own, for a screen or a scan: the task
/// pool has one thread per processor, and a few readings that hold them delay every other task of the app.
/// When the task is cancelled, by Stop or by SwiftUI once a screen is left, the programs and the folder walks it started are
/// stopped, and the answer is nil: what it got to is not one. Never for a removal, which must not be cut short. It waits for
/// as long as the work takes; `withDeadline` is for what a scan can do without.
/// A task local, such as `Toolbox.root`, has its default value in `work`: read it before.
public func readInBackground<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T? {
    guard !Task.isCancelled else { return nil }
    let answer = await Cancellation.offload(stopsReaders: true, work)
    return Task.isCancelled ? nil : answer
}

extension Cancellation {
    /// Every process started, directly or not, by `pid`. Taken before the parent is ended, since its children are
    /// handed to launchd as soon as it is gone.
    static func descendants(of pid: Int32) -> [Int32] {
        var found: [Int32] = []
        var queue = [pid]
        while let next = queue.popLast() {
            var children = [pid_t](repeating: 0, count: 256)
            // It takes a size in bytes and answers with a number of processes. A full list may lack some: ask with more room.
            var count = Int(proc_listchildpids(next, &children, Int32(children.count * MemoryLayout<pid_t>.size)))
            while count >= children.count {
                children = [pid_t](repeating: 0, count: children.count * 2)
                count = Int(proc_listchildpids(next, &children, Int32(children.count * MemoryLayout<pid_t>.size)))
            }
            for child in children.prefix(max(count, 0)) where child > 0 && !found.contains(child) {
                found.append(child); queue.append(child)
            }
        }
        return found
    }
}
