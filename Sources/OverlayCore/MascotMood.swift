import Foundation

/// Pixel mascot state selected from usable sections, with blocked work taking priority.
public enum MascotMood: Equatable {
    case sleeping, working, pairWorking, blocked, unavailable, celebrating, waitingForRead

    public static func select(in sections: [SectionView], now: UInt64) -> MascotMood {
        let fresh = sections.filter { !$0.stale }
        let rows = fresh.flatMap(\.rows)
        let workingCount = Self.workingCount(in: sections)
        if rows.contains(where: { $0.status == .blocked }) { return .blocked }
        if rows.contains(where: { row in
            guard let eventAt = row.completionEventAt else { return false }
            return now >= eventAt && now - eventAt < seconds(3)
        }) { return .celebrating }
        if workingCount >= 2 { return .pairWorking }
        if workingCount > 0 { return .working }
        if rows.contains(where: { $0.status == .done }) { return .waitingForRead }
        return fresh.isEmpty ? .unavailable : .sleeping
    }

    public static func workingCount(in sections: [SectionView]) -> Int {
        sections.filter { !$0.stale }
            .flatMap(\.rows).filter { $0.status == .working }.count
    }
}

/// One illustrated mascot frame; `resourceName` is the bundled PNG without extension.
public enum MascotFrame: String, CaseIterable {
    case pairChase0 = "pair-chase-0", pairChase1 = "pair-chase-1", pairChase2 = "pair-chase-2", pairChase3 = "pair-chase-3"
    case pairChaseMid0 = "pair-chase-mid-0", pairChaseMid1 = "pair-chase-mid-1", pairChaseMid2 = "pair-chase-mid-2", pairChaseMid3 = "pair-chase-mid-3"
    case pairTug0 = "pair-tug-0", pairTug1 = "pair-tug-1", pairTug2 = "pair-tug-2", pairTug3 = "pair-tug-3"
    case pairTugMid0 = "pair-tug-mid-0", pairTugMid1 = "pair-tug-mid-1", pairTugMid2 = "pair-tug-mid-2", pairTugMid3 = "pair-tug-mid-3"
    case pairFetch0 = "pair-fetch-0", pairFetch1 = "pair-fetch-1", pairFetch2 = "pair-fetch-2", pairFetch3 = "pair-fetch-3"
    case pairFetchMid0 = "pair-fetch-mid-0", pairFetchMid1 = "pair-fetch-mid-1", pairFetchMid2 = "pair-fetch-mid-2", pairFetchMid3 = "pair-fetch-mid-3"
    case pairWrestle0 = "pair-wrestle-0", pairWrestle1 = "pair-wrestle-1", pairWrestle2 = "pair-wrestle-2", pairWrestle3 = "pair-wrestle-3"
    case pairWrestleMid0 = "pair-wrestle-mid-0", pairWrestleMid1 = "pair-wrestle-mid-1", pairWrestleMid2 = "pair-wrestle-mid-2", pairWrestleMid3 = "pair-wrestle-mid-3"
    case pairHop0 = "pair-hop-0", pairHop1 = "pair-hop-1", pairHop2 = "pair-hop-2", pairHop3 = "pair-hop-3"
    case pairHopMid0 = "pair-hop-mid-0", pairHopMid1 = "pair-hop-mid-1", pairHopMid2 = "pair-hop-mid-2", pairHopMid3 = "pair-hop-mid-3"
    case pairDig0 = "pair-dig-0", pairDig1 = "pair-dig-1", pairDig2 = "pair-dig-2", pairDig3 = "pair-dig-3"
    case pairDigMid1 = "pair-dig-mid-1", pairDigMid2 = "pair-dig-mid-2", pairDigMid3 = "pair-dig-mid-3"
    case pairSplash0 = "pair-splash-0", pairSplash1 = "pair-splash-1", pairSplash2 = "pair-splash-2", pairSplash3 = "pair-splash-3"
    case pairSplashMid0 = "pair-splash-mid-0", pairSplashMid1 = "pair-splash-mid-1", pairSplashMid2 = "pair-splash-mid-2", pairSplashMid3 = "pair-splash-mid-3"
    case pairSteal0 = "pair-steal-0", pairSteal1 = "pair-steal-1", pairSteal2 = "pair-steal-2", pairSteal3 = "pair-steal-3"
    case pairStealMid0 = "pair-steal-mid-0", pairStealMid1 = "pair-steal-mid-1", pairStealMid2 = "pair-steal-mid-2", pairStealMid3 = "pair-steal-mid-3"
    case pairEnter0 = "pair-enter-0", pairEnter1 = "pair-enter-1", pairEnter2 = "pair-enter-2", pairEnter3 = "pair-enter-3"
    case pairEnterMid0 = "pair-enter-mid-0", pairEnterMid1 = "pair-enter-mid-1", pairEnterMid2 = "pair-enter-mid-2"
    case pairExit0 = "pair-exit-0", pairExit1 = "pair-exit-1", pairExit2 = "pair-exit-2", pairExit3 = "pair-exit-3"
    case pairExitMid0 = "pair-exit-mid-0", pairExitMid1 = "pair-exit-mid-1", pairExitMid2 = "pair-exit-mid-2", pairExitMid3 = "pair-exit-mid-3"

