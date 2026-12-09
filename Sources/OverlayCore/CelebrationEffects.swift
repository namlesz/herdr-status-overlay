import CoreGraphics
import Foundation

/// All available full-screen completion celebration effects.
public enum CelebrationEffect: String, Codable, CaseIterable, Equatable, Hashable {
    case confetti
    case fireworks
    case meteorShower
    case bubbles
    case balloons
    case starlightRain
    case aurora
    case pulseRings
    case streamers
    case bouncyBalls
    case sakuraPetals

    public var title: String {
        switch self {
        case .confetti: return "Confetti"
        case .fireworks: return "Fireworks"
        case .meteorShower: return "Meteor shower"
        case .bubbles: return "Bubbles"
        case .balloons: return "Balloons"
        case .starlightRain: return "Starlight rain"
        case .aurora: return "Aurora"
        case .pulseRings: return "Pulse rings"
        case .streamers: return "Streamers"
        case .bouncyBalls: return "Bouncy balls"
        case .sakuraPetals: return "Sakura petals"
        }
    }
}

/// User preference for completion celebrations: disabled, random pool, or a specific effect.
public enum CelebrationSelection: Equatable, Hashable {
    case off
    case random
    case fixed(CelebrationEffect)

    public var isEnabled: Bool {
        if case .off = self { return false }
        return true
    }

    public var rawValue: String {
        switch self {
        case .off: return "off"
        case .random: return "random"
        case .fixed(let effect): return effect.rawValue
        }
    }

    public init?(rawValue: String) {
        switch rawValue {
        case "off":
            self = .off
        case "random":
            self = .random
        default:
            guard let effect = CelebrationEffect(rawValue: rawValue) else { return nil }
            self = .fixed(effect)
        }
    }
}

extension CelebrationSelection: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let parsed = CelebrationSelection(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown celebration selection: \(raw)")
        }
        self = parsed
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Resolves the next celebration effect, avoiding immediate back-to-back repeats in `.random` mode.
public struct CelebrationPicker: Equatable {
    public private(set) var lastEffect: CelebrationEffect?

    public init() {}

    public mutating func pick(for selection: CelebrationSelection) -> CelebrationEffect? {
        var rng = SystemRandomNumberGenerator()
        return pick(for: selection, using: &rng)
    }

    public mutating func pick<G: RandomNumberGenerator>(
        for selection: CelebrationSelection,
        using rng: inout G
    ) -> CelebrationEffect? {
        switch selection {
        case .off:
            return nil
        case .fixed(let effect):
            lastEffect = effect
            return effect
        case .random:
            let all = CelebrationEffect.allCases
            let candidates = all.count > 1 ? all.filter { $0 != lastEffect } : all
            guard let chosen = candidates.randomElement(using: &rng) else { return nil }
            lastEffect = chosen
            return chosen
        }
    }
}

// MARK: - Fireworks

public struct FireworkSpark: Equatable {
    public let color: ConfettiColor
    public let length: Double
    public let thickness: Double
    public let delay: Double
    public let duration: Double
    public let positions: [CGPoint]
    public let angles: [Double]
    public let twinklePhase: Double
}

public struct FireworkShell: Equatable {
    public let launchStart: CGPoint
    public let burstCenter: CGPoint
    public let color: ConfettiColor
    public let launchDelay: Double
    public let launchDuration: Double
    public let flashRadius: Double
    public let sparks: [FireworkSpark]
}

public struct FireworksScene: Equatable {
    public let shells: [FireworkShell]

    public var isEmpty: Bool { shells.isEmpty }
    public var totalDuration: Double {
        shells.flatMap { shell -> [Double] in
            let flashEnd = shell.launchDelay + shell.launchDuration + 0.35
            return [flashEnd] + shell.sparks.map { $0.delay + $0.duration }
        }.max() ?? 0
    }
}

public enum FireworksSpec {
    public static let shellCount = 4
    public static let sparksPerShell = 38
    public static let sparkSampleCount = 14

    public static let palette: [ConfettiColor] = [
        ConfettiColor(red: 1.00, green: 0.80, blue: 0.25), // bright gold
        ConfettiColor(red: 1.00, green: 0.36, blue: 0.48), // ruby coral
        ConfettiColor(red: 0.24, green: 0.82, blue: 1.00), // electric cyan
        ConfettiColor(red: 0.72, green: 0.56, blue: 1.00), // luminous violet
        ConfettiColor(red: 0.25, green: 0.90, blue: 0.64), // emerald spark
        ConfettiColor(red: 1.00, green: 0.60, blue: 0.26), // amber burst
    ]

