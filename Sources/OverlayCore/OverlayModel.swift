import Foundation

/// Thread-safe owner of the `Store`. `onChange` fires on the model queue only when the view changes,
/// so an unchanged heartbeat never reaches the UI.
public final class OverlayModel {
    private let queue = DispatchQueue(label: "overlay.model")
    private var store: Store
    private var published: [SectionView]?
    private let clock: () -> UInt64
    public var onChange: (([SectionView]) -> Void)?

    public init(sources: [SourceConfig], clock: @escaping () -> UInt64 = MonotonicClock.now) {
        store = Store(sources: sources)
        self.clock = clock
    }

    public func begin(_ id: String) -> UInt64 { queue.sync { store.begin(id) } }

    public func tick() { queue.async { self.store.expire(now: self.clock()); self.publish() } }
    public func streamUpdate(_ id: String, generation: UInt64, agents: [AgentRecord],
                             baseline: Bool = false, refresh: Bool = true) {
        queue.sync {
            guard store.begin(id) == generation else { return }
            if baseline { store.rebaseline(id) }
            store.succeed(id, generation: generation, agents: agents, now: clock(), refresh: refresh)
            publish()
        }
    }

    public func streamHeartbeat(_ id: String, generation: UInt64) {
        queue.sync {
            guard store.begin(id) == generation else { return }
            store.heartbeat(id, now: clock())
            publish()
        }
    }

    public func streamFailure(_ id: String, generation: UInt64, failure: ReadFailure) {
        queue.sync { store.fail(id, generation: generation, failure: failure); publish() }
    }

    public func wake() { queue.async { self.store.wake(); self.publish() } }

    public func snapshot() -> [SectionView] { queue.sync { store.view(now: clock()) } }

    private func publish() {
        let view = store.view(now: clock())
        guard view != published else { return }
        published = view
        onChange?(view)
    }

}
