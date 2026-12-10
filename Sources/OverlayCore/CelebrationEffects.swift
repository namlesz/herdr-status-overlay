import CoreGraphics
import Foundation

/// All available full-screen completion celebration effects.
public enum CelebrationEffect: String, Codable, CaseIterable, Equatable, Hashable {
    case confetti
    case fireworks
    case bubbles
    case aurora
    case cyberpunkGlitch
    case bouncyBalls
    case sakuraPetals
    case embers
    case sunlitDust
    case autumnLeaves
    case pixelMotes

    public var title: String {
        switch self {
        case .confetti: return "Confetti"
        case .fireworks: return "Fireworks"
        case .bubbles: return "Bubbles"
        case .aurora: return "Aurora"
        case .cyberpunkGlitch: return "Cyberpunk glitch"
        case .bouncyBalls: return "Bouncy balls"
        case .sakuraPetals: return "Sakura petals"
        case .embers: return "Warm embers"
        case .sunlitDust: return "Sunlit dust"
        case .autumnLeaves: return "Autumn leaves"
        case .pixelMotes: return "Pixel motes"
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
    /// Continuously unwrapped heading angles in radians (no ±2π wrap discontinuity).
    public let angles: [Double]
    /// Normalized speed-driven stretch factors along the spark trajectory.
    public let speedScales: [Double]
    public let twinklePhase: Double
}

public struct FireworkShell: Equatable {
    public let launchStart: CGPoint
    public let launchControl: CGPoint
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
    public static let sparkSampleCount = 20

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
            let midX = (launchStart.x + cx) * 0.5 + Double.random(in: -28...28, using: &rng)
            let midY = cy * Double.random(in: 0.45...0.62, using: &rng)
            let launchControl = CGPoint(x: midX, y: midY)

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
                var speedScales: [Double] = []
                positions.reserveCapacity(sparkSampleCount)
                angles.reserveCapacity(sparkSampleCount)
                speedScales.reserveCapacity(sparkSampleCount)

                let lastStep = Double(sparkSampleCount - 1)
                let maxSpeed = max(1.0, speed)
                var unwrappedAngle: Double?

                for step in 0..<sparkSampleCount {
                    let t = duration * (Double(step) / lastStep)
                    let decay = (1.0 - exp(-drag * t)) / drag
                    let x = cx + vx0 * decay
                    let y = cy + vy0 * decay - 0.5 * gravity * t * t * 0.65
                    let vx = vx0 * exp(-drag * t)
                    let vy = vy0 * exp(-drag * t) - gravity * t * 0.65
                    positions.append(CGPoint(x: x, y: y))

                    // Continuously unwrap atan2 so sparks crossing ±π never spin 360° backwards.
                    let rawAngle = atan2(vy, vx)
                    if let prev = unwrappedAngle {
                        let diff = atan2(sin(rawAngle - prev), cos(rawAngle - prev))
                        let next = prev + diff
                        unwrappedAngle = next
                        angles.append(next)
                    } else {
                        unwrappedAngle = rawAngle
                        angles.append(rawAngle)
                    }

                    let currentSpeed = hypot(vx, vy)
                    let normalized = min(1.0, currentSpeed / maxSpeed)
                    let stretch = step == 0 ? 0.45 : (0.36 + 0.94 * normalized)
                    speedScales.append(stretch)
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
                    length: isOuter ? Double.random(in: 12...19, using: &rng) : Double.random(in: 8...14, using: &rng),
                    thickness: isOuter ? Double.random(in: 2.5...3.6, using: &rng) : Double.random(in: 2.1...3.1, using: &rng),
                    delay: delay,
                    duration: duration,
                    positions: positions,
                    angles: angles,
                    speedScales: speedScales,
                    twinklePhase: Double.random(in: 0...(2 * .pi), using: &rng)
                ))
            }

            shells.append(FireworkShell(
                launchStart: launchStart,
                launchControl: launchControl,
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

// MARK: - Soap Bubbles

public struct BubbleParticle: Equatable {
    public let diameter: Double
    public let color: ConfettiColor
    public let accentColor: ConfettiColor
    public let delay: Double
    public let duration: Double
    public let positions: [CGPoint]
    public let popFraction: Double
    public let wobbleCycles: Double
    public let wobblePhase: Double
    public let popRotation: Double
}

public struct BubblesScene: Equatable {
    public let bubbles: [BubbleParticle]

    public var isEmpty: Bool { bubbles.isEmpty }
    public var totalDuration: Double {
        bubbles.map { $0.delay + $0.duration + 0.26 }.max() ?? 0
    }
}

public enum BubblesSpec {
    public static let bubbleCount = 46
    public static let positionSampleCount = 22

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
            let diameter = Double.random(in: 22...56, using: &rng)
            let laneCenter = (Double(i) + 0.5) / Double(bubbleCount)
            let x0 = max(diameter, min(width - diameter, width * (laneCenter + Double.random(in: -0.04...0.04, using: &rng))))
            let y0 = -diameter * Double.random(in: 0.6...1.4, using: &rng)
            let rise = height * Double.random(in: 0.62...0.98, using: &rng)
            let swayAmp = Double.random(in: 16...42, using: &rng)
            let swayFreq = Double.random(in: 2.0...4.0, using: &rng)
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

            let primary = palette[i % palette.count]
            let accent = palette[(i + 2) % palette.count]
            bubbles.append(BubbleParticle(
                diameter: diameter,
                color: primary,
                accentColor: accent,
                delay: delay,
                duration: duration,
                positions: positions,
                popFraction: 0.94,
                wobbleCycles: Double.random(in: 2.0...3.8, using: &rng),
                wobblePhase: Double.random(in: 0...(2 * .pi), using: &rng),
                popRotation: Double.random(in: 0...(2 * .pi), using: &rng)
            ))
        }

        return BubblesScene(bubbles: bubbles)
    }
}

// MARK: - Aurora

public struct AuroraCurtain: Equatable {
    public let size: CGSize
    public let startPosition: CGPoint
    public let midPosition: CGPoint
    public let endPosition: CGPoint
    public let tilt: Double
    public let topColor: ConfettiColor
    public let bottomColor: ConfettiColor
    public let peakOpacity: Double
    public let shimmerPhase: Double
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
    public let curtains: [AuroraCurtain]
    public let motes: [AuroraMote]

