/// Why a read did not produce a usable snapshot. Never carries output content.
public enum ReadFailure: Equatable {
    case timeout, oversized, malformed
}

/// Compact human-readable time-in-state formatting for active agent rows.
public enum RowDuration {
    public static func label(elapsed: UInt64, status: DisplayStatus) -> String? {
        switch status {
        case .blocked, .working, .done: break
        case .idle, .unknown: return nil
        }
        let totalSeconds = Int(elapsed / 1_000_000_000)
        guard totalSeconds >= 10 else { return nil }
        if totalSeconds < 60 {
            return "\((totalSeconds / 10) * 10)s"
        }
        let minutes = totalSeconds / 60
        if minutes < 60 {
            return "\(minutes)m"
        }
        return "\(minutes / 60)h"
    }

    public static func isUrgent(elapsed: UInt64, status: DisplayStatus) -> Bool {
        status == .blocked && elapsed >= seconds(60)
    }
}

public struct RowView: Equatable {
    public let sourceID: String
    public let key: AgentKey
    public let status: DisplayStatus
    public let label: String
    public let place: String?
    public let activity: String?
    /// Continuous-fresh completion event timestamp, retained across coalesced UI delivery.
    public let completionEventAt: UInt64?
    /// Coarse time-in-state label (e.g. "30s", "4m", "1h") for active rows.
    public let statusDuration: String?
    /// True when a blocked row has been waiting long enough to warrant extra visual urgency.
    public let urgentDuration: Bool
    /// Monotonic timestamp when this row entered its current fresh display status.
    public let statusChangedAt: UInt64?
    /// Monotonic timestamp of a newer unread turn while the display status stayed .done.
    public let unreadChangedAt: UInt64?

    public init(sourceID: String, key: AgentKey, status: DisplayStatus, label: String,
                place: String?, activity: String?, completionEventAt: UInt64?,
                statusDuration: String? = nil, urgentDuration: Bool = false,
                statusChangedAt: UInt64? = nil, unreadChangedAt: UInt64? = nil) {
        self.sourceID = sourceID
        self.key = key
        self.status = status
        self.label = label
        self.place = place
        self.activity = activity
        self.completionEventAt = completionEventAt
        self.statusDuration = statusDuration
        self.urgentDuration = urgentDuration
        self.statusChangedAt = statusChangedAt
        self.unreadChangedAt = unreadChangedAt
    }
}

public struct SectionView: Equatable {
    public enum Problem: Equatable {
        case waiting, failed(ReadFailure), outdated, afterWake
    }

    public let id: String
    public let label: String
    /// nil while the source is stale: the UI shows "—", never zeros.
    public let counts: [DisplayStatus: Int]?
    public let stale: Bool
    public let problem: Problem?
    /// Every agent as a row: blocked, working, finished, unknown, then idle; each group by place, name and key.
    public let rows: [RowView]

    public init(id: String, label: String, counts: [DisplayStatus: Int]?, stale: Bool,
                problem: Problem?, rows: [RowView]) {
        self.id = id
        self.label = label
        self.counts = counts
        self.stale = stale
        self.problem = problem
        self.rows = rows
    }

    public static func isQuiet(_ sections: [SectionView]) -> Bool {
        !sections.isEmpty && sections.allSatisfy { section in
            !section.stale && section.rows.allSatisfy { $0.status == .idle }
        }
    }

    /// Compact counters include only fresh sources; nil means no usable data, not zero agents.
    public static func activeCounts(in sections: [SectionView]) -> [DisplayStatus: Int]? {
        let fresh = sections.filter { !$0.stale && $0.counts != nil }
        guard !fresh.isEmpty else { return nil }
        var counts: [DisplayStatus: Int] = [:]
        for section in fresh {
            for status in [DisplayStatus.working, .blocked, .done] {
                if let count = section.counts?[status], count > 0 {
                    counts[status, default: 0] += count
                }
            }
        }
        return counts
    }

    /// Selects the highest-priority fresh row needing attention (newest blocked, then newest done, then newest working).
    public static func priorityRow(in sections: [SectionView], matching status: DisplayStatus? = nil) -> RowView? {
        let rows = sections.filter { !$0.stale }.flatMap(\.rows)
        let tiers = status.map { [$0] } ?? [DisplayStatus.blocked, .done, .working]
        for candidate in tiers {
            var best: RowView?
            var bestTimestamp: UInt64 = 0
            var hasTimestamp = false
            for row in rows where row.status == candidate {
                let timestamp: UInt64? = candidate == .done
                    ? [row.statusChangedAt, row.completionEventAt, row.unreadChangedAt].compactMap { $0 }.max()
                    : row.statusChangedAt
                if best == nil {
                    best = row
                    if let timestamp {
                        bestTimestamp = timestamp
                        hasTimestamp = true
                    }
                } else if let timestamp, !hasTimestamp || timestamp > bestTimestamp {
                    best = row
                    bestTimestamp = timestamp
                    hasTimestamp = true
                }
            }
            if let best { return best }
        }
        return nil
    }
}

/// Per-source state. Not thread-safe; `OverlayModel` serializes access.
public struct Store {
    private enum Invalidation: Equatable { case failure(ReadFailure), wake }

    private struct RowTiming {
        let status: DisplayStatus
        let since: UInt64
        let turn: UInt64?
        let unreadChangedAt: UInt64?
    }
    private struct Source {
        let config: SourceConfig
        var agents: [AgentRecord] = []
        var lastSuccess: UInt64?
        var invalidation: Invalidation?
        var generation: UInt64 = 0
        var tracker = CompletionTracker()
        var statusSince: [AgentKey: RowTiming] = [:]
    }

