import CoreGraphics
import Foundation

/// Detects genuinely new agent completions for optional confetti without replaying stale or hidden events.
public struct ConfettiTrigger: Equatable {
    public static let freshnessWindow = seconds(3)
    public static let cooldown = seconds(1.2)

    private struct EventKey: Hashable {
        let sourceID: String
        let agentKey: AgentKey
    }

    private var seenEvents: [EventKey: UInt64] = [:]
    private var lastBurstAt: UInt64?

    public init() {}

    /// Records existing completion timestamps without firing so enabling confetti or restoring never replays old bursts.
    public mutating func resetSeen(from sections: [SectionView]) {
        seenEvents.merge(currentEvents(in: sections), uniquingKeysWith: max)
    }

    /// Returns true when at least one fresh, previously unseen completion should trigger a confetti burst.
    /// Fires independently of whether another agent is `.blocked`, while respecting user toggle, visibility, and Reduce Motion.
    public mutating func shouldFire(
        in sections: [SectionView],
        now: UInt64,
        enabled: Bool,
        panelVisible: Bool,
        reduceMotion: Bool
    ) -> Bool {
        // A background record can hide a completion briefly; keep it seen until it is too old to fire.
        seenEvents = seenEvents.filter { elapsed(since: $0.value, now: now) < Self.freshnessWindow }
        var hasFreshUnseen = false
        for (key, eventAt) in currentEvents(in: sections) {
            guard now >= eventAt, now - eventAt < Self.freshnessWindow,
                  seenEvents[key].map({ eventAt > $0 }) ?? true else { continue }
            // Mark it even if the burst is disabled, hidden, or on cooldown.
            seenEvents[key] = eventAt
            hasFreshUnseen = true
        }

        guard hasFreshUnseen, enabled, panelVisible, !reduceMotion else { return false }
        if let lastBurstAt, elapsed(since: lastBurstAt, now: now) < Self.cooldown {
            return false
        }
        lastBurstAt = now
        return true
    }

    private func currentEvents(in sections: [SectionView]) -> [EventKey: UInt64] {
        var events: [EventKey: UInt64] = [:]
        for section in sections where !section.stale {
            for row in section.rows {
                if let eventAt = row.completionEventAt {
                    events[EventKey(sourceID: row.sourceID, agentKey: row.key)] = eventAt
                }
            }
        }
        return events
    }
}

/// Deterministic RGB color for a confetti piece (AppKit-independent so physics stays in OverlayCore).
public struct ConfettiColor: Equatable {
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

public enum ConfettiShape: CaseIterable, Equatable {
    case ribbon, square, circle
}

public enum ConfettiCannon: CaseIterable, Equatable {
    case bottomLeft, bottomRight
}

/// Precomputed damped-gravity trajectory and 3D tumble specification for one CoreAnimation confetti layer.
public struct ConfettiParticle: Equatable {
    public let cannon: ConfettiCannon
    public let shape: ConfettiShape
    public let color: ConfettiColor
    public let size: CGSize
    public let delay: Double
    public let duration: Double
    /// Sampled positions in unflipped screen-local coordinates (y = 0 at bottom edge, y = height at top edge).
    public let positions: [CGPoint]
    /// Initial Euler angles (radians) for X/Y/Z 3D paper tumble.
    public let initialAngles: (x: Double, y: Double, z: Double)
    /// Angular velocities (radians/sec) for X/Y/Z 3D paper tumble.
    public let angularVelocity: (x: Double, y: Double, z: Double)
    /// Normalized time [0, 1] at which opacity begins fading to zero.
    public let fadeStartFraction: Double
    /// Subtle depth factor (0.78...1.12) controlling visual weight and opacity.
    public let depth: Double
    /// Metallic foil flag for subtle specular glint during 3D paper tumble.
    public let isFoil: Bool

    public static func == (lhs: ConfettiParticle, rhs: ConfettiParticle) -> Bool {
        lhs.cannon == rhs.cannon
            && lhs.shape == rhs.shape
            && lhs.color == rhs.color
            && lhs.size == rhs.size
            && lhs.delay == rhs.delay
            && lhs.duration == rhs.duration
            && lhs.positions == rhs.positions
            && lhs.initialAngles.x == rhs.initialAngles.x
            && lhs.initialAngles.y == rhs.initialAngles.y
            && lhs.initialAngles.z == rhs.initialAngles.z
            && lhs.angularVelocity.x == rhs.angularVelocity.x
            && lhs.angularVelocity.y == rhs.angularVelocity.y
            && lhs.angularVelocity.z == rhs.angularVelocity.z
            && lhs.fadeStartFraction == rhs.fadeStartFraction
            && lhs.depth == rhs.depth
            && lhs.isFoil == rhs.isFoil
    }
}

/// Generates dual bottom-corner cannon bursts with closed-form air drag, gentle flutter sway, and 3D tumble.
public enum ConfettiBurstSpec {
    public static let particlesPerCannon = 120
    public static let positionSampleCount = 24

    /// Cohesive festive palette tuned for readability on both dark and light macOS desktops.
    public static let palette: [ConfettiColor] = [
        ConfettiColor(red: 0.97, green: 0.79, blue: 0.28), // warm gold
        ConfettiColor(red: 1.00, green: 0.37, blue: 0.42), // coral red
        ConfettiColor(red: 0.22, green: 0.74, blue: 0.97), // sky blue (matches dog's ball)
        ConfettiColor(red: 0.20, green: 0.83, blue: 0.60), // emerald mint (matches .done)
        ConfettiColor(red: 0.65, green: 0.55, blue: 0.98), // vivid lavender
        ConfettiColor(red: 0.98, green: 0.57, blue: 0.24), // tangerine
        ConfettiColor(red: 0.96, green: 0.45, blue: 0.71), // rose pink
    ]