    public var isEmpty: Bool { curtains.isEmpty }
    public var totalDuration: Double {
        let c = curtains.map { $0.delay + $0.duration }.max() ?? 0
        let m = motes.map { $0.delay + $0.duration }.max() ?? 0
        return max(c, m)
    }
}

public enum AuroraSpec {
    public static let curtainCount = 20
    public static let moteCount = 46

    public static func makeScene<G: RandomNumberGenerator>(
        in boundsSize: CGSize,
        using rng: inout G
    ) -> AuroraScene {
        guard validBounds(boundsSize) else { return AuroraScene(curtains: [], motes: []) }
        let width = Double(boundsSize.width)
        let height = Double(boundsSize.height)

        let curtainPalettes: [(bottom: ConfettiColor, top: ConfettiColor)] = [
            (ConfettiColor(red: 0.16, green: 0.90, blue: 0.66), ConfettiColor(red: 0.22, green: 0.72, blue: 0.98)),
            (ConfettiColor(red: 0.20, green: 0.86, blue: 0.82), ConfettiColor(red: 0.48, green: 0.46, blue: 0.98)),
            (ConfettiColor(red: 0.28, green: 0.92, blue: 0.74), ConfettiColor(red: 0.76, green: 0.44, blue: 0.96)),
            (ConfettiColor(red: 0.24, green: 0.80, blue: 1.00), ConfettiColor(red: 0.94, green: 0.50, blue: 0.78)),
        ]

        let sweepRight = Bool.random(using: &rng)
        let dir = sweepRight ? 1.0 : -1.0
        let ridgePhase = Double.random(in: 0...(2 * .pi), using: &rng)

        // Vertical luminous curtain rays arranged along a gentle undulating upper-sky ridge.
        var curtains: [AuroraCurtain] = []
        curtains.reserveCapacity(curtainCount)
        for i in 0..<curtainCount {
            let u = (Double(i) + 0.5) / Double(curtainCount)
            let baseX = width * (0.04 + u * 0.92) + Double.random(in: -width * 0.015...width * 0.015, using: &rng)
            let ridgeWave = sin(u * .pi * 2.1 + ridgePhase) * height * 0.055
            let baseY = height * (0.84 + 0.04 * cos(u * .pi)) + ridgeWave
            let cw = width * Double.random(in: 0.075...0.145, using: &rng)
            let ch = height * Double.random(in: 0.28...0.44, using: &rng)
            let shiftX = dir * width * Double.random(in: 0.04...0.09, using: &rng)
            let shiftY = Double.random(in: 12...26, using: &rng) * (i % 2 == 0 ? 1.0 : -1.0)
            let pair = curtainPalettes[(i / 3) % curtainPalettes.count]
            let edgeTaper = sin(u * .pi)
            let peakOpacity = (0.20 + 0.24 * edgeTaper) * Double.random(in: 0.85...1.12, using: &rng)

            curtains.append(AuroraCurtain(
                size: CGSize(width: cw, height: ch),
                startPosition: CGPoint(x: baseX - shiftX, y: baseY),
                midPosition: CGPoint(x: baseX, y: baseY + shiftY),
                endPosition: CGPoint(x: baseX + shiftX, y: baseY - shiftY * 0.45),
                tilt: dir * Double.random(in: 0.04...0.15, using: &rng) + Double.random(in: -0.04...0.04, using: &rng),
                topColor: pair.top,
                bottomColor: pair.bottom,
                peakOpacity: min(0.52, peakOpacity),
                shimmerPhase: u * .pi * 2.4 + Double.random(in: 0...0.8, using: &rng),
                delay: (sweepRight ? u : (1.0 - u)) * 0.36 + Double.random(in: 0.0...0.08, using: &rng),
                duration: Double.random(in: 2.55...2.95, using: &rng)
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
            let sy = height * Double.random(in: 0.58...0.94, using: &rng)
            motes.append(AuroraMote(
                start: CGPoint(x: sx, y: sy),
                end: CGPoint(x: sx + dir * Double.random(in: 22...68, using: &rng),
                             y: sy + Double.random(in: 14...48, using: &rng)),
                size: Double.random(in: 3.0...6.5, using: &rng),
                color: moteColors[i % moteColors.count],
                delay: Double.random(in: 0.08...0.85, using: &rng),
                duration: Double.random(in: 1.65...2.35, using: &rng)
            ))
        }

        return AuroraScene(curtains: curtains, motes: motes)
    }
}

// MARK: - Cyberpunk Glitch

public struct CyberpunkSlice: Equatable {
    public let rect: CGRect
    public let chromaticOffset: Double
    public let primaryColor: ConfettiColor
    public let secondaryColor: ConfettiColor
    public let jitterOffsets: [Double]
    public let opacitySteps: [Double]
    public let delay: Double
    public let duration: Double
}

public struct CyberpunkBlock: Equatable {
    public let rect: CGRect
    public let color: ConfettiColor
    public let filled: Bool
    public let jitterOffsets: [Double]
    public let opacitySteps: [Double]
    public let delay: Double
    public let duration: Double
}

public struct CyberpunkScanWave: Equatable {
    public let startY: Double
    public let endY: Double
    public let thickness: Double
    public let color: ConfettiColor
    public let peakOpacity: Double
    public let delay: Double
    public let duration: Double
}

public struct CyberpunkGlitchScene: Equatable {
    public let boundsSize: CGSize
    public let screenFlickerSteps: [Double]
    public let flickerDuration: Double
    public let slices: [CyberpunkSlice]
    public let blocks: [CyberpunkBlock]
    public let scanWaves: [CyberpunkScanWave]

    public var isEmpty: Bool { slices.isEmpty }
    public var totalDuration: Double {
        let s = slices.map { $0.delay + $0.duration }.max() ?? 0
        let b = blocks.map { $0.delay + $0.duration }.max() ?? 0
        let w = scanWaves.map { $0.delay + $0.duration }.max() ?? 0
        return max(flickerDuration, max(s, max(b, w)))
    }
}

public enum CyberpunkGlitchSpec {
    public static let sliceCount = 20
    public static let blockCount = 22
    public static let scanWaveCount = 2

    public static let cyan = ConfettiColor(red: 0.00, green: 0.94, blue: 1.00)
    public static let magenta = ConfettiColor(red: 1.00, green: 0.06, blue: 0.42)
    public static let yellow = ConfettiColor(red: 0.99, green: 0.93, blue: 0.04)
    public static let violet = ConfettiColor(red: 0.68, green: 0.18, blue: 1.00)
    public static let white = ConfettiColor(red: 0.95, green: 0.99, blue: 1.00)

    public static let palette: [ConfettiColor] = [cyan, magenta, yellow, violet, white]

    public static func makeScene<G: RandomNumberGenerator>(
        in boundsSize: CGSize,
        using rng: inout G
    ) -> CyberpunkGlitchScene {
        guard validBounds(boundsSize) else {
            return CyberpunkGlitchScene(
                boundsSize: boundsSize,
                screenFlickerSteps: [],
                flickerDuration: 0,
                slices: [],
                blocks: [],
                scanWaves: []
            )
        }

        let width = Double(boundsSize.width)
        let height = Double(boundsSize.height)
        // Snappier, tighter Relic signal confirmation pulse.
        let flickerDuration = Double.random(in: 1.84...2.02, using: &rng)

        var flickerSteps: [Double] = [0.0]
        let stepCount = 22
        for i in 1..<(stepCount - 1) {
            let u = Double(i) / Double(stepCount - 1)
            let surgeEnvelope: Double
            if u < 0.22 {
                surgeEnvelope = 0.85
            } else if u < 0.38 {
                surgeEnvelope = 0.18
            } else if u < 0.70 {
                surgeEnvelope = 1.00
            } else {
                surgeEnvelope = 0.28
            }
            let level = (i % 3 == 0 ? Double.random(in: 0.02...0.07, using: &rng) : Double.random(in: 0.10...0.20, using: &rng)) * surgeEnvelope
            flickerSteps.append(level)
        }
        flickerSteps.append(0.0)

        var slices: [CyberpunkSlice] = []
        slices.reserveCapacity(sliceCount)
        for i in 0..<sliceCount {
            let sliceHeight = max(1.5, height * Double.random(in: 0.002...0.015, using: &rng))
            let sliceWidth = width * Double.random(in: 0.28...0.92, using: &rng)
            let x = Double.random(in: -width * 0.04...(width - sliceWidth * 0.72), using: &rng)
            let y = Double.random(in: 0...(max(1.0, height - sliceHeight)), using: &rng)
            let primary = i % 2 == 0 ? cyan : magenta
            let secondary = i % 3 == 0 ? yellow : (primary == cyan ? magenta : cyan)
            let jitterCount = 10
            var jitters: [Double] = []
            var opacities: [Double] = []
            jitters.reserveCapacity(jitterCount)
            opacities.reserveCapacity(jitterCount)
            for s in 0..<jitterCount {
                if s == 0 || s == jitterCount - 1 {
                    jitters.append(0.0)
                    opacities.append(0.0)
                } else {
                    jitters.append(Double.random(in: -36...36, using: &rng))
                    let on = Bool.random(using: &rng) || s == 2 || s == 5
                    opacities.append(on ? Double.random(in: 0.42...0.82, using: &rng) : 0.0)
                }
            }
            let delay = Double.random(in: 0.0...0.62, using: &rng)
            let duration = Double.random(in: 0.72...1.22, using: &rng)

            slices.append(CyberpunkSlice(
                rect: CGRect(x: x, y: y, width: sliceWidth, height: sliceHeight),
                chromaticOffset: Double.random(in: 4.5...13.0, using: &rng),
                primaryColor: primary,
                secondaryColor: secondary,
                jitterOffsets: jitters,
                opacitySteps: opacities,
                delay: delay,
                duration: duration
            ))
        }

        var blocks: [CyberpunkBlock] = []
        blocks.reserveCapacity(blockCount)
        for i in 0..<blockCount {
            let bw = max(8.0, width * Double.random(in: 0.018...0.095, using: &rng))
            let bh = max(3.5, height * Double.random(in: 0.006...0.038, using: &rng))
            let bx = Double.random(in: 0...(max(1.0, width - bw)), using: &rng)
            let by = Double.random(in: 0...(max(1.0, height - bh)), using: &rng)
            let steps = 9
            var jitters: [Double] = []
            var opacities: [Double] = []
            jitters.reserveCapacity(steps)
            opacities.reserveCapacity(steps)
            for s in 0..<steps {
                if s == 0 || s == steps - 1 {
                    jitters.append(0.0)
                    opacities.append(0.0)
                } else {
                    jitters.append(Double.random(in: -22...22, using: &rng))
                    let on = (s % 2 == 1) || Bool.random(using: &rng)
                    opacities.append(on ? Double.random(in: 0.36...0.74, using: &rng) : 0.0)
                }
            }
            blocks.append(CyberpunkBlock(
                rect: CGRect(x: bx, y: by, width: bw, height: bh),
                color: palette[i % palette.count],
                filled: i % 3 == 0,
                jitterOffsets: jitters,
                opacitySteps: opacities,
                delay: Double.random(in: 0.04...0.82, using: &rng),
                duration: Double.random(in: 0.55...1.02, using: &rng)
            ))
        }

        let waveColors = [cyan, magenta]
        var scanWaves: [CyberpunkScanWave] = []
        scanWaves.reserveCapacity(scanWaveCount)
        for i in 0..<scanWaveCount {
            let goesDown = i % 2 == 0
            let thickness = max(10.0, height * Double.random(in: 0.032...0.072, using: &rng))
            scanWaves.append(CyberpunkScanWave(
                startY: goesDown ? height + thickness : -thickness,
                endY: goesDown ? -thickness : height + thickness,
                thickness: thickness,
                color: waveColors[i % waveColors.count],
                peakOpacity: Double.random(in: 0.18...0.28, using: &rng),
                delay: Double(i) * 0.52 + Double.random(in: 0.0...0.08, using: &rng),
                duration: Double.random(in: 0.54...0.74, using: &rng)
            ))
        }

        return CyberpunkGlitchScene(
            boundsSize: boundsSize,
            screenFlickerSteps: flickerSteps,
            flickerDuration: flickerDuration,
            slices: slices,
            blocks: blocks,
            scanWaves: scanWaves
        )
    }
}

// MARK: - Bouncy Balls (Herdr Mascot Tie-in)

public struct BouncyBallParticle: Equatable {
    public let radius: Double
    public let color: ConfettiColor
    public let delay: Double
    public let duration: Double
    public let positions: [CGPoint]
    /// Normalized [0, 1] timestamps matching `positions`, including exact floor impact moments.
    public let positionKeyTimes: [Double]
    public let bounceFractions: [Double]
    public let bounceXs: [Double]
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
                var keyTimes: [Double] = []
                var bounceFractions: [Double] = []
                var bounceXs: [Double] = []
                positions.reserveCapacity(positionSampleCount + 8)
                keyTimes.reserveCapacity(positionSampleCount + 8)

                let substeps = 6
                let totalSubsteps = (positionSampleCount - 1) * substeps
                let dt = duration / Double(totalSubsteps)
                positions.append(CGPoint(x: x, y: y))
                keyTimes.append(0.0)

                for sub in 1...totalSubsteps {
                    let prevX = x
                    let prevY = y
                    let prevVy = vy
                    vy -= gravity * dt
                    x += vx * dt
                    y += vy * dt
                    vx *= (1.0 - 0.14 * dt)

                    if y <= radius {
                        // Interpolate exact contact point inside the substep so floor bounces stay razor-sharp.
                        let dy = prevY - y
                        let alpha = dy > 1e-6 ? max(0.0, min(1.0, (prevY - radius) / dy)) : 1.0
                        let hitX = prevX + (x - prevX) * alpha
                        let hitFrac = (Double(sub - 1) + alpha) / Double(totalSubsteps)
                        y = radius
                        if prevVy < -70 || vy < -70 {
                            vy = -vy * restitution
                            if hitFrac < 1.0 {
                                let recordedFrac: Double
                                if hitFrac > (keyTimes.last ?? 0) + 1e-4 {
                                    positions.append(CGPoint(x: hitX, y: radius))
                                    keyTimes.append(hitFrac)
                                    recordedFrac = hitFrac
                                } else if let lastFrac = keyTimes.last, lastFrac > 0 {
                                    positions[positions.count - 1] = CGPoint(x: hitX, y: radius)
                                    recordedFrac = lastFrac
                                } else {
                                    recordedFrac = hitFrac
                                }
                                if bounceFractions.last.map({ recordedFrac - $0 > 0.055 }) ?? true {
                                    bounceFractions.append(recordedFrac)
                                    bounceXs.append(hitX)
                                }
                            }
                        } else {
                            vy = 0
                        }
                    }

                    if sub % substeps == 0 {
                        let frac = Double(sub) / Double(totalSubsteps)
                        if frac > (keyTimes.last ?? -1) + 1e-5 {
                            positions.append(CGPoint(x: x, y: y))
                            keyTimes.append(frac)
                        }
                    }
                }
                if keyTimes.last != 1.0 {
                    positions.append(CGPoint(x: x, y: y))
                    keyTimes.append(1.0)
                }

                balls.append(BouncyBallParticle(
                    radius: radius,
                    color: palette[(i + side * 3) % palette.count],
                    delay: delay,
                    duration: duration,
                    positions: positions,
                    positionKeyTimes: keyTimes,
                    bounceFractions: bounceFractions,
                    bounceXs: bounceXs,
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
    /// Depth tier (0.58...1.15) driving size, speed, and opacity parallax.
    public let depth: Double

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
            && lhs.depth == rhs.depth
    }
}

public struct SakuraPetalsScene: Equatable {
    public let petals: [SakuraPetalParticle]
    public let flowsRight: Bool

    public var isEmpty: Bool { petals.isEmpty }
    public var totalDuration: Double {
        petals.map { $0.delay + $0.duration }.max() ?? 0
    }
}

public enum SakuraPetalsSpec {
    public static let petalCount = 76
    public static let positionSampleCount = 24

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
        guard validBounds(boundsSize) else { return SakuraPetalsScene(petals: [], flowsRight: true) }
        let width = Double(boundsSize.width)
        let height = Double(boundsSize.height)
        let flowsRight = Bool.random(using: &rng)
        let dir = flowsRight ? 1.0 : -1.0

        var petals: [SakuraPetalParticle] = []
        petals.reserveCapacity(petalCount)

        for i in 0..<petalCount {
            // Three parallax depth tiers: distant soft petals, mid-ground, crisp foreground.
            let depth: Double
            switch i % 5 {
            case 0:
                depth = Double.random(in: 0.58...0.74, using: &rng)
            case 4:
                depth = Double.random(in: 1.02...1.18, using: &rng)
            default:
                depth = Double.random(in: 0.78...0.98, using: &rng)
            }
            let pw = Double.random(in: 12...18, using: &rng) * depth
            let ph = pw * Double.random(in: 1.25...1.45, using: &rng)

            let startX: Double
            let startY: Double
            if i % 3 == 0 {
                // Blow in from upwind side edge.
                let inset = Double.random(in: 12...48, using: &rng)
                startX = flowsRight ? -inset : (width + inset)
                startY = height * Double.random(in: 0.42...1.04, using: &rng)
            } else {
                // Blow in from top edge.
                startX = flowsRight
                    ? width * Double.random(in: -0.06...0.88, using: &rng)
                    : width * Double.random(in: 0.12...1.06, using: &rng)
                startY = height + Double.random(in: 10...54, using: &rng)
            }

            let speedScale = 0.74 + 0.34 * depth
            let windX = dir * width * Double.random(in: 0.28...0.58, using: &rng) * speedScale
            let fallY = height * Double.random(in: 0.60...1.00, using: &rng) * speedScale
            let gustAmpX = Double.random(in: 18...46, using: &rng) * depth
            let gustAmpY = Double.random(in: 14...32, using: &rng) * depth
            let gustFreq = Double.random(in: 2.0...3.8, using: &rng)
            let gustPhase = Double.random(in: 0...(2 * .pi), using: &rng)
            let delay = Double.random(in: 0.0...0.95, using: &rng)
            let duration = Double.random(in: 2.25...2.85, using: &rng)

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
                    x: Double.random(in: 2.2...5.2, using: &rng) * (Bool.random(using: &rng) ? 1 : -1),
                    y: Double.random(in: 2.0...4.8, using: &rng) * (Bool.random(using: &rng) ? 1 : -1),
                    z: Double.random(in: 1.4...3.5, using: &rng) * dir
                ),
                fadeStartFraction: Double.random(in: 0.72...0.84, using: &rng),
                depth: depth
            ))
        }