    private var sources: [Source]

    public init(sources: [SourceConfig]) {
        self.sources = sources.map { Source(config: $0) }
    }

    /// Token for a read that is about to start. Results carrying an older token are discarded.
    public func begin(_ id: String) -> UInt64 {
        sources.first { $0.config.id == id }?.generation ?? 0
    }

    /// Full replacement of the source snapshot; returns false when the read was invalidated.
    @discardableResult
    public mutating func succeed(_ id: String, generation: UInt64, agents: [AgentRecord], now: UInt64,
                                 refresh: Bool = true) -> Bool {
        guard let index = index(id), sources[index].generation == generation else { return false }
        let stale = isStale(sources[index], now: now)
        // Availability filtering is not evidence that the event stream is alive.
        guard refresh || !stale else { return false }
        if stale {
            sources[index].tracker.rebaseline()
            sources[index].statusSince = [:]
        }
        sources[index].agents = agents
        if refresh {
            sources[index].lastSuccess = now
            sources[index].invalidation = nil
        }
        sources[index].tracker.apply(agents, now: now)
        var nextSince: [AgentKey: RowTiming] = [:]
        for agent in agents {
            let status = sources[index].tracker.display(agent)
            let previous = sources[index].statusSince[agent.key]
            let sameStatus = previous?.status == status
            var unreadChangedAt = sameStatus ? previous?.unreadChangedAt : nil
            if status == .done, sameStatus, let turn = agent.turn, let oldTurn = previous?.turn, turn > oldTurn {
                unreadChangedAt = now
            }
            nextSince[agent.key] = RowTiming(status: status, since: (sameStatus ? previous?.since : nil) ?? now,
                                            turn: agent.turn, unreadChangedAt: unreadChangedAt)
        }
        sources[index].statusSince = nextSince
        return true
    }
    public mutating func heartbeat(_ id: String, now: UInt64) {
        guard let index = index(id), sources[index].invalidation == nil, sources[index].lastSuccess != nil,
              !isStale(sources[index], now: now) else { return }
        sources[index].lastSuccess = now
    }


    public mutating func fail(_ id: String, generation: UInt64, failure: ReadFailure) {
        guard let index = index(id), sources[index].generation == generation else { return }
        sources[index].invalidation = .failure(failure)
        sources[index].tracker.rebaseline()
        sources[index].statusSince = [:]
    }

    public mutating func rebaseline(_ id: String) {
        guard let index = index(id) else { return }
        sources[index].tracker.rebaseline()
        sources[index].statusSince = [:]
    }
    /// Everything read before sleep is outdated, including reads still in flight.
    public mutating func wake() {
        for index in sources.indices {
            sources[index].generation += 1
            sources[index].invalidation = .wake
            sources[index].tracker.rebaseline()
            sources[index].statusSince = [:]
        }
    }

    /// Drops cached agents 60 s after the last successful read; the section itself stays.
    public mutating func expire(now: UInt64) {
        for index in sources.indices {
            guard let last = sources[index].lastSuccess,
                  elapsed(since: last, now: now) >= SourceConfig.retention else { continue }
            sources[index].agents = []
            sources[index].lastSuccess = nil
            sources[index].tracker.clear()
            sources[index].statusSince = [:]
        }
    }

    public func view(now: UInt64) -> [SectionView] {
        sources.map { source in
            let stale = isStale(source, now: now)
            var counts = Dictionary(uniqueKeysWithValues: DisplayStatus.allCases.map { ($0, 0) })
            var rows: [RowView] = []
            for agent in source.agents {
                let status = source.tracker.display(agent)
                counts[status, default: 0] += 1
                let since = stale ? nil : source.statusSince[agent.key]?.since
                let age = since.map { elapsed(since: $0, now: now) }
                rows.append(RowView(sourceID: source.config.id, key: agent.key, status: status,
                                    label: agent.label,
                                    place: agent.place, activity: agent.activity,
                                    completionEventAt: agent.hasActiveRecords ? nil : source.tracker.completionEventAt(agent.key),
                                    statusDuration: age.flatMap { RowDuration.label(elapsed: $0, status: status) },
                                    urgentDuration: age.map { RowDuration.isUrgent(elapsed: $0, status: status) } ?? false,
                                    statusChangedAt: since, unreadChangedAt: stale ? nil : source.statusSince[agent.key]?.unreadChangedAt))
            }
            rows.sort {
                let order: [DisplayStatus] = [.blocked, .working, .done, .unknown, .idle]
                if $0.status != $1.status { return order.firstIndex(of: $0.status)! < order.firstIndex(of: $1.status)! }
                if $0.place != $1.place { return ($0.place ?? "") < ($1.place ?? "") }
                if $0.label != $1.label { return $0.label < $1.label }
                return $0.key < $1.key
            }
            return SectionView(id: source.config.id, label: source.config.label,
                               counts: stale ? nil : counts,
                               stale: stale, problem: problem(source, stale: stale), rows: rows)
        }
    }

    private func index(_ id: String) -> Int? { sources.firstIndex { $0.config.id == id } }

    private func isStale(_ source: Source, now: UInt64) -> Bool {
        guard source.invalidation == nil, let last = source.lastSuccess else { return true }
        return elapsed(since: last, now: now) > source.config.staleAfter
    }

    private func problem(_ source: Source, stale: Bool) -> SectionView.Problem? {
        switch source.invalidation {
        case .failure(let failure): return .failed(failure)
        case .wake: return .afterWake
        case nil: return source.lastSuccess == nil ? .waiting : (stale ? .outdated : nil)
        }
    }
}