    case run0 = "run-0", run1 = "run-1", run2 = "run-2", run3 = "run-3"
    case runMid0 = "run-mid-0", runMid1 = "run-mid-1", runMid2 = "run-mid-2", runMid3 = "run-mid-3"

    case sniff0 = "sniff-0", sniff1 = "sniff-1", sniff2 = "sniff-2", sniff3 = "sniff-3"
    case sniffMid0 = "sniff-mid-0", sniffMid1 = "sniff-mid-1", sniffMid2 = "sniff-mid-2", sniffMid3 = "sniff-mid-3"

    case splash0 = "splash-0", splash1 = "splash-1", splash2 = "splash-2", splash3 = "splash-3"
    case splashMid0 = "splash-mid-0", splashMid1 = "splash-mid-1", splashMid2 = "splash-mid-2", splashMid3 = "splash-mid-3"

    case dig0 = "dig-0", dig1 = "dig-1", dig2 = "dig-2", dig3 = "dig-3"
    case digA0 = "dig-a0", digA1 = "dig-a1", digA2 = "dig-a2", digA3 = "dig-a3"
    case digB0 = "dig-b0", digB1 = "dig-b1", digB2 = "dig-b2", digB3 = "dig-b3"
    case digC0 = "dig-c0", digC1 = "dig-c1", digC2 = "dig-c2", digC3 = "dig-c3"

    case tug0 = "tug-0", tug1 = "tug-1", tug2 = "tug-2", tug3 = "tug-3"
    case tugMid0 = "tug-mid-0", tugMid1 = "tug-mid-1", tugMid2 = "tug-mid-2", tugMid3 = "tug-mid-3"

    case roll0 = "roll-0", roll1 = "roll-1", roll2 = "roll-2", roll3 = "roll-3"
    case rollMid0 = "roll-mid-0", rollMid1 = "roll-mid-1", rollMid2 = "roll-mid-2", rollMid3 = "roll-mid-3"