        return SakuraPetalsScene(petals: petals, flowsRight: flowsRight)
    }
}

// MARK: - Warm Embers

public struct EmberParticle: Equatable {
    public let size: Double
    public let coreColor: ConfettiColor
    public let glowColor: ConfettiColor
    public let delay: Double
    public let duration: Double
    public let positions: [CGPoint]
    public let flickerPhase: Double
    public let peakOpacity: Double
}

public struct EmbersScene: Equatable {
    public let embers: [EmberParticle]

    public var isEmpty: Bool { embers.isEmpty }
    public var totalDuration: Double {
        embers.map { $0.delay + $0.duration }.max() ?? 0
    }
}

public enum EmbersSpec {
    public static let emberCount = 64
    public static let positionSampleCount = 22

    public static let palette: [(core: ConfettiColor, glow: ConfettiColor)] = [
        (ConfettiColor(red: 1.00, green: 0.90, blue: 0.54), ConfettiColor(red: 0.98, green: 0.56, blue: 0.14)), // warm gold
        (ConfettiColor(red: 1.00, green: 0.76, blue: 0.34), ConfettiColor(red: 0.94, green: 0.40, blue: 0.10)), // amber coal
        (ConfettiColor(red: 0.98, green: 0.58, blue: 0.24), ConfettiColor(red: 0.84, green: 0.26, blue: 0.08)), // copper ember
        (ConfettiColor(red: 1.00, green: 0.94, blue: 0.74), ConfettiColor(red: 1.00, green: 0.68, blue: 0.22)), // bright hearth spark
    ]

