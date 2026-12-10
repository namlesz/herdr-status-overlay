/// Brief gestures, separate from the work status they temporarily decorate.
public enum MascotReaction: Equatable {
    case curious, pet, greeting, blockedHint

    /// Crisp 3-pose sitting tail wag (pet0 -> pet2 -> pet1 -> pet2) @ 10 fps.
    public static let petSequence = MascotSequence(
        frames: [.pet0, .pet2, .pet1, .pet2],
        cycleDuration: 0.40,
        loop: true
    )

    public var duration: Double {
        switch self {
        case .curious: return 0.65
        case .pet, .greeting: return 0.9
        case .blockedHint: return 1.4
        }
    }

    public func takesPriority(over current: MascotReaction?) -> Bool {
        guard let current else { return true }
        return priority > current.priority
    }

    private var priority: Int {
        switch self {
        case .curious: return 0
        case .greeting: return 1
        case .pet: return 2
        case .blockedHint: return 3
        }
    }

    public func frame(for mood: MascotMood, elapsed: Double, reduceMotion: Bool,
                      pairVisible: Bool = false) -> MascotFrame? {
        guard !pairVisible, elapsed.isFinite, elapsed >= 0, elapsed < duration, mood != .blocked, mood != .celebrating else { return nil }
        switch self {
        case .curious: return mood == .sleeping ? .unavailable : nil // The existing head-tilt pose.
        case .pet where mood == .sleeping: return .sleepyPeek
        case .pet, .greeting:
            return reduceMotion ? .pet0 : Self.petSequence.keyframe(at: elapsed)
        case .blockedHint: return nil // Keep STOP art on screen; the view adds a directional cue.
        }
    }
}

/// Track only whether Herdr is frontmost, not other apps' identities or activity.
public struct HerdrPresence {
    private var awaySince: Double?

    public init(frontmost: Bool, now: Double) { awaySince = frontmost ? nil : now }

    public mutating func update(frontmost: Bool, now: Double) -> Bool {
        if !frontmost {
            if awaySince == nil { awaySince = now }
            return false
        }
        let departed = awaySince
        awaySince = nil
        return departed.map { now - $0 >= 60 } ?? false
    }
}

/// Outcome of registering a single pet click on the mascot.
public struct PetComboResult: Equatable {
    public let streak: Int
    public let triggerTrick: Bool

    public init(streak: Int, triggerTrick: Bool) {
        self.streak = streak
        self.triggerTrick = triggerTrick
    }
}

/// Counts rapid pets inside a short window to escalate heart cues and trigger a happy flip trick.
public struct PetComboTracker: Equatable {
    public static let window: Double = 2.2
    public static let trickThreshold = 3
    public static let trickCooldown: Double = 4.0

    private var streak = 0
    private var lastPetAt: Double?
    private var lastTrickAt: Double?

    public init() {}

    public mutating func registerPet(at now: Double) -> PetComboResult {
        guard now.isFinite else { return PetComboResult(streak: 1, triggerTrick: false) }
        if let last = lastPetAt, now >= last, now - last <= Self.window {
            streak += 1
        } else {
            streak = 1
        }
        lastPetAt = now
        let offCooldown = lastTrickAt.map { now >= $0 && now - $0 >= Self.trickCooldown } ?? true
        if streak >= Self.trickThreshold && offCooldown {
            lastTrickAt = now
            streak = 0
            return PetComboResult(streak: Self.trickThreshold, triggerTrick: true)
        }
        return PetComboResult(streak: min(streak, Self.trickThreshold), triggerTrick: false)
    }

    public mutating func reset() {
        streak = 0
        lastPetAt = nil
    }
}