    case fetch0 = "fetch-0", fetch1 = "fetch-1", fetch2 = "fetch-2", fetch3 = "fetch-3"
    case fetchA0 = "fetch-a0", fetchA1 = "fetch-a1", fetchA2 = "fetch-a2", fetchA3 = "fetch-a3"
    case fetchB0 = "fetch-b0", fetchB1 = "fetch-b1", fetchB2 = "fetch-b2", fetchB3 = "fetch-b3"
    case flip0 = "flip-0", flip1 = "flip-1", flip2 = "flip-2", flip3 = "flip-3"
    case flipMid0 = "flip-mid-0", flipMid1 = "flip-mid-1", flipMid2 = "flip-mid-2", flipMid3 = "flip-mid-3"
    case blocked, blocked1 = "blocked-1", blocked2 = "blocked-2", blocked3 = "blocked-3"
    case blockedMid0 = "blocked-mid-0", blockedMid1 = "blocked-mid-1", blockedMid2 = "blocked-mid-2", blockedMid3 = "blocked-mid-3"
    case sleeping, celebrating, unavailable, standing
    case pet0 = "pet-0", pet1 = "pet-1", pet2 = "pet-2", pointing, sleepyPeek = "sleepy-peek", holdingBall = "holding-ball"

    public var resourceName: String { rawValue }
}

/// Declarative timing plan for one hand-drawn mascot keyframe sequence.
public struct MascotSequence: Equatable, Hashable {
    public let frames: [MascotFrame]
    /// Relative duration weight for each keyframe (same length as `frames`).
    public let weights: [Double]
    /// Duration of one full cycle in seconds.
    public let cycleDuration: Double
    /// Whether the sequence wraps seamlessly from the last frame back to the first.
    public let loop: Bool
    /// Total duration to play before selecting a successor activity (for looping work scenes).
    public let activityDuration: Double

    public init(
        frames: [MascotFrame],
        weights: [Double]? = nil,
        cycleDuration: Double,
        loop: Bool = true,
        activityDuration: Double? = nil
    ) {
        precondition(!frames.isEmpty, "MascotSequence requires at least one frame")
        precondition(weights.map { $0.count == frames.count && $0.allSatisfy { $0 > 0 } } ?? true,
                     "MascotSequence needs one positive weight per frame")
        precondition(cycleDuration > 0 && (activityDuration ?? cycleDuration) >= cycleDuration,
                     "MascotSequence plays at least one positive cycle")
        self.frames = frames
        self.weights = weights ?? Array(repeating: 1.0, count: frames.count)
        self.cycleDuration = cycleDuration
        self.loop = loop
        self.activityDuration = activityDuration ?? cycleDuration
    }

    /// Average keyframe cadence in frames per second.
    public var framesPerSecond: Double {
        Double(frames.count) / cycleDuration
    }

    /// Selects the keyframe index at `elapsed` seconds.
    public func frameIndex(at elapsed: Double) -> Int {
        let count = frames.count
        guard count > 1 else { return 0 }
        let safeElapsed = elapsed.isFinite ? elapsed : 0
        let phase: Double
        if loop {
            let mod = safeElapsed.truncatingRemainder(dividingBy: cycleDuration)
            phase = mod < 0 ? mod + cycleDuration : mod
        } else {
            if safeElapsed <= 0 { return 0 }
            if safeElapsed >= cycleDuration { return count - 1 }
            phase = safeElapsed
        }
        let total = weights.reduce(0, +)
        let target = (phase / cycleDuration) * total
        var acc = 0.0
        for (idx, w) in weights.enumerated() {
            acc += w
            if target < acc { return idx }
        }
        return count - 1
    }

    /// Selects the drawn keyframe at `elapsed` seconds.
    public func keyframe(at elapsed: Double) -> MascotFrame {
        frames[frameIndex(at: elapsed)]
    }
}

/// Work activities are selected only at sequence boundaries, never per frame.
public enum MascotActivity: CaseIterable {
    case running, sniffing, splashing, digging, tugging, rolling, fetching

