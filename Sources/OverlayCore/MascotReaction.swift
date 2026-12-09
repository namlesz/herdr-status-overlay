/// Brief gestures, separate from the work status they temporarily decorate.
public enum MascotReaction: Equatable {
    case curious, pet, greeting, blockedHint

    /// Crisp 3-pose sitting tail wag (pet0 -> pet2 -> pet1 -> pet2) @ 10 fps.
    public static let petSequence = MascotSequence(
        id: "pet",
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