    public static func makeScene<G: RandomNumberGenerator>(
        in boundsSize: CGSize,
        using rng: inout G
    ) -> EmbersScene {
        guard validBounds(boundsSize) else { return EmbersScene(embers: []) }
        let width = Double(boundsSize.width)
        let height = Double(boundsSize.height)
        let draftDir = Bool.random(using: &rng) ? 1.0 : -1.0

        var embers: [EmberParticle] = []
        embers.reserveCapacity(emberCount)

        for i in 0..<emberCount {
            let lane = (Double(i) + 0.5) / Double(emberCount)
            let x0 = width * max(0.02, min(0.98, lane + Double.random(in: -0.045...0.045, using: &rng)))
            let y0 = -Double.random(in: 4...22, using: &rng)
            let rise = height * Double.random(in: 0.42...0.92, using: &rng)
            let driftX = draftDir * width * Double.random(in: 0.03...0.14, using: &rng) + Double.random(in: -40...40, using: &rng)
            let swirlAmp1 = Double.random(in: 14...42, using: &rng)
            let swirlAmp2 = Double.random(in: 6...18, using: &rng)
            let freq1 = Double.random(in: 1.8...3.4, using: &rng)
            let freq2 = Double.random(in: 3.8...6.2, using: &rng)
            let phase1 = Double.random(in: 0...(2 * .pi), using: &rng)
            let phase2 = Double.random(in: 0...(2 * .pi), using: &rng)
            let delay = Double.random(in: 0.0...0.85, using: &rng)
            let duration = Double.random(in: 2.15...2.85, using: &rng)

            var positions: [CGPoint] = []
            positions.reserveCapacity(positionSampleCount)
            let lastStep = Double(positionSampleCount - 1)
            for step in 0..<positionSampleCount {
                let u = Double(step) / lastStep
                // Buoyant upward rise with gentle heat-convection swirl growing as embers ascend.
                let easedY = pow(u, 0.90)
                let swirlGrowth = 0.25 + 0.75 * u
                let x = x0 + driftX * u
                    + (swirlAmp1 * sin(freq1 * u * .pi + phase1) + swirlAmp2 * cos(freq2 * u * .pi + phase2)) * swirlGrowth
                let y = y0 + rise * easedY
                positions.append(CGPoint(x: x, y: y))
            }

            let pair = palette[i % palette.count]
            embers.append(EmberParticle(
                size: Double.random(in: 3.2...6.8, using: &rng),
                coreColor: pair.core,
                glowColor: pair.glow,
                delay: delay,
                duration: duration,
                positions: positions,
                flickerPhase: Double.random(in: 0...(2 * .pi), using: &rng),
                peakOpacity: Double.random(in: 0.76...0.96, using: &rng)
            ))
        }

        return EmbersScene(embers: embers)
    }
}