    /// Built once; the animation timer reads these on every frame.
    private static let sequences = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.makeSequence()) })
    public var sequence: MascotSequence { Self.sequences[self]! }

    private func makeSequence() -> MascotSequence {
        switch self {
        case .running:
            // Crisp 8-phase rotary gallop @ 11.1 fps (0.72 s/cycle, 5 cycles = 3.6 s).
            return MascotSequence(
                frames: [.run0, .runMid0, .run2, .runMid1, .run1, .run3, .runMid2, .runMid3],
                cycleDuration: 0.72,
                loop: true,
                activityDuration: 3.6
            )
        case .sniffing:
            // Smooth sniff-down -> lift head alert -> tail wag -> lower head back into sniff (10 beats @ 7.1 fps).
            return MascotSequence(
                frames: [.sniff0, .sniffMid0, .sniff1, .sniffMid3, .sniff3, .sniffMid1, .sniff2, .sniffMid1, .sniffMid2, .sniffMid3],
                weights: [1.1, 1.0, 1.1, 0.9, 1.0, 1.0, 1.3, 1.0, 1.0, 0.9],
                cycleDuration: 1.4,
                loop: true,
                activityDuration: 4.2
            )
        case .splashing:
            // Pool-locked alternating splashes (8 beats @ 8.3 fps, 0.96 s/cycle).
            return MascotSequence(
                frames: [.splash0, .splashMid0, .splash1, .splashMid1, .splash2, .splashMid2, .splash3, .splashMid3],
                cycleDuration: 0.96,
                loop: true,
                activityDuration: 3.84
            )
        case .digging:
            // Ground-locked 20-beat story: two digs -> lift bone via digB0 -> proud wag -> drop & bury -> loop (9.1 fps).
            return MascotSequence(
                frames: [
                    .dig0, .digA0, .dig1, .digC2, .digA0, .dig1,
                    .digA1, .dig2, .digA2, .digB0,
                    .dig3, .digC1, .digA3, .digC1, .dig3,
                    .digB0, .digB1, .digC3, .digB2, .digB3
                ],
                weights: [
                    1.0, 0.9, 1.0, 1.0, 0.9, 1.0,
                    1.0, 1.0, 1.0, 1.0,
                    1.2, 1.1, 1.3, 1.1, 1.2,
                    1.0, 1.1, 1.0, 1.0, 1.0
                ],
                cycleDuration: 2.2,
                loop: true,
                activityDuration: 4.4
            )
        case .tugging:
            // Paw-locked playful rope tug (8 beats @ 8.3 fps, 0.96 s/cycle).
            return MascotSequence(
                frames: [.tug0, .tugMid0, .tug1, .tugMid1, .tug2, .tugMid2, .tug3, .tugMid3],
                cycleDuration: 0.96,
                loop: true,
                activityDuration: 3.84
            )
        case .rolling:
            // Coherent head-right belly roll & roll-back without 180° flip (9 beats @ 7.1 fps, 1.26 s/cycle).
            return MascotSequence(
                frames: [.roll0, .rollMid2, .rollMid0, .roll1, .rollMid1, .rollMid0, .rollMid2, .roll3, .rollMid3],
                weights: [1.1, 1.0, 1.0, 1.3, 1.3, 1.0, 1.0, 1.1, 1.1],
                cycleDuration: 1.26,
                loop: true,
                activityDuration: 3.78
            )
        case .fetching:
            // Complete 12-beat fetch story with smooth turn-around & ball drop return (7.7 fps, 1.56 s/cycle).
            return MascotSequence(
                frames: [
                    .fetch0, .fetchA0, .fetch1, .fetchA1, .fetch2, .fetchA2,
                    .fetch3, .fetchA3, .fetchB0, .fetchB1, .fetchB2, .fetchB3
                ],
                weights: [
                    1.0, 1.0, 1.0, 1.0, 1.0, 1.0,
                    1.2, 1.2, 1.0, 1.0, 1.1, 1.0
                ],
                cycleDuration: 1.56,
                loop: true,
                activityDuration: 4.68
            )
        }
    }

    public var cycleDuration: Double { sequence.cycleDuration }
    public var activityDuration: Double { sequence.activityDuration }

    public func randomSuccessor() -> MascotActivity {
        Self.allCases.filter { $0 != self }.randomElement()!
    }
}

/// The eight group scenes; a shuffled bag avoids repetition at sequence boundaries.
public enum PairActivity: CaseIterable, Hashable {
    case chase, tug, fetch, wrestle, hop, dig, splash, steal