    public static func makeScene<G: RandomNumberGenerator>(
        in boundsSize: CGSize,
        using rng: inout G
    ) -> FireworksScene {
        guard validBounds(boundsSize) else { return FireworksScene(shells: []) }
        let width = Double(boundsSize.width)
        let height = Double(boundsSize.height)
        let scale = min(width, height)

        // Shuffle horizontal lanes so shells spread cleanly across the sky without colliding.
        var lanes = Array(0..<shellCount)
        lanes.shuffle(using: &rng)
        var colorPool = palette
        colorPool.shuffle(using: &rng)

        var shells: [FireworkShell] = []
        shells.reserveCapacity(shellCount)

        for i in 0..<shellCount {
            let lane = Double(lanes[i])
            let laneMin = 0.16 + (lane / Double(shellCount)) * 0.68
            let laneMax = 0.16 + ((lane + 1.0) / Double(shellCount)) * 0.68
            let cx = width * Double.random(in: (laneMin + 0.03)...(laneMax - 0.03), using: &rng)
            let cy = height * Double.random(in: 0.56...0.82, using: &rng)
            let center = CGPoint(x: cx, y: cy)
            let launchStart = CGPoint(x: cx + Double.random(in: -35...35, using: &rng), y: -12)

            let primaryColor = colorPool[i % colorPool.count]
            let accentColor = colorPool[(i + 2) % colorPool.count]
            let launchDelay = Double(i) * 0.28 + Double.random(in: 0.0...0.08, using: &rng)
            let launchDuration = Double.random(in: 0.30...0.38, using: &rng)
            let burstTime = launchDelay + launchDuration
            let flashRadius = scale * Double.random(in: 0.055...0.08)

            var sparks: [FireworkSpark] = []
            sparks.reserveCapacity(sparksPerShell)

            let outerCount = 24
            let innerCount = sparksPerShell - outerCount
            let gravity = max(160, height * 0.24)

            for s in 0..<sparksPerShell {
                let isOuter = s < outerCount
                let ringIndex = isOuter ? s : (s - outerCount)
                let ringTotal = isOuter ? outerCount : innerCount
                let baseAngle = (Double(ringIndex) / Double(ringTotal)) * (2 * .pi)
                let angle = baseAngle + Double.random(in: -0.14...0.14, using: &rng)
                let speed = scale * (isOuter
                    ? Double.random(in: 0.34...0.52, using: &rng)
                    : Double.random(in: 0.17...0.30, using: &rng))
                let drag = Double.random(in: 1.75...2.25, using: &rng)
                let duration = isOuter
                    ? Double.random(in: 1.25...1.65, using: &rng)
                    : Double.random(in: 1.00...1.35, using: &rng)
                let delay = burstTime + Double.random(in: 0.0...0.05, using: &rng)

                let vx0 = cos(angle) * speed
                let vy0 = sin(angle) * speed

                var positions: [CGPoint] = []
                var angles: [Double] = []
                positions.reserveCapacity(sparkSampleCount)
                angles.reserveCapacity(sparkSampleCount)
                let lastStep = Double(sparkSampleCount - 1)
                for step in 0..<sparkSampleCount {
                    let t = duration * (Double(step) / lastStep)
                    let decay = (1.0 - exp(-drag * t)) / drag
                    let x = cx + vx0 * decay
                    let y = cy + vy0 * decay - 0.5 * gravity * t * t * 0.65
                    let vx = vx0 * exp(-drag * t)
                    let vy = vy0 * exp(-drag * t) - gravity * t * 0.65
                    positions.append(CGPoint(x: x, y: y))
                    angles.append(atan2(vy, vx))
                }

                let sparkColor: ConfettiColor
                if !isOuter && s % 2 == 0 {
                    sparkColor = ConfettiColor(red: 1.0, green: 0.96, blue: 0.84)
                } else if s % 4 == 0 {
                    sparkColor = accentColor
                } else {
                    sparkColor = primaryColor
                }

                sparks.append(FireworkSpark(
                    color: sparkColor,
                    length: isOuter ? Double.random(in: 11...18, using: &rng) : Double.random(in: 8...13, using: &rng),
                    thickness: isOuter ? Double.random(in: 2.6...3.8, using: &rng) : Double.random(in: 2.2...3.2, using: &rng),
                    delay: delay,
                    duration: duration,
                    positions: positions,
                    angles: angles,
                    twinklePhase: Double.random(in: 0...(2 * .pi), using: &rng)
                ))
            }

            shells.append(FireworkShell(
                launchStart: launchStart,
                burstCenter: center,
                color: primaryColor,
                launchDelay: launchDelay,
                launchDuration: launchDuration,
                flashRadius: flashRadius,
                sparks: sparks
            ))
        }

        return FireworksScene(shells: shells)
    }
}

// MARK: - Meteor Shower

public struct StardustMote: Equatable {
    public let start: CGPoint
    public let end: CGPoint
    public let size: Double
    public let color: ConfettiColor
    public let delay: Double
    public let duration: Double
}

public struct MeteorStreak: Equatable {
    public let start: CGPoint
    public let end: CGPoint
    public let angle: Double
    public let tailLength: Double
    public let thickness: Double
    public let color: ConfettiColor
    public let delay: Double
    public let duration: Double
}

public struct MeteorShowerScene: Equatable {
    public let meteors: [MeteorStreak]
    public let motes: [StardustMote]

    public var isEmpty: Bool { meteors.isEmpty }
    public var totalDuration: Double {
        let m1 = meteors.map { $0.delay + $0.duration }.max() ?? 0
        let m2 = motes.map { $0.delay + $0.duration }.max() ?? 0
        return max(m1, m2)
    }
}

public enum MeteorShowerSpec {
    public static let meteorCount = 18
    public static let motesPerMeteor = 5

    public static let palette: [ConfettiColor] = [
        ConfettiColor(red: 0.56, green: 0.85, blue: 1.00), // starlight cyan
        ConfettiColor(red: 1.00, green: 0.88, blue: 0.52), // warm comet gold
        ConfettiColor(red: 0.78, green: 0.70, blue: 1.00), // nebula violet
        ConfettiColor(red: 0.96, green: 0.98, blue: 1.00), // crisp white-blue
    ]

    public static func makeScene<G: RandomNumberGenerator>(
        in boundsSize: CGSize,
        using rng: inout G
    ) -> MeteorShowerScene {
        guard validBounds(boundsSize) else { return MeteorShowerScene(meteors: [], motes: []) }
        let width = Double(boundsSize.width)
        let height = Double(boundsSize.height)
        let diagonal = hypot(width, height)
        let flowsRight = Bool.random(using: &rng)
        let baseHeading = flowsRight ? -0.56 : (.pi + 0.56) // ~32° downward diagonal

        var meteors: [MeteorStreak] = []
        var motes: [StardustMote] = []
        meteors.reserveCapacity(meteorCount)
        motes.reserveCapacity(meteorCount * motesPerMeteor)

        for i in 0..<meteorCount {
            let angle = baseHeading + Double.random(in: -0.10...0.10, using: &rng)
            let travel = diagonal * Double.random(in: 0.36...0.64, using: &rng)
            let startX: Double
            let startY: Double
            if Bool.random(using: &rng) {
                // Enter along top edge.
                startX = flowsRight
                    ? width * Double.random(in: -0.05...0.75, using: &rng)
                    : width * Double.random(in: 0.25...1.05, using: &rng)
                startY = height + Double.random(in: 12...60, using: &rng)
            } else {
                // Enter along upper side edge.
                startX = flowsRight ? -Double.random(in: 12...50, using: &rng) : width + Double.random(in: 12...50, using: &rng)
                startY = height * Double.random(in: 0.45...1.02, using: &rng)
            }
            let start = CGPoint(x: startX, y: startY)
            let end = CGPoint(x: startX + cos(angle) * travel, y: startY + sin(angle) * travel)
            let delay = (Double(i) / Double(meteorCount)) * 1.25 + Double.random(in: 0.0...0.18, using: &rng)
            let duration = Double.random(in: 0.62...0.98, using: &rng)
            let color = palette[i % palette.count]

            meteors.append(MeteorStreak(
                start: start,
                end: end,
                angle: angle,
                tailLength: Double.random(in: 110...205, using: &rng),
                thickness: Double.random(in: 2.5...4.2, using: &rng),
                color: color,
                delay: delay,
                duration: duration
            ))

            for m in 0..<motesPerMeteor {
                let frac = (Double(m) + 0.5) / Double(motesPerMeteor) * 0.72 + 0.14
                let mx = start.x + (end.x - start.x) * frac + Double.random(in: -8...8, using: &rng)
                let my = start.y + (end.y - start.y) * frac + Double.random(in: -8...8, using: &rng)
                let driftX = Double.random(in: -18...18, using: &rng)
                let driftY = -Double.random(in: 20...48, using: &rng)
                motes.append(StardustMote(
                    start: CGPoint(x: mx, y: my),
                    end: CGPoint(x: mx + driftX, y: my + driftY),
                    size: Double.random(in: 3.0...5.5, using: &rng),
                    color: color,
                    delay: delay + duration * frac,
                    duration: Double.random(in: 0.55...0.95, using: &rng)
                ))
            }
        }

        return MeteorShowerScene(meteors: meteors, motes: motes)
    }
}

