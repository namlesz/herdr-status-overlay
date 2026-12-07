/// Brief gestures, separate from the work status they temporarily decorate.
public enum MascotReaction: Equatable {
    case curious, lookingAtList, pet, greeting, blockedHint

    public var duration: Double {
        switch self {
        case .curious, .lookingAtList: return 0.65
        case .pet, .greeting: return 0.9
        case .blockedHint: return 1.4
        }
    }

    public func frame(for mood: MascotMood, elapsed: Double, reduceMotion: Bool) -> MascotFrame? {
        guard elapsed >= 0, elapsed < duration, mood != .blocked, mood != .celebrating else { return nil }
        switch self {
        case .curious: return .unavailable // The existing head-tilt pose.
        case .lookingAtList: return .pointing
        case .pet where mood == .sleeping: return .sleepyPeek
        case .pet, .greeting: return reduceMotion || Int(elapsed / 0.15) % 2 == 0 ? .pet0 : .pet1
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