    /// Built once; the animation timer reads these on every frame.
    private static let sequences = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.makeSequence()) })
    public var sequence: MascotSequence { Self.sequences[self]! }

    private func makeSequence() -> MascotSequence {
        switch self {
        case .chase:
            // Dynamic full-stride bounding rotary gallop for both dogs (8 energetic beats @ 9.5 fps).
            return MascotSequence(
                frames: [
                    .pairChase0, .pairChaseMid0, .pairChase1, .pairChaseMid1,
                    .pairChase2, .pairChaseMid2, .pairChase3, .pairChaseMid3
                ],
                cycleDuration: 0.84,
                loop: true,
                activityDuration: 4.20
            )
        case .tug:
            // Ground-line & hind-paw-locked duo tug-of-war (8 beats @ 7.7 fps).
            return MascotSequence(
                frames: [
                    .pairTug0, .pairTugMid0, .pairTug1, .pairTugMid1,
                    .pairTug2, .pairTugMid2, .pairTug3, .pairTugMid3
                ],
                cycleDuration: 1.04,
                loop: true,
                activityDuration: 4.16
            )
        case .fetch:
            // Hind-paw-locked high-arc blue-ball toss, Papillon leap, return bat, and catch (8 beats @ 7.7 fps).
            return MascotSequence(
                frames: [
                    .pairFetch0, .pairFetchMid0, .pairFetch1, .pairFetchMid1,
                    .pairFetch2, .pairFetchMid2, .pairFetch3, .pairFetchMid3
                ],
                cycleDuration: 1.04,
                loop: true,
                activityDuration: 4.16
            )
        case .wrestle:
            // Hind-paw-locked play-bow, mid-air dodge, joyful belly-roll, and spring-back wrestle (8 beats @ 7.7 fps).
            return MascotSequence(
                frames: [
                    .pairWrestle0, .pairWrestleMid0, .pairWrestle1, .pairWrestleMid1,
                    .pairWrestle2, .pairWrestleMid2, .pairWrestle3, .pairWrestleMid3
                ],
                cycleDuration: 1.04,
                loop: true,
                activityDuration: 4.16
            )
        case .hop:
            // Ground-line & hind-paw-locked paw-lift, Papillon hop, and nose-to-nose play-bow (8 beats @ 6.25 fps).
            return MascotSequence(
                frames: [
                    .pairHop0, .pairHopMid0, .pairHop1, .pairHopMid1,
                    .pairHop2, .pairHopMid2, .pairHop3, .pairHopMid3
                ],
                weights: [1.1, 1.0, 1.1, 1.0, 1.1, 1.0, 1.2, 1.0],
                cycleDuration: 1.28,
                loop: true,
                activityDuration: 3.84
            )
        case .dig:
            // Dirt-mound-locked vigorous alternating dual digging (7 beats @ 7.7 fps).
            return MascotSequence(
                frames: [
                    .pairDig0, .pairDigMid1, .pairDig1, .pairDigMid2,
                    .pairDig2, .pairDigMid3, .pairDig3
                ],
                cycleDuration: 0.91,
                loop: true,
                activityDuration: 3.64
            )
        case .splash:
            // Pool-locked duo splashing with smooth front-3/4 Papillon turns in both directions (9 beats @ 8.3 fps).
            return MascotSequence(
                frames: [
                    .pairSplash0, .pairSplashMid0, .pairSplash1, .pairSplashMid1,
                    .pairSplash2, .pairSplash3, .pairSplashMid1, .pairSplashMid2, .pairSplashMid3
                ],
                cycleDuration: 1.08,
                loop: true,
                activityDuration: 4.32
            )
        case .steal:
            // Full closed bone-steal story loop with playful snatch, chase, and return nudge (8 beats @ 7.1 fps).
            return MascotSequence(
                frames: [
                    .pairSteal0, .pairStealMid0, .pairSteal1, .pairStealMid1,
                    .pairSteal2, .pairStealMid2, .pairSteal3, .pairStealMid3
                ],
                weights: [1.1, 1.0, 1.0, 1.0, 1.0, 1.0, 1.1, 1.1],
                cycleDuration: 1.12,
                loop: true,
                activityDuration: 4.48
            )
        }
    }
}