// MARK: - Soap Bubbles

public struct BubbleParticle: Equatable {
    public let diameter: Double
    public let color: ConfettiColor
    public let delay: Double
    public let duration: Double
    public let positions: [CGPoint]
    public let popFraction: Double
    public let wobbleCycles: Double
}

public struct BubblesScene: Equatable {
    public let bubbles: [BubbleParticle]

    public var isEmpty: Bool { bubbles.isEmpty }
    public var totalDuration: Double {
        bubbles.map { $0.delay + $0.duration + 0.22 }.max() ?? 0
    }
}

public enum BubblesSpec {
    public static let bubbleCount = 46
    public static let positionSampleCount = 16

    public static let palette: [ConfettiColor] = [
        ConfettiColor(red: 0.40, green: 0.84, blue: 1.00), // aqua
        ConfettiColor(red: 0.74, green: 0.62, blue: 1.00), // iridescent lilac
        ConfettiColor(red: 1.00, green: 0.62, blue: 0.84), // pearl pink
        ConfettiColor(red: 0.42, green: 0.94, blue: 0.78), // seafoam mint
        ConfettiColor(red: 0.64, green: 0.90, blue: 1.00), // ice sky
    ]

    public static func makeScene<G: RandomNumberGenerator>(
        in boundsSize: CGSize,
        using rng: inout G
    ) -> BubblesScene {
        guard validBounds(boundsSize) else { return BubblesScene(bubbles: []) }
        let width = Double(boundsSize.width)
        let height = Double(boundsSize.height)

        var bubbles: [BubbleParticle] = []
        bubbles.reserveCapacity(bubbleCount)

        for i in 0..<bubbleCount {
            let diameter = Double.random(in: 22...58, using: &rng)
            let laneCenter = (Double(i) + 0.5) / Double(bubbleCount)
            let x0 = max(diameter, min(width - diameter, width * (laneCenter + Double.random(in: -0.04...0.04, using: &rng))))
            let y0 = -diameter * Double.random(in: 0.6...1.4, using: &rng)
            let rise = height * Double.random(in: 0.62...0.98, using: &rng)
            let swayAmp = Double.random(in: 16...44, using: &rng)
            let swayFreq = Double.random(in: 2.0...4.2, using: &rng)
            let swayPhase = Double.random(in: 0...(2 * .pi), using: &rng)
            let drift = Double.random(in: -35...35, using: &rng)
            let delay = Double.random(in: 0.0...0.85, using: &rng)
            let duration = Double.random(in: 1.95...2.55, using: &rng)

            var positions: [CGPoint] = []
            positions.reserveCapacity(positionSampleCount)
            let lastStep = Double(positionSampleCount - 1)
            for step in 0..<positionSampleCount {
                let u = Double(step) / lastStep
                let easedY = u - 0.08 * sin(u * .pi)
                let x = x0 + drift * u + swayAmp * sin(swayFreq * u * .pi + swayPhase) * min(1.0, u * 3.0)
                let y = y0 + rise * easedY
                positions.append(CGPoint(x: x, y: y))
            }

            bubbles.append(BubbleParticle(
                diameter: diameter,
                color: palette[i % palette.count],
                delay: delay,
                duration: duration,
                positions: positions,
                popFraction: 0.90,
                wobbleCycles: Double.random(in: 2.0...3.5, using: &rng)
            ))
        }

        return BubblesScene(bubbles: bubbles)
    }
}

// MARK: - Party Balloons

public struct BalloonParticle: Equatable {
    public let size: CGSize
    public let stringLength: Double
    public let color: ConfettiColor
    public let delay: Double
    public let duration: Double
    public let positions: [CGPoint]
    public let tiltAngles: [Double]
}

public struct BalloonsScene: Equatable {
    public let balloons: [BalloonParticle]

    public var isEmpty: Bool { balloons.isEmpty }
    public var totalDuration: Double {
        balloons.map { $0.delay + $0.duration }.max() ?? 0
    }
}

public enum BalloonsSpec {
    public static let balloonCount = 24
    public static let positionSampleCount = 16

    public static let palette: [ConfettiColor] = [
        ConfettiColor(red: 1.00, green: 0.36, blue: 0.42), // festive red
        ConfettiColor(red: 0.22, green: 0.74, blue: 0.98), // sky blue
        ConfettiColor(red: 0.98, green: 0.78, blue: 0.24), // sunny gold
        ConfettiColor(red: 0.20, green: 0.82, blue: 0.58), // emerald
        ConfettiColor(red: 0.68, green: 0.52, blue: 0.98), // grape violet
        ConfettiColor(red: 1.00, green: 0.56, blue: 0.24), // tangerine
        ConfettiColor(red: 0.98, green: 0.46, blue: 0.72), // bubblegum pink
    ]

