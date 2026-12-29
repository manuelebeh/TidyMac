import Combine
import Foundation

/// The processor load, for every screen that shows it. A load is what happened between two readings, so two screens that
/// each read for themselves show two different ones. Here a reading asked for by one is shown by all, and nothing is read
/// when no screen asks.
@MainActor
public final class ProcessorLoad: ObservableObject {
    public static let shared = ProcessorLoad()
    @Published public private(set) var cpu = SystemMonitor.CPU(user: 0, system: 0, idle: 1, uptime: SystemMonitor.uptime(), isRecent: false)
    private let read: () -> SystemMonitor.CPU
    private let pause: Duration
    private var secondReading: Task<Void, Never>?

    /// The pause is a little more than the half second `LoadMeter` asks for.
    init(pause: Duration = .milliseconds(600), read: @escaping () -> SystemMonitor.CPU = SystemMonitor.cpu) {
        self.pause = pause; self.read = read
    }

    /// Asked by each screen at its own pace while it is seen. The first time in a while it takes two readings to know the
    /// load: the second one comes by itself, sooner than the screen would ask again.
    public func refresh() {
        cpu = read()
        guard !cpu.isRecent, secondReading == nil else { return }
        secondReading = Task {
            try? await Task.sleep(for: pause)
            cpu = read()
            secondReading = nil
        }
    }
}