public struct PairActivityBag {
    private var remaining: [PairActivity] = []
    private var previous: PairActivity?

    public init() {}

    public mutating func next() -> PairActivity {
        if remaining.isEmpty {
            remaining = PairActivity.allCases.shuffled()
            if remaining.first == previous { remaining.append(remaining.removeFirst()) }
        }
        let activity = remaining.removeFirst()
        previous = activity
        return activity
    }
}

/// Drives entry, group activity, and exit smoothly on continuous time without allowing stale pair frames after interruption.
public struct MascotPairAnimation {
    public static let enterSequence = MascotSequence(
        frames: [
            .pairEnter0, .pairEnterMid0, .pairEnter1, .pairEnterMid1,
            .pairEnter2, .pairEnterMid2, .pairEnter3
        ],
        cycleDuration: 0.84,
        loop: false
    )

    public static let exitSequence = MascotSequence(
        frames: [
            .pairExit0, .pairExitMid0, .pairExit1, .pairExitMid1,
            .pairExit2, .pairExitMid2, .pairExitMid3, .pairExit3
        ],
        cycleDuration: 0.96,
        loop: false
    )

    private enum State {
        case solo
        case entering(Double)
        case playing(PairActivity, Double)
        case exiting(Double)
        case still(PairActivity)
    }
    private var state: State = .solo
    private var wantsPair = false

    private var bag = PairActivityBag()

    public init() {}

    public var needsTicks: Bool {
        switch state { case .entering, .playing, .exiting: return true; case .solo, .still: return false }
    }

    public var isExiting: Bool {
        if case .exiting = state { return true }
        return false
    }

    public mutating func setActive(_ active: Bool, reduceMotion: Bool) {
        wantsPair = active
        if reduceMotion {
            if active {
                if case .still = state { return }
                state = .still(bag.next())
            } else { state = .solo }
            return
        }
        switch (active, state) {
        case (true, .solo): state = .entering(0)
        case (true, .still): state = .playing(bag.next(), 0)
        // The opening beat of entry (.pairEnter0) shows only the original dog, so there is no friend to send away yet.
        // Use the exact same `elapsed` as rendering so cancellation and visible art never disagree at the boundary.
        case (false, .entering(let elapsed)) where Self.enterSequence.frameIndex(at: elapsed) == 0:
            state = .solo
        case (false, .playing(let activity, let elapsed))
            where Self.isAtCycleBoundary(elapsed, cycle: activity.sequence.cycleDuration):
            state = .exiting(0)
        case (false, .still): state = .solo
        default: break
        }
    }

    public mutating func interrupt() { state = .solo; wantsPair = false }

    public mutating func advance(by delta: Double, visible: Bool = true) {
        guard visible, delta.isFinite, delta > 0 else { return }
        switch state {
        case .entering(let elapsed):
            let next = elapsed + delta
            if next + 1e-6 < Self.enterSequence.cycleDuration {
                state = .entering(next)
            } else {
                state = wantsPair ? .playing(bag.next(), 0) : .exiting(0)
            }
        case .playing(let activity, let elapsed):
            let seq = activity.sequence
            let next = elapsed + delta
            if !wantsPair {
                let prevCycle = floor((elapsed + 1e-6) / seq.cycleDuration)
                let nextCycle = floor((next + 1e-6) / seq.cycleDuration)
                if !next.isFinite || nextCycle > prevCycle || next + 1e-6 >= seq.activityDuration {
                    state = .exiting(0)
                } else {
                    state = .playing(activity, next)
                }
            } else if !next.isFinite || next + 1e-6 >= seq.activityDuration {
                state = .playing(bag.next(), 0)
            } else {
                state = .playing(activity, next)
            }
        case .exiting(let elapsed):
            let next = elapsed + delta
            if next + 1e-6 < Self.exitSequence.cycleDuration {
                state = .exiting(next)
            } else {
                state = wantsPair ? .entering(0) : .solo
            }
        case .solo, .still: break
        }
    }

