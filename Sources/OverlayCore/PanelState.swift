import Foundation

/// Direction of the list relative to the mascot (screen coordinates).
public enum PanelDirection: String, Codable, CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight

    public var extendsLeft: Bool { self == .topLeft || self == .bottomLeft }
    public var extendsUp: Bool { self == .topLeft || self == .topRight }

    public var title: String {
        switch self {
        case .topLeft: return "Top left"
        case .topRight: return "Top right"
        case .bottomLeft: return "Bottom left"
        case .bottomRight: return "Bottom right"
        }
    }
}
/// Persisted panel preferences and top-left offset inside a screen's visible frame.
public struct PanelState: Codable {
    public static let dogScalePercentRange = 25...300
    public static let badgeOpacityPercentRange = 0...100
    private static let defaultBadgeOpacityPercent = 64

    public var visible = true
    public var dogScalePercent = 100
    public var badgeOpacityPercent = Self.defaultBadgeOpacityPercent
    public var minimized = false
    public var autoHide = false
    public var celebrationEffect: CelebrationSelection = .off
    public var confettiOnComplete: Bool {
        get { celebrationEffect.isEnabled }
        set {
            if newValue {
                if !celebrationEffect.isEnabled { celebrationEffect = .random }
            } else {
                celebrationEffect = .off
            }
        }
    }
    public var direction: PanelDirection = .topLeft
    /// An older overlay can display this file but must not overwrite an unsupported direction.
    public private(set) var hasUnsupportedDirection = false
    /// When enabled, dragging the mascot automatically chooses the expansion quadrant.
    public var autoDirection = false
    /// Older manual-mode files stored the full panel, not the fixed mascot footprint.
    public var mascotAnchored = false

    public var screen: UInt32?
    public var left: Double?
    public var top: Double?

    public init() {}

    public func showsCompact(hovered: Bool) -> Bool { autoHide ? !hovered : minimized }

    public static func parsePercent(_ input: String, in range: ClosedRange<Int>) -> Int? {
        guard let value = Int(input.trimmingCharacters(in: .whitespacesAndNewlines)),
              range.contains(value) else { return nil }
        return value
    }

    private enum CodingKeys: String, CodingKey {
        case visible, dogScalePercent, badgeOpacityPercent, minimized, autoHide,
             confettiOnComplete, celebrationEffect, direction, autoDirection, mascotAnchored, screen, left, top
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        visible = try values.decodeIfPresent(Bool.self, forKey: .visible) ?? true
        let savedScale = try? values.decode(Int.self, forKey: .dogScalePercent)
        dogScalePercent = savedScale.flatMap { Self.dogScalePercentRange.contains($0) ? $0 : nil } ?? 100
        let savedOpacity = try? values.decode(Int.self, forKey: .badgeOpacityPercent)
        badgeOpacityPercent = savedOpacity.flatMap { Self.badgeOpacityPercentRange.contains($0) ? $0 : nil }
            ?? Self.defaultBadgeOpacityPercent
        minimized = try values.decodeIfPresent(Bool.self, forKey: .minimized) ?? false
        autoHide = try values.decodeIfPresent(Bool.self, forKey: .autoHide) ?? false
        let legacyConfetti = try values.decodeIfPresent(Bool.self, forKey: .confettiOnComplete) ?? false
        if let savedEffect = (try? values.decodeIfPresent(CelebrationSelection.self, forKey: .celebrationEffect)) ?? nil {
            celebrationEffect = savedEffect
        } else {
            celebrationEffect = legacyConfetti ? .fixed(.confetti) : .off
        }
        do {
            direction = try values.decodeIfPresent(PanelDirection.self, forKey: .direction) ?? .topLeft
        } catch {
            hasUnsupportedDirection = true
        }
        autoDirection = try values.decodeIfPresent(Bool.self, forKey: .autoDirection) ?? false
        mascotAnchored = try values.decodeIfPresent(Bool.self, forKey: .mascotAnchored) ?? false
        screen = try values.decodeIfPresent(UInt32.self, forKey: .screen)
        left = try values.decodeIfPresent(Double.self, forKey: .left)
        top = try values.decodeIfPresent(Double.self, forKey: .top)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(visible, forKey: .visible)
        try container.encode(dogScalePercent, forKey: .dogScalePercent)
        try container.encode(badgeOpacityPercent, forKey: .badgeOpacityPercent)
        try container.encode(minimized, forKey: .minimized)
        try container.encode(autoHide, forKey: .autoHide)
        try container.encode(confettiOnComplete, forKey: .confettiOnComplete)
        try container.encode(celebrationEffect, forKey: .celebrationEffect)
        try container.encode(direction, forKey: .direction)
        try container.encode(autoDirection, forKey: .autoDirection)
        try container.encode(mascotAnchored, forKey: .mascotAnchored)
        try container.encodeIfPresent(screen, forKey: .screen)
        try container.encodeIfPresent(left, forKey: .left)
        try container.encodeIfPresent(top, forKey: .top)
    }
}
