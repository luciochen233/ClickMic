import Foundation

/// Passes progress from 0 to 1 on to everyone who waits. It never goes back and never calls more often than 20 times a second.
///
/// The listeners are called under the lock, so that the values arrive in order and none arrives after `remove`.
final class ProgressMeter: @unchecked Sendable {
    private static let interval: Duration = .milliseconds(50)
    private let lock = NSLock()
    private var current = 0.0
    private var lastCall: ContinuousClock.Instant?
    private var listeners: [UUID: @Sendable (Double) -> Void] = [:]

    var value: Double { lock.withLock { current } }

    /// Calls the listener with the current value at once.
    func add(_ listener: @escaping @Sendable (Double) -> Void, as id: UUID = UUID()) {
        lock.withLock {
            listeners[id] = listener
            listener(current)
        }
    }

    func remove(_ id: UUID) {
        lock.withLock { listeners[id] = nil }
    }

    func update(_ value: Double) {
        lock.withLock {
            let value = min(value, 1)
            guard value > current else { return }
            current = value
            let now = ContinuousClock.now
            if value < 1, let lastCall, now - lastCall < Self.interval { return }
            lastCall = now
            listeners.values.forEach { $0(value) }
        }
    }
}