    public static func makeScene<G: RandomNumberGenerator>(
        in boundsSize: CGSize,
        using rng: inout G
    ) -> BalloonsScene {
        guard validBounds(boundsSize) else { return BalloonsScene(balloons: []) }
        let width = Double(boundsSize.width)
        let height = Double(boundsSize.height)

        var lanes = Array(0..<balloonCount)
        lanes.shuffle(using: &rng)

        var balloons: [BalloonParticle] = []
        balloons.reserveCapacity(balloonCount)

        for i in 0..<balloonCount {
            let bw = Double.random(in: 36...50, using: &rng)
            let bh = bw * 1.24
            let stringLength = Double.random(in: 36...54, using: &rng)
            let laneFrac = (Double(lanes[i]) + 0.5) / Double(balloonCount)
            let x0 = width * (0.05 + laneFrac * 0.90) + Double.random(in: -16...16, using: &rng)
            let y0 = -(bh + stringLength * 0.6)
            let yEnd = height + bh + stringLength
            let swayAmp = Double.random(in: 18...42, using: &rng)
            let swayFreq = Double.random(in: 1.6...2.8, using: &rng)
            let swayPhase = Double.random(in: 0...(2 * .pi), using: &rng)
            let delay = Double.random(in: 0.0...0.78, using: &rng)
            let duration = Double.random(in: 2.35...2.85, using: &rng)

            var positions: [CGPoint] = []
            var tilts: [Double] = []
            positions.reserveCapacity(positionSampleCount)
            tilts.reserveCapacity(positionSampleCount)
            let lastStep = Double(positionSampleCount - 1)
            for step in 0..<positionSampleCount {
                let u = Double(step) / lastStep
                // Gentle buoyancy acceleration.
                let progress = u * u * 0.25 + u * 0.75
                let x = x0 + swayAmp * sin(swayFreq * u * .pi + swayPhase)
                let y = y0 + (yEnd - y0) * progress
                let dxDu = swayAmp * swayFreq * .pi * cos(swayFreq * u * .pi + swayPhase)
                let tilt = max(-0.20, min(0.20, -dxDu / 420.0))
                positions.append(CGPoint(x: x, y: y))
                tilts.append(tilt)
            }

            balloons.append(BalloonParticle(
                size: CGSize(width: bw, height: bh),
                stringLength: stringLength,
                color: palette[i % palette.count],
                delay: delay,
                duration: duration,
                positions: positions,
                tiltAngles: tilts
            ))
        }

        return BalloonsScene(balloons: balloons)
    }
}

// MARK: - Starlight Rain

public struct StarParticle: Equatable {
    public let points: Int
    public let size: Double
    public let color: ConfettiColor
    public let delay: Double
    public let duration: Double
    public let positions: [CGPoint]
    public let initialRotation: Double
    public let spinYVelocity: Double
    public let spinZVelocity: Double
    public let twinkleMinOpacity: Double
}

public struct StarlightRainScene: Equatable {
    public let stars: [StarParticle]

    public var isEmpty: Bool { stars.isEmpty }
    public var totalDuration: Double {
        stars.map { $0.delay + $0.duration }.max() ?? 0
    }
}

public enum StarlightRainSpec {
    public static let starCount = 82
    public static let positionSampleCount = 14

    public static let palette: [ConfettiColor] = [
        ConfettiColor(red: 1.00, green: 0.84, blue: 0.30), // rich gold
        ConfettiColor(red: 1.00, green: 0.93, blue: 0.62), // champagne
        ConfettiColor(red: 0.68, green: 0.88, blue: 1.00), // ice starlight
        ConfettiColor(red: 1.00, green: 0.76, blue: 0.86), // rose gold
        ConfettiColor(red: 0.98, green: 0.98, blue: 1.00), // star white
    ]

    public static func makeScene<G: RandomNumberGenerator>(
        in boundsSize: CGSize,
        using rng: inout G
    ) -> StarlightRainScene {
        guard validBounds(boundsSize) else { return StarlightRainScene(stars: []) }
        let width = Double(boundsSize.width)
        let height = Double(boundsSize.height)

        var stars: [StarParticle] = []
        stars.reserveCapacity(starCount)

        for i in 0..<starCount {
            let size = Double.random(in: 11...23, using: &rng)
            let points = Double.random(in: 0...1, using: &rng) < 0.62 ? 4 : 5
            let x0 = width * Double.random(in: 0.02...0.98, using: &rng)
            let y0 = height + Double.random(in: 10...54, using: &rng)
            let drop = height * Double.random(in: 0.58...1.08, using: &rng)
            let drift = Double.random(in: -48...48, using: &rng)
            let swayAmp = Double.random(in: 8...22, using: &rng)
            let swayFreq = Double.random(in: 2.0...4.0, using: &rng)
            let swayPhase = Double.random(in: 0...(2 * .pi), using: &rng)
            let delay = Double.random(in: 0.0...0.92, using: &rng)
            let duration = Double.random(in: 1.95...2.55, using: &rng)

            var positions: [CGPoint] = []
            positions.reserveCapacity(positionSampleCount)
            let lastStep = Double(positionSampleCount - 1)
            for step in 0..<positionSampleCount {
                let u = Double(step) / lastStep
                let x = x0 + drift * u + swayAmp * sin(swayFreq * u * .pi + swayPhase)
                let y = y0 - drop * (0.2 * u * u + 0.8 * u)
                positions.append(CGPoint(x: x, y: y))
            }

            stars.append(StarParticle(
                points: points,
                size: size,
                color: palette[i % palette.count],
                delay: delay,
                duration: duration,
                positions: positions,
                initialRotation: Double.random(in: 0...(2 * .pi), using: &rng),
                spinYVelocity: Double.random(in: 2.2...5.8, using: &rng) * (Bool.random(using: &rng) ? 1 : -1),
                spinZVelocity: Double.random(in: 0.8...2.6, using: &rng) * (Bool.random(using: &rng) ? 1 : -1),
                twinkleMinOpacity: Double.random(in: 0.35...0.58, using: &rng)
            ))
        }

        return StarlightRainScene(stars: stars)
    }
}

// MARK: - Aurora

public struct AuroraBand: Equatable {
    public let size: CGSize
    public let startPosition: CGPoint
    public let midPosition: CGPoint
    public let endPosition: CGPoint
    public let rotation: Double
    public let colors: [ConfettiColor]
    public let peakOpacity: Double
    public let delay: Double
    public let duration: Double
}

public struct AuroraMote: Equatable {
    public let start: CGPoint
    public let end: CGPoint
    public let size: Double
    public let color: ConfettiColor
    public let delay: Double
    public let duration: Double
}

public struct AuroraScene: Equatable {
    public let bands: [AuroraBand]
    public let motes: [AuroraMote]

    public var isEmpty: Bool { bands.isEmpty }
    public var totalDuration: Double {
        let b = bands.map { $0.delay + $0.duration }.max() ?? 0
        let m = motes.map { $0.delay + $0.duration }.max() ?? 0
        return max(b, m)
    }
}

public enum AuroraSpec {
    public static let bandCount = 4
    public static let moteCount = 46