    public func activeSequence(reduceMotion: Bool) -> (sequence: MascotSequence, elapsed: Double)? {
        guard !reduceMotion else { return nil }
        switch state {
        case .entering(let elapsed): return (Self.enterSequence, elapsed)
        case .playing(let activity, let elapsed): return (activity.sequence, elapsed)
        case .exiting(let elapsed): return (Self.exitSequence, elapsed)
        case .solo, .still: return nil
        }
    }

    public func frame(reduceMotion: Bool) -> MascotFrame? {
        if reduceMotion {
            if case .still(let activity) = state { return activity.sequence.frames[0] }
            return nil
        }
        return activeSequence(reduceMotion: false).map { $0.sequence.keyframe(at: $0.elapsed) }
    }

    private static func isAtCycleBoundary(_ elapsed: Double, cycle: Double) -> Bool {
        guard elapsed >= 0, cycle > 0 else { return true }
        let rem = elapsed.truncatingRemainder(dividingBy: cycle)
        return rem < 1e-6 || (cycle - rem) < 1e-6
    }
}

/// Defers switching from solo `.working` to `.pairWorking` until the current solo cycle finishes.
/// A reached deadline always wins over phase checks so a late timer callback never postpones entry by another loop.
public struct PairEntryGate: Equatable {
    public private(set) var pending = false
    public private(set) var targetElapsed: Double?

    public init() {}

    public mutating func update(
        selectedMood: MascotMood,
        currentMood: MascotMood?,
        visible: Bool,
        reduceMotion: Bool,
        activityElapsed: Double,
        cycleDuration: Double
    ) -> Bool {
        guard selectedMood == .pairWorking, currentMood == .working, visible, !reduceMotion,
              cycleDuration.isFinite, cycleDuration > 0 else {
            reset()
            return false
        }
        let safeElapsed = activityElapsed.isFinite ? max(0, activityElapsed) : 0
        if pending, let target = targetElapsed, safeElapsed + 1e-6 >= target {
            reset()
            return false
        }
        if pending { return true }
        let rem = safeElapsed.truncatingRemainder(dividingBy: cycleDuration)
        let atBoundary = safeElapsed < 0.05 || rem < 0.05 || (cycleDuration - rem) < 0.05
        if atBoundary {
            reset()
            return false
        }
        let completedCycles = floor(safeElapsed / cycleDuration)
        targetElapsed = (completedCycles + 1) * cycleDuration
        pending = true
        return true
    }

    public mutating func reset() {
        pending = false
        targetElapsed = nil
    }
}

/// Time-based smooth mascot animation helpers (crisp drawn keyframes + 60 fps procedural motion + Reduce Motion fallbacks).
public enum MascotAnimation {
    /// Render cadence for solo & pair sequences, flips, and celebration hops.
    public static let smoothFrameInterval = 1.0 / 60.0
    /// Sleeping only drifts zZZ and breathes slowly, so the idle state redraws at 20 Hz to save power.
    public static let idleFrameInterval = 1.0 / 20.0

    public static let blockedSequence = MascotSequence(
        frames: [
            .blocked, .blocked1, .blocked,
            .blockedMid0, .blocked2, .blockedMid0, .blocked,
            .blockedMid1, .blockedMid2, .blockedMid1, .blockedMid3, .blocked
        ],
        weights: [1.4, 1.0, 1.0, 0.35, 0.55, 0.35, 1.0, 0.7, 0.7, 0.7, 1.1, 1.15],
        cycleDuration: 2.8,
        loop: true
    )