// MARK: - Sunlit Dust / Soft Bokeh

public struct SunlitMote: Equatable {
    public let size: Double
    public let isBokeh: Bool
    public let color: ConfettiColor
    public let delay: Double
    public let duration: Double
    public let positions: [CGPoint]
    public let shimmerPhase: Double
    public let peakOpacity: Double
}

public struct SunlitDustScene: Equatable {
    public let motes: [SunlitMote]
    public let flowsRight: Bool

    public var isEmpty: Bool { motes.isEmpty }
    public var totalDuration: Double {
        motes.map { $0.delay + $0.duration }.max() ?? 0
    }
}

public enum SunlitDustSpec {
    public static let speckCount = 52
    public static let bokehCount = 22
    public static let positionSampleCount = 20

    /// Rich golden-hour and optical-prism tones tuned to stay clearly legible on both pure white and dark desktops.
    public static let palette: [ConfettiColor] = [
        ConfettiColor(red: 0.94, green: 0.68, blue: 0.14), // honey gold
        ConfettiColor(red: 0.92, green: 0.52, blue: 0.12), // warm sunlit amber
        ConfettiColor(red: 0.82, green: 0.60, blue: 0.22), // antique champagne
        ConfettiColor(red: 0.26, green: 0.64, blue: 0.92), // optical prism azure
        ConfettiColor(red: 0.88, green: 0.46, blue: 0.50), // warm rose-gold flare
    ]