    public static func makeScene<G: RandomNumberGenerator>(
        in boundsSize: CGSize,
        using rng: inout G
    ) -> AuroraScene {
        guard validBounds(boundsSize) else { return AuroraScene(bands: [], motes: []) }
        let width = Double(boundsSize.width)
        let height = Double(boundsSize.height)

        let bandPalettes: [[ConfettiColor]] = [
            [ConfettiColor(red: 0.16, green: 0.88, blue: 0.66), ConfettiColor(red: 0.20, green: 0.78, blue: 0.98)],
            [ConfettiColor(red: 0.24, green: 0.82, blue: 1.00), ConfettiColor(red: 0.56, green: 0.48, blue: 0.98)],
            [ConfettiColor(red: 0.52, green: 0.44, blue: 0.98), ConfettiColor(red: 0.96, green: 0.46, blue: 0.78)],
            [ConfettiColor(red: 0.22, green: 0.92, blue: 0.74), ConfettiColor(red: 0.98, green: 0.80, blue: 0.44)],
        ]

        var bands: [AuroraBand] = []
        bands.reserveCapacity(bandCount)
        let sweepRight = Bool.random(using: &rng)
        let dir = sweepRight ? 1.0 : -1.0

        for i in 0..<bandCount {
            let bw = width * Double.random(in: 0.72...1.05, using: &rng)
            let bh = height * Double.random(in: 0.18...0.28, using: &rng)
            let baseY = height * (0.94 - Double(i) * 0.055)
            let baseX = width * (0.35 + Double(i) * 0.10)
            let shiftX = dir * width * Double.random(in: 0.12...0.22, using: &rng)
            let waveY = Double.random(in: 14...30, using: &rng) * (i % 2 == 0 ? -1 : 1)

            bands.append(AuroraBand(
                size: CGSize(width: bw, height: bh),
                startPosition: CGPoint(x: baseX - shiftX, y: baseY),
                midPosition: CGPoint(x: baseX, y: baseY + waveY),
                endPosition: CGPoint(x: baseX + shiftX, y: baseY - waveY * 0.5),
                rotation: Double.random(in: -0.09...0.09, using: &rng),
                colors: bandPalettes[i % bandPalettes.count],
                peakOpacity: Double.random(in: 0.38...0.52, using: &rng),
                delay: Double(i) * 0.10,
                duration: Double.random(in: 2.65...3.05, using: &rng)
            ))
        }

        let moteColors = [
            ConfettiColor(red: 0.72, green: 1.00, blue: 0.90),
            ConfettiColor(red: 0.74, green: 0.92, blue: 1.00),
            ConfettiColor(red: 0.92, green: 0.82, blue: 1.00),
            ConfettiColor(red: 1.00, green: 0.96, blue: 0.82),
        ]
        var motes: [AuroraMote] = []
        motes.reserveCapacity(moteCount)
        for i in 0..<moteCount {
            let sx = width * Double.random(in: 0.04...0.96, using: &rng)
            let sy = height * Double.random(in: 0.62...0.97, using: &rng)
            motes.append(AuroraMote(
                start: CGPoint(x: sx, y: sy),
                end: CGPoint(x: sx + dir * Double.random(in: 30...85, using: &rng),
                             y: sy + Double.random(in: -34...22, using: &rng)),
                size: Double.random(in: 3.5...7.5, using: &rng),
                color: moteColors[i % moteColors.count],
                delay: Double.random(in: 0.08...0.90, using: &rng),
                duration: Double.random(in: 1.65...2.35, using: &rng)
            ))
        }

        return AuroraScene(bands: bands, motes: motes)
    }
}

// MARK: - Pulse Rings

public struct PulseRing: Equatable {
    public let center: CGPoint
    public let startRadius: Double
    public let endRadius: Double
    public let lineWidth: Double
    public let color: ConfettiColor
    public let delay: Double
    public let duration: Double
}

public struct PulseSpark: Equatable {
    public let start: CGPoint
    public let end: CGPoint
    public let size: Double
    public let color: ConfettiColor
    public let delay: Double
    public let duration: Double
}

public struct PulseRingsScene: Equatable {
    public let rings: [PulseRing]
    public let sparks: [PulseSpark]

    public var isEmpty: Bool { rings.isEmpty }
    public var totalDuration: Double {
        let r = rings.map { $0.delay + $0.duration }.max() ?? 0
        let s = sparks.map { $0.delay + $0.duration }.max() ?? 0
        return max(r, s)
    }
}

public enum PulseRingsSpec {
    public static let waveCount = 3
    public static let ringsPerWave = 3
    public static let sparksPerWave = 18

    public static let palette: [ConfettiColor] = [
        ConfettiColor(red: 0.22, green: 0.84, blue: 0.66), // emerald mint
        ConfettiColor(red: 0.24, green: 0.78, blue: 1.00), // sky cyan
        ConfettiColor(red: 0.68, green: 0.56, blue: 1.00), // luminous violet
        ConfettiColor(red: 1.00, green: 0.80, blue: 0.30), // warm gold
    ]

    public static func makeScene<G: RandomNumberGenerator>(
        in boundsSize: CGSize,
        origin: CGPoint? = nil,
        using rng: inout G
    ) -> PulseRingsScene {
        guard validBounds(boundsSize) else { return PulseRingsScene(rings: [], sparks: []) }
        let width = Double(boundsSize.width)
        let height = Double(boundsSize.height)
        let scale = min(width, height)

        let primaryCenter: CGPoint
        if let origin,
           origin.x.isFinite, origin.y.isFinite,
           origin.x >= 0, origin.x <= width,
           origin.y >= 0, origin.y <= height {
            primaryCenter = CGPoint(
                x: max(40, min(width - 40, Double(origin.x))),
                y: max(40, min(height - 40, Double(origin.y)))
            )
        } else {
            primaryCenter = CGPoint(x: width * 0.5, y: height * 0.54)
        }

        // Place two echo waves across balanced regions away from the primary center.
        let echoLeftX = primaryCenter.x > width * 0.5
            ? width * Double.random(in: 0.20...0.38, using: &rng)
            : width * Double.random(in: 0.62...0.80, using: &rng)
        let echoSecondX = width * Double.random(in: 0.36...0.64, using: &rng)
        let centers: [CGPoint] = [
            primaryCenter,
            CGPoint(x: echoLeftX, y: height * Double.random(in: 0.44...0.74, using: &rng)),
            CGPoint(x: echoSecondX, y: height * Double.random(in: 0.32...0.70, using: &rng)),
        ]

        var rings: [PulseRing] = []
        var sparks: [PulseSpark] = []
        rings.reserveCapacity(waveCount * ringsPerWave)
        sparks.reserveCapacity(waveCount * sparksPerWave)

        for w in 0..<waveCount {
            let center = centers[w]
            let waveDelay = Double(w) * 0.26
            let maxRadius = scale * (w == 0 ? 0.34 : Double.random(in: 0.22...0.29, using: &rng))

            for r in 0..<ringsPerWave {
                let color = palette[(w + r) % palette.count]
                let ringRadius = maxRadius * (0.72 + Double(r) * 0.16)
                rings.append(PulseRing(
                    center: center,
                    startRadius: 16 + Double(r) * 6,
                    endRadius: ringRadius,
                    lineWidth: 5.5 - Double(r) * 1.1,
                    color: color,
                    delay: waveDelay + Double(r) * 0.14,
                    duration: Double.random(in: 1.30...1.65, using: &rng)
                ))
            }

            for s in 0..<sparksPerWave {
                let angle = (Double(s) / Double(sparksPerWave)) * (2 * .pi) + Double.random(in: -0.14...0.14, using: &rng)
                let dist = maxRadius * Double.random(in: 0.62...1.08, using: &rng)
                let startOffset = Double.random(in: 12...24, using: &rng)
                sparks.append(PulseSpark(
                    start: CGPoint(x: center.x + cos(angle) * startOffset, y: center.y + sin(angle) * startOffset),
                    end: CGPoint(x: center.x + cos(angle) * dist, y: center.y + sin(angle) * dist),
                    size: Double.random(in: 4.5...8.0, using: &rng),
                    color: palette[(w + s) % palette.count],
                    delay: waveDelay + Double.random(in: 0.02...0.18, using: &rng),
                    duration: Double.random(in: 1.05...1.45, using: &rng)
                ))
            }
        }

        return PulseRingsScene(rings: rings, sparks: sparks)
    }
}