    public static let flipSequence = MascotSequence(
        frames: [.flip0, .flipMid0, .flip1, .flipMid1, .flip2, .flipMid2, .flipMid3, .flip3],
        cycleDuration: 0.72,
        loop: false
    )

    /// Static poses need no animation timer; hover and celebration expiry are separate concerns.
    public static func isAnimated(for mood: MascotMood, reduceMotion: Bool) -> Bool {
        !reduceMotion && mood != .unavailable && mood != .waitingForRead
    }

    /// Static or drawn keyframe at `elapsed` seconds (always respects Reduce Motion).
    public static func frame(for mood: MascotMood, elapsed: Double, reduceMotion: Bool,
                             activity: MascotActivity = .running) -> MascotFrame {
        switch mood {
        case .working, .pairWorking:
            guard !reduceMotion else { return .standing }
            return activity.sequence.keyframe(at: elapsed)
        case .sleeping: return .sleeping
        case .waitingForRead: return .holdingBall
        case .blocked: return reduceMotion ? .blocked : blockedSequence.keyframe(at: elapsed)
        case .celebrating: return .celebrating
        case .unavailable: return .unavailable
        }
    }

    /// A Space change plays once; STOP and Reduce Motion always win.
    public static func flipFrame(for mood: MascotMood, elapsed: Double, reduceMotion: Bool) -> MascotFrame? {
        guard mood != .blocked, !reduceMotion, elapsed.isFinite, elapsed >= 0, elapsed < flipSequence.cycleDuration else {
            return nil
        }
        return flipSequence.keyframe(at: elapsed)
    }

    /// A hovered panel takes over the mascot, but never hides STOP.
    public static func hoverFrame(for mood: MascotMood, pointerInside: Bool) -> MascotFrame? {
        pointerInside && mood != .blocked ? .pointing : nil
    }

    /// Playful lifted pose while dragging the mascot across the screen; STOP and Reduce Motion always win.
    public static func dragFrame(for mood: MascotMood, reduceMotion: Bool) -> MascotFrame? {
        guard !reduceMotion, mood != .blocked else { return nil }
        switch mood {
        case .sleeping: return .sleepyPeek
        case .waitingForRead: return .holdingBall
        case .unavailable: return .unavailable
        case .working, .pairWorking, .celebrating: return .celebrating
        case .blocked: return nil
        }
    }

    /// Smooth continuous vertical offset (pt): gentle sinusoidal breathing while asleep, bouncy hop while celebrating.
    public static func lift(for mood: MascotMood, elapsed: Double, reduceMotion: Bool) -> Double {
        guard !reduceMotion, elapsed.isFinite else { return 0 }
        switch mood {
        case .sleeping:
            let period = 3.2
            let phase = positiveMod(elapsed, period) / period
            return 1.1 * (1 - cos(phase * 2 * .pi)) // 0 .. 2.2 pt smooth breath
        case .celebrating:
            let hopPeriod = 0.52
            let u = positiveMod(elapsed, hopPeriod) / hopPeriod
            // Parabolic gravity arc 4*u*(1-u) peaks smoothly at 5 pt.
            return 5.0 * (4.0 * u * (1.0 - u))
        case .working, .pairWorking, .blocked, .unavailable, .waitingForRead:
            return 0
        }
    }

    /// Three staggered letters drift smoothly through a three-second loop; Reduce Motion freezes the trail.
    public static func sleepPhases(elapsed: Double, reduceMotion: Bool) -> [Double] {
        let period = 3.0
        let safe = elapsed.isFinite ? elapsed : 0
        return (0..<3).map { index in
            if reduceMotion { return Double(index + 1) / 4 }
            return positiveMod(safe + Double(index), period) / period
        }
    }

    private static func positiveMod(_ value: Double, _ period: Double) -> Double {
        let m = value.truncatingRemainder(dividingBy: period)
        return m < 0 ? m + period : m
    }
}