    public static func makeScene<G: RandomNumberGenerator>(
        in boundsSize: CGSize,
        using rng: inout G
    ) -> SunlitDustScene {
        guard validBounds(boundsSize) else { return SunlitDustScene(motes: [], flowsRight: true) }
        let width = Double(boundsSize.width)
        let height = Double(boundsSize.height)
        let flowsRight = Bool.random(using: &rng)
        let dir = flowsRight ? 1.0 : -1.0

        var motes: [SunlitMote] = []
        motes.reserveCapacity(speckCount + bokehCount)

        // 1. Soft out-of-focus bokeh discs (drawn behind fine specks).
        for i in 0..<bokehCount {
            let diameter = Double.random(in: 22...52, using: &rng)
            let sx = width * Double.random(in: 0.05...0.95, using: &rng)
            let sy = height * Double.random(in: 0.08...0.90, using: &rng)
            let dx = dir * width * Double.random(in: 0.06...0.16, using: &rng)
            let dy = height * Double.random(in: 0.04...0.14, using: &rng)
            let swayAmp = Double.random(in: 10...26, using: &rng)
            let swayPhase = Double.random(in: 0...(2 * .pi), using: &rng)
            let delay = Double.random(in: 0.0...0.75, using: &rng)
            let duration = Double.random(in: 2.40...2.95, using: &rng)

            var positions: [CGPoint] = []
            positions.reserveCapacity(positionSampleCount)
            let lastStep = Double(positionSampleCount - 1)
            for step in 0..<positionSampleCount {
                let u = Double(step) / lastStep
                let x = sx + dx * u + swayAmp * sin(u * .pi * 1.6 + swayPhase)
                let y = sy + dy * u + swayAmp * 0.45 * cos(u * .pi * 1.4 + swayPhase)
                positions.append(CGPoint(x: x, y: y))
            }

            motes.append(SunlitMote(
                size: diameter,
                isBokeh: true,
                color: palette[i % palette.count],
                delay: delay,
                duration: duration,
                positions: positions,
                shimmerPhase: Double.random(in: 0...(2 * .pi), using: &rng),
                peakOpacity: Double.random(in: 0.44...0.64, using: &rng)
            ))
        }

        // 2. Crisp luminous floating dust specks catching the sunbeam.
        for i in 0..<speckCount {
            let size = Double.random(in: 3.6...7.2, using: &rng)
            let sx = width * Double.random(in: 0.04...0.96, using: &rng)
            let sy = height * Double.random(in: 0.06...0.94, using: &rng)
            let dx = dir * width * Double.random(in: 0.08...0.22, using: &rng)
            let dy = height * Double.random(in: 0.03...0.18, using: &rng) * (i % 4 == 0 ? -0.45 : 1.0)
            let swayAmp = Double.random(in: 12...32, using: &rng)
            let swayFreq = Double.random(in: 1.5...2.8, using: &rng)
            let swayPhase = Double.random(in: 0...(2 * .pi), using: &rng)
            let delay = Double.random(in: 0.0...0.80, using: &rng)
            let duration = Double.random(in: 2.25...2.90, using: &rng)

            var positions: [CGPoint] = []
            positions.reserveCapacity(positionSampleCount)
            let lastStep = Double(positionSampleCount - 1)
            for step in 0..<positionSampleCount {
                let u = Double(step) / lastStep
                let x = sx + dx * u + swayAmp * sin(swayFreq * u * .pi + swayPhase)
                let y = sy + dy * u + swayAmp * 0.5 * cos(swayFreq * u * .pi * 0.9 + swayPhase)
                positions.append(CGPoint(x: x, y: y))
            }

            motes.append(SunlitMote(
                size: size,
                isBokeh: false,
                color: palette[(i + 1) % palette.count],
                delay: delay,
                duration: duration,
                positions: positions,
                shimmerPhase: Double.random(in: 0...(2 * .pi), using: &rng),
                peakOpacity: Double.random(in: 0.82...0.98, using: &rng)
            ))
        }

        return SunlitDustScene(motes: motes, flowsRight: flowsRight)
    }
}

// MARK: - Autumn Leaves

public struct AutumnLeafParticle: Equatable {
    public let size: CGSize
    public let color: ConfettiColor
    public let accentColor: ConfettiColor
    public let delay: Double
    public let duration: Double
    public let positions: [CGPoint]
    public let initialAngles: (x: Double, y: Double, z: Double)
    public let angularVelocity: (x: Double, y: Double, z: Double)
    public let fadeStartFraction: Double
    public let depth: Double

    public static func == (lhs: AutumnLeafParticle, rhs: AutumnLeafParticle) -> Bool {
        lhs.size == rhs.size
            && lhs.color == rhs.color
            && lhs.accentColor == rhs.accentColor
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
    }
}

public struct AutumnLeavesScene: Equatable {
    public let leaves: [AutumnLeafParticle]
    public let flowsRight: Bool

    public var isEmpty: Bool { leaves.isEmpty }
    public var totalDuration: Double {
        leaves.map { $0.delay + $0.duration }.max() ?? 0
    }
}

public enum AutumnLeavesSpec {
    public static let leafCount = 62
    public static let positionSampleCount = 24

    public static let palette: [(base: ConfettiColor, tip: ConfettiColor)] = [
        (ConfettiColor(red: 0.86, green: 0.44, blue: 0.14), ConfettiColor(red: 0.96, green: 0.68, blue: 0.24)), // burnt amber
        (ConfettiColor(red: 0.78, green: 0.28, blue: 0.16), ConfettiColor(red: 0.92, green: 0.48, blue: 0.20)), // rust maple
        (ConfettiColor(red: 0.88, green: 0.66, blue: 0.18), ConfettiColor(red: 0.98, green: 0.84, blue: 0.36)), // warm ochre gold
        (ConfettiColor(red: 0.64, green: 0.20, blue: 0.22), ConfettiColor(red: 0.84, green: 0.34, blue: 0.26)), // muted burgundy
        (ConfettiColor(red: 0.68, green: 0.56, blue: 0.22), ConfettiColor(red: 0.88, green: 0.72, blue: 0.28)), // warm olive-gold
    ]