// MARK: - Streamers

public struct StreamerRibbon: Equatable {
    public let cannon: ConfettiCannon
    public let points: [CGPoint]
    public let lineWidth: Double
    public let color: ConfettiColor
    public let delay: Double
    public let duration: Double
    public let dropDistance: Double
}

public struct StreamerDot: Equatable {
    public let start: CGPoint
    public let peak: CGPoint
    public let end: CGPoint
    public let size: Double
    public let color: ConfettiColor
    public let delay: Double
    public let duration: Double
}

public struct StreamersScene: Equatable {
    public let ribbons: [StreamerRibbon]
    public let dots: [StreamerDot]

    public var isEmpty: Bool { ribbons.isEmpty }
    public var totalDuration: Double {
        let r = ribbons.map { $0.delay + $0.duration }.max() ?? 0
        let d = dots.map { $0.delay + $0.duration }.max() ?? 0
        return max(r, d)
    }
}

public enum StreamersSpec {
    public static let ribbonsPerCannon = 15
    public static let dotsPerCannon = 18
    public static let pathSampleCount = 24

    public static func makeScene<G: RandomNumberGenerator>(
        in boundsSize: CGSize,
        using rng: inout G
    ) -> StreamersScene {
        guard validBounds(boundsSize) else { return StreamersScene(ribbons: [], dots: []) }
        let width = Double(boundsSize.width)
        let height = Double(boundsSize.height)
        let palette = ConfettiBurstSpec.palette

        var ribbons: [StreamerRibbon] = []
        var dots: [StreamerDot] = []
        ribbons.reserveCapacity(ribbonsPerCannon * 2)
        dots.reserveCapacity(dotsPerCannon * 2)

        for cannon in ConfettiCannon.allCases {
            let dir: Double = cannon == .bottomLeft ? 1.0 : -1.0
            let originX = cannon == .bottomLeft ? -8.0 : width + 8.0
            let originY = height * Double.random(in: 0.04...0.10, using: &rng)

            for i in 0..<ribbonsPerCannon {
                let reachX = width * Double.random(in: 0.24...0.86, using: &rng)
                let peakY = height * Double.random(in: 0.52...0.94, using: &rng)
                let endY = peakY - height * Double.random(in: 0.14...0.34, using: &rng)
                let waveAmp = Double.random(in: 14...30, using: &rng)
                let waveCycles = Double.random(in: 2.5...4.5, using: &rng)
                let wavePhase = Double.random(in: 0...(2 * .pi), using: &rng)

                var points: [CGPoint] = []
                points.reserveCapacity(pathSampleCount)
                let lastStep = Double(pathSampleCount - 1)
                for step in 0..<pathSampleCount {
                    let u = Double(step) / lastStep
                    // Quadratic Bezier spine from corner up to apex and curling outward.
                    let ctrlX = originX + dir * reachX * 0.42
                    let ctrlY = peakY * 1.18
                    let targetX = originX + dir * reachX
                    let inv = 1.0 - u
                    let spineX = inv * inv * originX + 2 * inv * u * ctrlX + u * u * targetX
                    let spineY = inv * inv * originY + 2 * inv * u * ctrlY + u * u * endY
                    let tx = 2 * inv * (ctrlX - originX) + 2 * u * (targetX - ctrlX)
                    let ty = 2 * inv * (ctrlY - originY) + 2 * u * (endY - ctrlY)
                    let len = max(1.0, hypot(tx, ty))
                    let nx = -ty / len
                    let ny = tx / len
                    let envelope = sin(u * .pi)
                    let wave = sin(u * waveCycles * 2 * .pi + wavePhase) * waveAmp * envelope
                    points.append(CGPoint(x: spineX + nx * wave, y: spineY + ny * wave))
                }

                ribbons.append(StreamerRibbon(
                    cannon: cannon,
                    points: points,
                    lineWidth: Double.random(in: 4.5...7.5, using: &rng),
                    color: palette[i % palette.count],
                    delay: Double.random(in: 0.0...0.26, using: &rng),
                    duration: Double.random(in: 2.05...2.60, using: &rng),
                    dropDistance: Double.random(in: 65...135, using: &rng)
                ))
            }

            for d in 0..<dotsPerCannon {
                let reachX = width * Double.random(in: 0.16...0.72, using: &rng)
                let peakY = height * Double.random(in: 0.42...0.88, using: &rng)
                let start = CGPoint(x: originX, y: originY)
                let peak = CGPoint(x: originX + dir * reachX * 0.6, y: peakY)
                let end = CGPoint(x: originX + dir * reachX, y: peakY - height * Double.random(in: 0.25...0.50, using: &rng))
                dots.append(StreamerDot(
                    start: start,
                    peak: peak,
                    end: end,
                    size: Double.random(in: 5.5...9.0, using: &rng),
                    color: palette[(d + 2) % palette.count],
                    delay: Double.random(in: 0.0...0.22, using: &rng),
                    duration: Double.random(in: 1.65...2.25, using: &rng)
                ))
            }
        }

        return StreamersScene(ribbons: ribbons, dots: dots)
    }
}

// MARK: - Bouncy Balls (Herdr Mascot Tie-in)

