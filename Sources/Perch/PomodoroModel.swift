import Foundation
import Combine

/// Minimal pomodoro: fixed-length focus runs with pause/resume. Pure logic — the
/// "now" clock is injectable so behaviour is unit-testable without waiting.
final class PomodoroModel: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var remaining: TimeInterval
    @Published var length: TimeInterval

    private var endDate: Date?
    private var timer: AnyCancellable?
    private let now: () -> Date

    init(length: TimeInterval = 25 * 60, now: @escaping () -> Date = Date.init) {
        self.length = length
        self.remaining = length
        self.now = now
    }

    /// 0…1 — how much of the run has elapsed (drives the collapsed glow).
    var progress: Double {
        guard length > 0 else { return 0 }
        return min(1, max(0, 1 - remaining / length))
    }

    var isActive: Bool { isRunning || remaining < length }

    func start() {
        guard !isRunning else { return }
        endDate = now().addingTimeInterval(remaining)
        isRunning = true
        timer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.tick() }
        tick()
    }

    func pause() {
        guard isRunning else { return }
        tick()
        isRunning = false
        timer = nil
        endDate = nil
    }

    func reset() {
        isRunning = false
        timer = nil
        endDate = nil
        remaining = length
    }

    func tick() {
        guard isRunning, let end = endDate else { return }
        remaining = max(0, end.timeIntervalSince(now()))
        if remaining == 0 {
            // Natural completion resets fully — `isActive` must return false or
            // the island wedges in its minimal glow forever after every session.
            isRunning = false
            timer = nil
            endDate = nil
            remaining = length
        }
    }

    var clockText: String {
        let r = Int(remaining.rounded())
        return String(format: "%02d:%02d", r / 60, r % 60)
    }
}