    public static func makeScene<G: RandomNumberGenerator>(
        in boundsSize: CGSize,
        using rng: inout G
    ) -> AutumnLeavesScene {
        guard validBounds(boundsSize) else { return AutumnLeavesScene(leaves: [], flowsRight: true) }
        let width = Double(boundsSize.width)
        let height = Double(boundsSize.height)
        let flowsRight = Bool.random(using: &rng)
        let dir = flowsRight ? 1.0 : -1.0

        var leaves: [AutumnLeafParticle] = []
        leaves.reserveCapacity(leafCount)

        for i in 0..<leafCount {
            let depth: Double
            switch i % 5 {
            case 0:
                depth = Double.random(in: 0.62...0.78, using: &rng)
            case 4:
                depth = Double.random(in: 1.04...1.20, using: &rng)
            default:
                depth = Double.random(in: 0.82...1.00, using: &rng)
            }

            let lw = Double.random(in: 14...21, using: &rng) * depth
            let lh = lw * Double.random(in: 1.45...1.75, using: &rng)

            let startX: Double
            let startY: Double
            if i % 4 == 0 {
                let inset = Double.random(in: 16...52, using: &rng)
                startX = flowsRight ? -inset : (width + inset)
                startY = height * Double.random(in: 0.48...1.04, using: &rng)
            } else {
                startX = flowsRight
                    ? width * Double.random(in: -0.05...0.90, using: &rng)
                    : width * Double.random(in: 0.10...1.05, using: &rng)
                startY = height + Double.random(in: 14...60, using: &rng)
            }

            let speedScale = 0.76 + 0.30 * depth
            let windX = dir * width * Double.random(in: 0.22...0.50, using: &rng) * speedScale
            let fallY = height * Double.random(in: 0.62...1.04, using: &rng) * speedScale
            // Aerodynamic leaf pendulum flutter: wide horizontal glide paired with buoyant lift dips.
            let swayAmpX = Double.random(in: 28...64, using: &rng) * depth
            let liftAmpY = Double.random(in: 12...26, using: &rng) * depth
            let flutterFreq = Double.random(in: 1.8...3.2, using: &rng)
            let flutterPhase = Double.random(in: 0...(2 * .pi), using: &rng)
            let delay = Double.random(in: 0.0...0.90, using: &rng)
            let duration = Double.random(in: 2.25...2.95, using: &rng)

            var positions: [CGPoint] = []
            positions.reserveCapacity(positionSampleCount)
            let lastStep = Double(positionSampleCount - 1)
            for step in 0..<positionSampleCount {
                let u = Double(step) / lastStep
                let x = startX + windX * u + swayAmpX * sin(flutterFreq * u * .pi + flutterPhase)
                let y = startY - fallY * u + liftAmpY * cos(flutterFreq * u * 2.0 * .pi + flutterPhase)
                positions.append(CGPoint(x: x, y: y))
            }

            let pair = palette[i % palette.count]
            leaves.append(AutumnLeafParticle(
                size: CGSize(width: lw, height: lh),
                color: pair.base,
                accentColor: pair.tip,
                delay: delay,
                duration: duration,
                positions: positions,
                initialAngles: (
                    x: Double.random(in: 0...(2 * .pi), using: &rng),
                    y: Double.random(in: 0...(2 * .pi), using: &rng),
                    z: Double.random(in: 0...(2 * .pi), using: &rng)
                ),
                angularVelocity: (
                    x: Double.random(in: 1.8...4.4, using: &rng) * (Bool.random(using: &rng) ? 1 : -1),
                    y: Double.random(in: 1.6...4.0, using: &rng) * (Bool.random(using: &rng) ? 1 : -1),
                    z: Double.random(in: 1.0...2.8, using: &rng) * dir
                ),
                fadeStartFraction: Double.random(in: 0.72...0.84, using: &rng),
                depth: depth
            ))
        }

        return AutumnLeavesScene(leaves: leaves, flowsRight: flowsRight)
    }
}

// MARK: - Pixel Motes (Subtle Developer / Mascot Signal)

public enum PixelMoteGlyph: CaseIterable, Equatable {
    case square
    case plus
    case dot
}

public struct PixelMoteParticle: Equatable {
    public let glyph: PixelMoteGlyph
    public let size: Double
    public let color: ConfettiColor
    public let delay: Double
    public let duration: Double
    public let positions: [CGPoint]
    public let blinkPhase: Double
    public let peakOpacity: Double
}

public struct PixelMotesScene: Equatable {
    public let motes: [PixelMoteParticle]
    public let anchor: CGPoint

    public var isEmpty: Bool { motes.isEmpty }
    public var totalDuration: Double {
        motes.map { $0.delay + $0.duration }.max() ?? 0
    }
}

public enum PixelMotesSpec {
    public static let moteCount = 56
    public static let positionSampleCount = 18

    /// Muted overlay status palette: emerald `.done`, mascot sky blue, warm gold, crisp ivory/slate.
    public static let palette: [ConfettiColor] = [
        ConfettiColor(red: 0.22, green: 0.85, blue: 0.62), // emerald mint (.done)
        ConfettiColor(red: 0.26, green: 0.76, blue: 0.98), // mascot sky blue
        ConfettiColor(red: 0.96, green: 0.82, blue: 0.34), // subtle warm gold
        ConfettiColor(red: 0.86, green: 0.93, blue: 1.00), // crisp terminal ice
        ConfettiColor(red: 0.62, green: 0.70, blue: 0.98), // calm periwinkle
    ]