public struct BouncyBallParticle: Equatable {
    public let radius: Double
    public let color: ConfettiColor
    public let delay: Double
    public let duration: Double
    public let positions: [CGPoint]
    public let bounceFractions: [Double]
    public let angularVelocity: Double
    public let fadeStartFraction: Double
}

public struct BouncyBallsScene: Equatable {
    public let balls: [BouncyBallParticle]

    public var isEmpty: Bool { balls.isEmpty }
    public var totalDuration: Double {
        balls.map { $0.delay + $0.duration }.max() ?? 0
    }
}

public enum BouncyBallsSpec {
    public static let ballsPerSide = 11
    public static let positionSampleCount = 44

    /// Dog's signature sky blue paired with festive tennis-ball lime and warm gold accents.
    public static let palette: [ConfettiColor] = [
        ConfettiColor(red: 0.22, green: 0.74, blue: 0.97), // Herdr dog's blue ball
        ConfettiColor(red: 0.14, green: 0.68, blue: 0.95), // bright sky
        ConfettiColor(red: 0.36, green: 0.80, blue: 0.99), // light blue ball
        ConfettiColor(red: 0.66, green: 0.90, blue: 0.22), // tennis lime
        ConfettiColor(red: 0.22, green: 0.74, blue: 0.97), // Herdr dog's blue ball
        ConfettiColor(red: 0.98, green: 0.80, blue: 0.24), // sunny gold
    ]

    public static func makeScene<G: RandomNumberGenerator>(
        in boundsSize: CGSize,
        using rng: inout G
    ) -> BouncyBallsScene {
        guard validBounds(boundsSize) else { return BouncyBallsScene(balls: []) }
        let width = Double(boundsSize.width)
        let height = Double(boundsSize.height)
        let gravity = max(920, height * 1.45)

        var balls: [BouncyBallParticle] = []
        balls.reserveCapacity(ballsPerSide * 2)

        for side in 0..<2 {
            let fromLeft = side == 0
            let dir = fromLeft ? 1.0 : -1.0

            for i in 0..<ballsPerSide {
                let radius = Double.random(in: 12...19, using: &rng)
                var x = fromLeft ? -radius : (width + radius)
                var y = height * Double.random(in: 0.38...0.78, using: &rng)
                let duration = Double.random(in: 2.35...2.95, using: &rng)
                let delay = Double.random(in: 0.0...0.45, using: &rng)
                var vx = dir * (width * Double.random(in: 0.34...0.82, using: &rng)) / duration
                var vy = Double.random(in: 40...220, using: &rng)
                let restitution = Double.random(in: 0.68...0.78, using: &rng)

                var positions: [CGPoint] = []
                var bounceFractions: [Double] = []
                positions.reserveCapacity(positionSampleCount)

                let substeps = 4
                let sampleDt = duration / Double(positionSampleCount - 1)
                let dt = sampleDt / Double(substeps)
                positions.append(CGPoint(x: x, y: y))

                for step in 1..<positionSampleCount {
                    var bouncedThisStep = false
                    for _ in 0..<substeps {
                        vy -= gravity * dt
                        x += vx * dt
                        y += vy * dt
                        vx *= (1.0 - 0.14 * dt)
                        if y <= radius {
                            y = radius
                            if vy < -70 {
                                vy = -vy * restitution
                                bouncedThisStep = true
                            } else {
                                vy = 0
                            }
                        }
                    }
                    if bouncedThisStep {
                        let frac = Double(step) / Double(positionSampleCount - 1)
                        if bounceFractions.last.map({ frac - $0 > 0.06 }) ?? true {
                            bounceFractions.append(frac)
                        }
                    }
                    positions.append(CGPoint(x: x, y: y))
                }

                balls.append(BouncyBallParticle(
                    radius: radius,
                    color: palette[(i + side * 3) % palette.count],
                    delay: delay,
                    duration: duration,
                    positions: positions,
                    bounceFractions: bounceFractions,
                    angularVelocity: -dir * Double.random(in: 5.5...11.5, using: &rng),
                    fadeStartFraction: Double.random(in: 0.78...0.86, using: &rng)
                ))
            }
        }

        return BouncyBallsScene(balls: balls)
    }
}

// MARK: - Sakura Petals

public struct SakuraPetalParticle: Equatable {
    public let size: CGSize
    public let color: ConfettiColor
    public let delay: Double
    public let duration: Double
    public let positions: [CGPoint]
    public let initialAngles: (x: Double, y: Double, z: Double)
    public let angularVelocity: (x: Double, y: Double, z: Double)
    public let fadeStartFraction: Double

    public static func == (lhs: SakuraPetalParticle, rhs: SakuraPetalParticle) -> Bool {
        lhs.size == rhs.size
            && lhs.color == rhs.color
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
    }
}

public struct SakuraPetalsScene: Equatable {
    public let petals: [SakuraPetalParticle]

    public var isEmpty: Bool { petals.isEmpty }
    public var totalDuration: Double {
        petals.map { $0.delay + $0.duration }.max() ?? 0
    }
}

public enum SakuraPetalsSpec {
    public static let petalCount = 76
    public static let positionSampleCount = 16

    public static let palette: [ConfettiColor] = [
        ConfettiColor(red: 0.99, green: 0.78, blue: 0.87), // soft blush
        ConfettiColor(red: 0.98, green: 0.66, blue: 0.80), // sakura pink
        ConfettiColor(red: 0.96, green: 0.54, blue: 0.72), // warm rose petal
        ConfettiColor(red: 1.00, green: 0.91, blue: 0.95), // pale blossom white
        ConfettiColor(red: 0.99, green: 0.70, blue: 0.78), // peach sakura
    ]

