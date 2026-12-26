import Foundation

/// Decides what to do about what is plugged in. It only thinks, so every case can be tested without a cable.
public struct Presence {
    /// How things are with the current device. Busy is connected, or on the way.
    public enum Link { case idle, busy, failed, inUse }
    public enum Action: Equatable { case stay, forget, connect(DetectedDevice, quietly: Bool) }

    private var released: Set<UInt64> = []
    private var failures = 0
    private var nextTry = Date.distantPast

    public init() {}

    /// Somebody let go of these by hand: they wait for a click, or for being plugged in again.
    public mutating func letGo(_ ids: some Sequence<UInt64>) { released.formUnion(ids) }
    public mutating func choose(_ id: UInt64) { released.remove(id) }

    public mutating func connected() { (failures, nextTry) = (0, .distantPast) }
    public mutating func failed(now: Date = Date()) {
        failures += 1
        nextTry = now + Double(min(2 * failures, 15))
    }

    /// Somebody is looking: the next try does not wait.
    public mutating func hurry() { nextTry = .distantPast }

    public mutating func next(found: [DetectedDevice], current: DetectedDevice?, link: Link, takesOver: Bool, now: Date = Date()) -> Action {
        released.formIntersection(found.map(\.id))
        let free = found.first { !released.contains($0.id) }
        guard let current else { return free.map { .connect($0, quietly: false) } ?? .stay }
        if current.isSimulated { return free.map { .connect($0, quietly: false) } ?? .stay }
        guard let same = found.first(where: { $0.id == current.id }) else { return free.map { .connect($0, quietly: false) } ?? .forget }
        switch link {
        case .idle, .busy: return .stay
        case .inUse where same.owner != nil && !(same.isHeldBySystem && takesOver): return .stay
        case .inUse, .failed: return now >= nextTry ? .connect(same, quietly: true) : .stay
        }
    }
}