    public static func makeScene<G: RandomNumberGenerator>(
        in boundsSize: CGSize,
        origin: CGPoint? = nil,
        using rng: inout G
    ) -> PixelMotesScene {
        guard validBounds(boundsSize) else { return PixelMotesScene(motes: [], anchor: .zero) }
        let width = Double(boundsSize.width)
        let height = Double(boundsSize.height)
        let scale = min(width, height)

        let anchor: CGPoint
        if let origin, origin.x.isFinite, origin.y.isFinite {
            anchor = CGPoint(
                x: max(24.0, min(width - 24.0, Double(origin.x))),
                y: max(24.0, min(height - 24.0, Double(origin.y)))
            )
        } else {
            anchor = CGPoint(x: width * 0.5, y: height * 0.45)
        }

        // Bias halo inward if mascot sits near a display edge so motes stay cleanly visible.
        let inwardX: Double
        if Double(anchor.x) < width * 0.22 {
            inwardX = 1.0
        } else if Double(anchor.x) > width * 0.78 {
            inwardX = -1.0
        } else {
            inwardX = 0.0
        }
        let inwardY: Double = Double(anchor.y) > height * 0.76 ? -1.0 : 1.0

        let localCount = Int(Double(moteCount) * 0.70)
        var motes: [PixelMoteParticle] = []
        motes.reserveCapacity(moteCount)

        for i in 0..<moteCount {
            let isLocal = i < localCount
            let glyphRoll = i % 5
            let glyph: PixelMoteGlyph
            let size: Double
            if glyphRoll == 0 {
                glyph = .plus
                size = Double.random(in: 7.0...10.5, using: &rng)
            } else if glyphRoll == 1 || glyphRoll == 2 {
                glyph = .square
                size = Double.random(in: 4.5...7.5, using: &rng)
            } else {
                glyph = .dot
                size = Double.random(in: 3.5...5.8, using: &rng)
            }

            let startX: Double
            let startY: Double
            let driftX: Double
            let driftY: Double

            if isLocal {
                let angle = Double.random(in: 0...(2 * .pi), using: &rng)
                let startRadius = Double.random(in: 14...max(48, scale * 0.11), using: &rng)
                startX = Double(anchor.x) + cos(angle) * startRadius + inwardX * Double.random(in: 0...28, using: &rng)
                startY = Double(anchor.y) + sin(angle) * startRadius * 0.75
                let spread = Double.random(in: 45...max(130, scale * 0.26), using: &rng)
                driftX = cos(angle) * spread * 0.72 + inwardX * Double.random(in: 24...88, using: &rng)
                driftY = inwardY * Double.random(in: 55...max(140, height * 0.24), using: &rng)
                    + sin(angle) * spread * 0.25
            } else {
                // Quiet ambient motes distributed across the workspace so completion registers even in peripheral vision.
                startX = width * Double.random(in: 0.06...0.94, using: &rng)
                startY = height * Double.random(in: 0.12...0.84, using: &rng)
                driftX = Double.random(in: -32...32, using: &rng)
                driftY = Double.random(in: 42...max(110, height * 0.18), using: &rng)
            }

            let swayAmp = Double.random(in: 4...14, using: &rng)
            let swayPhase = Double.random(in: 0...(2 * .pi), using: &rng)
            let delay = isLocal
                ? Double.random(in: 0.0...0.42, using: &rng)
                : Double.random(in: 0.08...0.58, using: &rng)
            let duration = Double.random(in: 1.75...2.35, using: &rng)

            var positions: [CGPoint] = []
            positions.reserveCapacity(positionSampleCount)
            let lastStep = Double(positionSampleCount - 1)
            for step in 0..<positionSampleCount {
                let u = Double(step) / lastStep
                let eased = 1.0 - pow(1.0 - u, 1.55)
                let x = startX + driftX * eased + swayAmp * sin(u * .pi * 2.0 + swayPhase) * u
                let y = startY + driftY * eased
                positions.append(CGPoint(x: x, y: y))
            }

            motes.append(PixelMoteParticle(
                glyph: glyph,
                size: size,
                color: palette[i % palette.count],
                delay: delay,
                duration: duration,
                positions: positions,
                blinkPhase: Double.random(in: 0...(2 * .pi), using: &rng),
                peakOpacity: isLocal
                    ? Double.random(in: 0.74...0.96, using: &rng)
                    : Double.random(in: 0.45...0.72, using: &rng)
            ))
        }

        return PixelMotesScene(motes: motes, anchor: anchor)
    }
}

// MARK: - Unified Scene Entry Point

public enum CelebrationScene: Equatable {
    case confetti([ConfettiParticle])
    case fireworks(FireworksScene)
    case bubbles(BubblesScene)
    case aurora(AuroraScene)
    case cyberpunkGlitch(CyberpunkGlitchScene)
    case bouncyBalls(BouncyBallsScene)
    case sakuraPetals(SakuraPetalsScene)
    case embers(EmbersScene)
    case sunlitDust(SunlitDustScene)
    case autumnLeaves(AutumnLeavesScene)
    case pixelMotes(PixelMotesScene)

    public var effect: CelebrationEffect {
        switch self {
        case .confetti: return .confetti
        case .fireworks: return .fireworks
        case .bubbles: return .bubbles
        case .aurora: return .aurora
        case .cyberpunkGlitch: return .cyberpunkGlitch
        case .bouncyBalls: return .bouncyBalls
        case .sakuraPetals: return .sakuraPetals
        case .embers: return .embers
        case .sunlitDust: return .sunlitDust
        case .autumnLeaves: return .autumnLeaves
        case .pixelMotes: return .pixelMotes
        }
    }

    public var isEmpty: Bool {
        switch self {
        case .confetti(let p): return p.isEmpty
        case .fireworks(let s): return s.isEmpty
        case .bubbles(let s): return s.isEmpty
        case .aurora(let s): return s.isEmpty
        case .cyberpunkGlitch(let s): return s.isEmpty
        case .bouncyBalls(let s): return s.isEmpty
        case .sakuraPetals(let s): return s.isEmpty
        case .embers(let s): return s.isEmpty
        case .sunlitDust(let s): return s.isEmpty
        case .autumnLeaves(let s): return s.isEmpty
        case .pixelMotes(let s): return s.isEmpty
        }
    }

    public var totalDuration: Double {
        switch self {
        case .confetti(let p): return ConfettiBurstSpec.totalDuration(of: p)
        case .fireworks(let s): return s.totalDuration
        case .bubbles(let s): return s.totalDuration
        case .aurora(let s): return s.totalDuration
        case .cyberpunkGlitch(let s): return s.totalDuration
        case .bouncyBalls(let s): return s.totalDuration
        case .sakuraPetals(let s): return s.totalDuration
        case .embers(let s): return s.totalDuration
        case .sunlitDust(let s): return s.totalDuration
        case .autumnLeaves(let s): return s.totalDuration
        case .pixelMotes(let s): return s.totalDuration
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
        case .bubbles:
            return .bubbles(BubblesSpec.makeScene(in: boundsSize, using: &rng))
        case .aurora:
            return .aurora(AuroraSpec.makeScene(in: boundsSize, using: &rng))
        case .cyberpunkGlitch:
            return .cyberpunkGlitch(CyberpunkGlitchSpec.makeScene(in: boundsSize, using: &rng))
        case .bouncyBalls:
            return .bouncyBalls(BouncyBallsSpec.makeScene(in: boundsSize, using: &rng))
        case .sakuraPetals:
            return .sakuraPetals(SakuraPetalsSpec.makeScene(in: boundsSize, using: &rng))
        case .embers:
            return .embers(EmbersSpec.makeScene(in: boundsSize, using: &rng))
        case .sunlitDust:
            return .sunlitDust(SunlitDustSpec.makeScene(in: boundsSize, using: &rng))
        case .autumnLeaves:
            return .autumnLeaves(AutumnLeavesSpec.makeScene(in: boundsSize, using: &rng))
        case .pixelMotes:
            return .pixelMotes(PixelMotesSpec.makeScene(in: boundsSize, origin: origin, using: &rng))
        }
    }
}

private func validBounds(_ size: CGSize) -> Bool {
    size.width.isFinite && size.height.isFinite && size.width >= 32 && size.height >= 32
}