    public static func makeParticles(in boundsSize: CGSize) -> [ConfettiParticle] {
        var generator = SystemRandomNumberGenerator()
        return makeParticles(in: boundsSize, using: &generator)
    }

    public static func makeParticles<G: RandomNumberGenerator>(
        in boundsSize: CGSize,
        using rng: inout G
    ) -> [ConfettiParticle] {
        guard boundsSize.width.isFinite, boundsSize.height.isFinite,
              boundsSize.width >= 32, boundsSize.height >= 32 else { return [] }
        let width = Double(boundsSize.width)
        let height = Double(boundsSize.height)
        var particles: [ConfettiParticle] = []
        particles.reserveCapacity(particlesPerCannon * 2)

        for cannon in ConfettiCannon.allCases {
            for index in 0..<particlesPerCannon {
                particles.append(makeParticle(cannon: cannon, index: index, width: width, height: height, using: &rng))
            }
        }
        return particles
    }

    /// Total time in seconds after which every particle in `particles` has faded completely out.
    public static func totalDuration(of particles: [ConfettiParticle]) -> Double {
        particles.map { $0.delay + $0.duration }.max() ?? 0
    }

    private static func makeParticle<G: RandomNumberGenerator>(
        cannon: ConfettiCannon,
        index: Int,
        width: Double,
        height: Double,
        using rng: inout G
    ) -> ConfettiParticle {
        let direction: Double = cannon == .bottomLeft ? 1.0 : -1.0
        let x0 = cannon == .bottomLeft
            ? Double.random(in: -8...22, using: &rng)
            : width - Double.random(in: -8...22, using: &rng)
        let y0 = height * Double.random(in: 0.02...0.10, using: &rng)

        // Air drag (1/s) and terminal falling speed (pt/s) give papery deceleration and graceful float-down.
        let drag = Double.random(in: 1.95...2.75, using: &rng)
        let terminalFall = max(130, height * Double.random(in: 0.21...0.29, using: &rng))

        // Scale initial velocities to display dimensions so arcs fill any monitor from 13" laptop to 6K XDR.
        let horizontalReach = width * Double.random(in: 0.08...0.90, using: &rng)
        let verticalReach = height * Double.random(in: 0.42...0.95, using: &rng)
        let vx0 = direction * horizontalReach * drag
        // Account for terminal-velocity drag loss so peaks land squarely inside the upper half of the display.
        let vy0 = (verticalReach * drag) + (terminalFall * 2.3)

        let swayAmplitude = Double.random(in: 10...28, using: &rng)
        let swayFrequency = Double.random(in: 3.0...6.2, using: &rng)
        let swayPhase = Double.random(in: 0...(2 * .pi), using: &rng)

        // Slight volley stagger gives a lively cannon blast instead of a single rigid shell.
        let delay = Double.random(in: 0.0...0.18, using: &rng)
        let duration = Double.random(in: 2.15...2.85, using: &rng)

        var positions: [CGPoint] = []
        positions.reserveCapacity(positionSampleCount)
        let lastStep = Double(positionSampleCount - 1)
        for step in 0..<positionSampleCount {
            let t = duration * (Double(step) / lastStep)
            let decay = 1.0 - exp(-drag * t)
            let swayEnvelope = 1.0 - exp(-1.6 * t)
            let x = x0 + (vx0 / drag) * decay + swayAmplitude * sin(swayFrequency * t + swayPhase) * swayEnvelope
            let y = y0 + ((vy0 + terminalFall) / drag) * decay - terminalFall * t
            positions.append(CGPoint(x: x, y: y))
        }

        let shapeRoll = Double.random(in: 0...1, using: &rng)
        let shape: ConfettiShape
        let size: CGSize
        if shapeRoll < 0.65 {
            shape = .ribbon
            size = CGSize(width: Double.random(in: 10...15, using: &rng),
                          height: Double.random(in: 5...7.5, using: &rng))
        } else if shapeRoll < 0.85 {
            shape = .square
            let side = Double.random(in: 6.5...9.5, using: &rng)
            size = CGSize(width: side, height: side)
        } else {
            shape = .circle
            let diameter = Double.random(in: 6.5...9.0, using: &rng)
            size = CGSize(width: diameter, height: diameter)
        }

        let color = palette[index % palette.count]
        let initialAngles = (
            x: Double.random(in: 0...(2 * .pi), using: &rng),
            y: Double.random(in: 0...(2 * .pi), using: &rng),
            z: Double.random(in: 0...(2 * .pi), using: &rng)
        )
        let angularVelocity = (
            x: Double.random(in: 4.5...10.5, using: &rng) * (Bool.random(using: &rng) ? 1 : -1),
            y: Double.random(in: 3.5...9.0, using: &rng) * (Bool.random(using: &rng) ? 1 : -1),
            z: Double.random(in: 2.0...6.5, using: &rng) * direction
        )
        let fadeStartFraction = Double.random(in: 0.68...0.78, using: &rng)
        let depth = Double.random(in: 0.78...1.12, using: &rng)
        let scaledSize = CGSize(width: size.width * depth, height: size.height * depth)
        let isFoil = index % 4 == 0

        return ConfettiParticle(
            cannon: cannon,
            shape: shape,
            color: color,
            size: scaledSize,
            delay: delay,
            duration: duration,
            positions: positions,
            initialAngles: initialAngles,
            angularVelocity: angularVelocity,
            fadeStartFraction: fadeStartFraction,
            depth: depth,
            isFoil: isFoil
        )
    }
}