    public static func makeScene<G: RandomNumberGenerator>(
        in boundsSize: CGSize,
        using rng: inout G
    ) -> SakuraPetalsScene {
        guard validBounds(boundsSize) else { return SakuraPetalsScene(petals: []) }
        let width = Double(boundsSize.width)
        let height = Double(boundsSize.height)

        var petals: [SakuraPetalParticle] = []
        petals.reserveCapacity(petalCount)

        for i in 0..<petalCount {
            let pw = Double.random(in: 12...19, using: &rng)
            let ph = pw * Double.random(in: 1.25...1.45, using: &rng)

            let startX: Double
            let startY: Double
            if i % 3 == 0 {
                // Blow in from upper-left edge.
                startX = -Double.random(in: 12...48, using: &rng)
                startY = height * Double.random(in: 0.42...1.04, using: &rng)
            } else {
                // Blow in from top edge.
                startX = width * Double.random(in: -0.06...0.88, using: &rng)
                startY = height + Double.random(in: 10...54, using: &rng)
            }

            let windX = width * Double.random(in: 0.28...0.62, using: &rng)
            let fallY = height * Double.random(in: 0.62...1.06, using: &rng)
            let gustAmpX = Double.random(in: 18...46, using: &rng)
            let gustAmpY = Double.random(in: 14...34, using: &rng)
            let gustFreq = Double.random(in: 2.0...3.8, using: &rng)
            let gustPhase = Double.random(in: 0...(2 * .pi), using: &rng)
            let delay = Double.random(in: 0.0...0.95, using: &rng)
            let duration = Double.random(in: 2.20...2.75, using: &rng)

            var positions: [CGPoint] = []
            positions.reserveCapacity(positionSampleCount)
            let lastStep = Double(positionSampleCount - 1)
            for step in 0..<positionSampleCount {
                let u = Double(step) / lastStep
                let x = startX + windX * u + gustAmpX * sin(gustFreq * u * .pi + gustPhase)
                let y = startY - fallY * u + gustAmpY * cos(gustFreq * u * .pi * 0.85 + gustPhase)
                positions.append(CGPoint(x: x, y: y))
            }

            petals.append(SakuraPetalParticle(
                size: CGSize(width: pw, height: ph),
                color: palette[i % palette.count],
                delay: delay,
                duration: duration,
                positions: positions,
                initialAngles: (
                    x: Double.random(in: 0...(2 * .pi), using: &rng),
                    y: Double.random(in: 0...(2 * .pi), using: &rng),
                    z: Double.random(in: 0...(2 * .pi), using: &rng)
                ),
                angularVelocity: (
                    x: Double.random(in: 2.2...5.4, using: &rng) * (Bool.random(using: &rng) ? 1 : -1),
                    y: Double.random(in: 2.0...5.0, using: &rng) * (Bool.random(using: &rng) ? 1 : -1),
                    z: Double.random(in: 1.4...3.6, using: &rng)
                ),
                fadeStartFraction: Double.random(in: 0.72...0.84, using: &rng)
            ))
        }

        return SakuraPetalsScene(petals: petals)
    }
}

// MARK: - Unified Scene Entry Point

public enum CelebrationScene: Equatable {
    case confetti([ConfettiParticle])
    case fireworks(FireworksScene)
    case meteorShower(MeteorShowerScene)
    case bubbles(BubblesScene)
    case balloons(BalloonsScene)
    case starlightRain(StarlightRainScene)
    case aurora(AuroraScene)
    case pulseRings(PulseRingsScene)
    case streamers(StreamersScene)
    case bouncyBalls(BouncyBallsScene)
    case sakuraPetals(SakuraPetalsScene)

    public var effect: CelebrationEffect {
        switch self {
        case .confetti: return .confetti
        case .fireworks: return .fireworks
        case .meteorShower: return .meteorShower
        case .bubbles: return .bubbles
        case .balloons: return .balloons
        case .starlightRain: return .starlightRain
        case .aurora: return .aurora
        case .pulseRings: return .pulseRings
        case .streamers: return .streamers
        case .bouncyBalls: return .bouncyBalls
        case .sakuraPetals: return .sakuraPetals
        }
    }

    public var isEmpty: Bool {
        switch self {
        case .confetti(let p): return p.isEmpty
        case .fireworks(let s): return s.isEmpty
        case .meteorShower(let s): return s.isEmpty
        case .bubbles(let s): return s.isEmpty
        case .balloons(let s): return s.isEmpty
        case .starlightRain(let s): return s.isEmpty
        case .aurora(let s): return s.isEmpty
        case .pulseRings(let s): return s.isEmpty
        case .streamers(let s): return s.isEmpty
        case .bouncyBalls(let s): return s.isEmpty
        case .sakuraPetals(let s): return s.isEmpty
        }
    }

    public var totalDuration: Double {
        switch self {
        case .confetti(let p): return ConfettiBurstSpec.totalDuration(of: p)
        case .fireworks(let s): return s.totalDuration
        case .meteorShower(let s): return s.totalDuration
        case .bubbles(let s): return s.totalDuration
        case .balloons(let s): return s.totalDuration
        case .starlightRain(let s): return s.totalDuration
        case .aurora(let s): return s.totalDuration
        case .pulseRings(let s): return s.totalDuration
        case .streamers(let s): return s.totalDuration
        case .bouncyBalls(let s): return s.totalDuration
        case .sakuraPetals(let s): return s.totalDuration
        }
    }

    public static func make(
        effect: CelebrationEffect,
        in boundsSize: CGSize,
        origin: CGPoint? = nil
    ) -> CelebrationScene {
        var rng = SystemRandomNumberGenerator()
        return make(effect: effect, in: boundsSize, origin: origin, using: &rng)
    }

    public static func make<G: RandomNumberGenerator>(
        effect: CelebrationEffect,
        in boundsSize: CGSize,
        origin: CGPoint? = nil,
        using rng: inout G
    ) -> CelebrationScene {
        switch effect {
        case .confetti:
            return .confetti(ConfettiBurstSpec.makeParticles(in: boundsSize, using: &rng))
        case .fireworks:
            return .fireworks(FireworksSpec.makeScene(in: boundsSize, using: &rng))
        case .meteorShower:
            return .meteorShower(MeteorShowerSpec.makeScene(in: boundsSize, using: &rng))
        case .bubbles:
            return .bubbles(BubblesSpec.makeScene(in: boundsSize, using: &rng))
        case .balloons:
            return .balloons(BalloonsSpec.makeScene(in: boundsSize, using: &rng))
        case .starlightRain:
            return .starlightRain(StarlightRainSpec.makeScene(in: boundsSize, using: &rng))
        case .aurora:
            return .aurora(AuroraSpec.makeScene(in: boundsSize, using: &rng))
        case .pulseRings:
            return .pulseRings(PulseRingsSpec.makeScene(in: boundsSize, origin: origin, using: &rng))
        case .streamers:
            return .streamers(StreamersSpec.makeScene(in: boundsSize, using: &rng))
        case .bouncyBalls:
            return .bouncyBalls(BouncyBallsSpec.makeScene(in: boundsSize, using: &rng))
        case .sakuraPetals:
            return .sakuraPetals(SakuraPetalsSpec.makeScene(in: boundsSize, using: &rng))
        }
    }
}

private func validBounds(_ size: CGSize) -> Bool {
    size.width.isFinite && size.height.isFinite && size.width >= 32 && size.height >= 32
}
