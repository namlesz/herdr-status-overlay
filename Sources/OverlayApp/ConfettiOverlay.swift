import AppKit
import OverlayCore
import QuartzCore

/// Dedicated click-through full-screen panel that plays GPU-composited CoreAnimation celebration effects.
final class ConfettiOverlay {
    private static let transformSampleCount = 28

    private let panel: NSPanel
    private let stageLayer = CALayer()
    private var cleanupTimer: Timer?

    init() {
        panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.setAccessibilityElement(false)

        let host = NSView(frame: .zero)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        host.layer?.masksToBounds = true
        host.setAccessibilityElement(false)

        var perspective = CATransform3DIdentity
        perspective.m34 = -1.0 / 900.0
        stageLayer.sublayerTransform = perspective
        stageLayer.masksToBounds = true
        host.layer?.addSublayer(stageLayer)

        panel.contentView = host
    }

    deinit {
        dismiss()
    }

    /// Resolves the currently focused screen, falling back to cursor screen, provided fallback, or first display.
    static func focusedScreen(fallback: NSScreen?) -> NSScreen? {
        NSScreen.main
            ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? fallback
            ?? NSScreen.screens.first
    }

    /// Convenience entry point that launches a classic confetti burst on `screen`.
    func fire(on screen: NSScreen?) {
        fire(effect: .confetti, on: screen, origin: nil)
    }

    /// Launches a full-screen celebration `effect` on `screen` (never steals focus or intercepts input).
    func fire(effect: CelebrationEffect, on screen: NSScreen?, origin: CGPoint? = nil) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let target = screen ?? Self.focusedScreen(fallback: nil) else { return }

        dismiss()

        let frame = target.frame
        let scene = CelebrationScene.make(effect: effect, in: frame.size, origin: origin)
        guard !scene.isEmpty else { return }

        panel.setFrame(frame, display: false)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let localBounds = CGRect(origin: .zero, size: frame.size)
        panel.contentView?.frame = localBounds
        stageLayer.frame = localBounds
        CATransaction.commit()

        let now = CACurrentMediaTime()
        for layer in buildLayers(for: scene, baseTime: now) {
            stageLayer.addSublayer(layer)
        }

        panel.orderFrontRegardless()

        let total = scene.totalDuration + 0.18
        let timer = Timer(timeInterval: total, repeats: false) { [weak self] _ in
            self?.dismiss()
        }
        cleanupTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func dismiss() {
        cleanupTimer?.invalidate()
        cleanupTimer = nil
        stageLayer.sublayers?.forEach { $0.removeAllAnimations(); $0.removeFromSuperlayer() }
        if panel.isVisible {
            panel.orderOut(nil)
        }
    }

    /// Builds GPU-composited CoreAnimation layers for `scene` (exposed internally for headless verification).
    func buildLayers(for scene: CelebrationScene, baseTime: CFTimeInterval) -> [CALayer] {
        switch scene {
        case .confetti(let particles):
            return particles.map { makeConfettiLayer(for: $0, baseTime: baseTime) }
        case .fireworks(let fireworks):
            return makeFireworksLayers(for: fireworks, baseTime: baseTime)
        case .bubbles(let bubbles):
            return makeBubblesLayers(for: bubbles, baseTime: baseTime)
        case .aurora(let aurora):
            return makeAuroraLayers(for: aurora, baseTime: baseTime)
        case .cyberpunkGlitch(let glitch):
            return makeCyberpunkGlitchLayers(for: glitch, baseTime: baseTime)
        case .bouncyBalls(let balls):
            return makeBouncyBallsLayers(for: balls, baseTime: baseTime)
        case .sakuraPetals(let petals):
            return makeSakuraPetalsLayers(for: petals, baseTime: baseTime)
        case .embers(let embers):
            return makeEmbersLayers(for: embers, baseTime: baseTime)
        case .sunlitDust(let dust):
            return makeSunlitDustLayers(for: dust, baseTime: baseTime)
        case .autumnLeaves(let leaves):
            return makeAutumnLeavesLayers(for: leaves, baseTime: baseTime)
        case .pixelMotes(let motes):
            return makePixelMotesLayers(for: motes, baseTime: baseTime)
        }
    }

    // MARK: - 1. Confetti

    private func makeConfettiLayer(for particle: ConfettiParticle, baseTime: CFTimeInterval) -> CALayer {
        let layer = CALayer()
        layer.bounds = CGRect(origin: .zero, size: particle.size)
        layer.position = particle.positions.first ?? .zero
        layer.backgroundColor = cgColor(particle.color)
        layer.borderWidth = 0.5
        layer.borderColor = cgColor(darker(particle.color, by: 0.22), alpha: 0.45)
        switch particle.shape {
        case .ribbon:
            layer.cornerRadius = 1.5
        case .square:
            layer.cornerRadius = 1.0
        case .circle:
            layer.cornerRadius = min(particle.size.width, particle.size.height) / 2
        }
        layer.opacity = 0

        let positionAnimation = CAKeyframeAnimation(keyPath: "position")
        positionAnimation.values = particle.positions.map { NSValue(point: $0) }
        positionAnimation.calculationMode = .cubic

        let transformAnimation = CAKeyframeAnimation(keyPath: "transform")
        transformAnimation.values = make3DTumbleKeyframes(
            duration: particle.duration,
            initialAngles: particle.initialAngles,
            angularVelocity: particle.angularVelocity
        )
        transformAnimation.calculationMode = .linear

        let peakOpacity = min(1.0, 0.72 + 0.28 * particle.depth)
        let opacityAnimation = CAKeyframeAnimation(keyPath: "opacity")
        opacityAnimation.values = [0.0, peakOpacity, peakOpacity, 0.0]
        opacityAnimation.keyTimes = [0.0, 0.04, NSNumber(value: particle.fadeStartFraction), 1.0]

        var animations: [CAAnimation] = [positionAnimation, transformAnimation, opacityAnimation]

        // Subtle specular glint as foil pieces catch the light during 3D paper tumble.
        if particle.isFoil {
            let base = cgColor(particle.color)
            let glint = cgColor(lighter(particle.color, by: 0.68))
            let shade = cgColor(darker(particle.color, by: 0.16))
            let shimmer = CAKeyframeAnimation(keyPath: "backgroundColor")
            shimmer.values = [base, glint, shade, base, glint, base]
            shimmer.keyTimes = [0.0, 0.18, 0.36, 0.56, 0.76, 1.0]
            animations.append(shimmer)
        }

        let group = makeGroup(animations,
                              duration: particle.duration,
                              beginTime: baseTime + particle.delay)
        layer.add(group, forKey: "confettiBurst")
        return layer
    }

    // MARK: - 2. Fireworks

    private func makeFireworksLayers(for scene: FireworksScene, baseTime: CFTimeInterval) -> [CALayer] {
        var layers: [CALayer] = []
        for shell in scene.shells {
            // Gently curved rising launch trail.
            let trail = CAShapeLayer()
            let path = CGMutablePath()
            path.move(to: shell.launchStart)
            path.addQuadCurve(to: shell.burstCenter, control: shell.launchControl)
            trail.path = path
            trail.fillColor = nil
            trail.strokeColor = cgColor(lighter(shell.color, by: 0.45), alpha: 0.95)
            trail.lineWidth = 2.4
            trail.lineCap = .round
            trail.shadowColor = cgColor(shell.color)
            trail.shadowRadius = 5
            trail.shadowOpacity = 0.85
            trail.shadowOffset = .zero
            trail.strokeStart = 0
            trail.strokeEnd = 0
            trail.opacity = 0

            let strokeEnd = CABasicAnimation(keyPath: "strokeEnd")
            strokeEnd.fromValue = 0.0
            strokeEnd.toValue = 1.0
            strokeEnd.timingFunction = CAMediaTimingFunction(name: .easeOut)

            let strokeStart = CAKeyframeAnimation(keyPath: "strokeStart")
            strokeStart.values = [0.0, 0.15, 1.0]
            strokeStart.keyTimes = [0.0, 0.45, 1.0]

            let trailOpacity = CAKeyframeAnimation(keyPath: "opacity")
            trailOpacity.values = [0.0, 1.0, 0.9, 0.0]
            trailOpacity.keyTimes = [0.0, 0.08, 0.82, 1.0]

            trail.add(makeGroup([strokeEnd, strokeStart, trailOpacity],
                                duration: shell.launchDuration,
                                beginTime: baseTime + shell.launchDelay),
                      forKey: "rocketTrail")
            layers.append(trail)

            // Central burst flash.
            let flashSize = shell.flashRadius * 2
            let flash = CAGradientLayer()
            flash.type = .radial
            flash.bounds = CGRect(x: 0, y: 0, width: flashSize, height: flashSize)
            flash.position = shell.burstCenter
            flash.startPoint = CGPoint(x: 0.5, y: 0.5)
            flash.endPoint = CGPoint(x: 1.0, y: 1.0)
            flash.colors = [
                NSColor.white.withAlphaComponent(0.95).cgColor,
                cgColor(shell.color, alpha: 0.62),
                cgColor(shell.color, alpha: 0.0),
            ]
            flash.locations = [0.0, 0.42, 1.0]
            flash.opacity = 0

            let flashScale = CAKeyframeAnimation(keyPath: "transform.scale")
            flashScale.values = [0.15, 1.15, 1.45]
            flashScale.keyTimes = [0.0, 0.35, 1.0]
            let flashOpacity = CAKeyframeAnimation(keyPath: "opacity")
            flashOpacity.values = [0.0, 0.95, 0.0]
            flashOpacity.keyTimes = [0.0, 0.18, 1.0]
            flash.add(makeGroup([flashScale, flashOpacity],
                                duration: 0.34,
                                beginTime: baseTime + shell.launchDelay + shell.launchDuration),
                      forKey: "coreFlash")
            layers.append(flash)

            // Radial sparks with unwrapped heading angles, velocity stretch, and out-of-sync twinkle.
            for spark in shell.sparks {
                let piece = CALayer()
                piece.bounds = CGRect(x: 0, y: 0, width: spark.length, height: spark.thickness)
                piece.cornerRadius = spark.thickness / 2
                piece.position = spark.positions.first ?? shell.burstCenter
                piece.backgroundColor = cgColor(spark.color)
                piece.shadowColor = cgColor(spark.color)
                piece.shadowRadius = 4
                piece.shadowOpacity = 0.82
                piece.shadowOffset = .zero
                piece.opacity = 0

                let pos = CAKeyframeAnimation(keyPath: "position")
                pos.values = spark.positions.map { NSValue(point: $0) }
                pos.calculationMode = .cubic

                let rot = CAKeyframeAnimation(keyPath: "transform.rotation.z")
                rot.values = spark.angles
                rot.calculationMode = .linear

                let scaleX = CAKeyframeAnimation(keyPath: "transform.scale.x")
                scaleX.values = spark.speedScales
                scaleX.calculationMode = .linear

                // Cooling color shift: incandescent white-hot flash right after burst -> spark hue.
                let colorShift = CAKeyframeAnimation(keyPath: "backgroundColor")
                colorShift.values = [
                    NSColor.white.cgColor,
                    cgColor(lighter(spark.color, by: 0.45)),
                    cgColor(spark.color),
                    cgColor(spark.color),
                ]
                colorShift.keyTimes = [0.0, 0.12, 0.28, 1.0]

                // Per-spark staggered crackle/twinkle driven by `spark.twinklePhase`.
                let twinkleSamples = 11
                var opacities: [Double] = []
                opacities.reserveCapacity(twinkleSamples)
                for step in 0..<twinkleSamples {
                    let u = Double(step) / Double(twinkleSamples - 1)
                    if step == 0 || step == twinkleSamples - 1 {
                        opacities.append(0.0)
                    } else if u < 0.48 {
                        opacities.append(1.0)
                    } else {
                        let tail = (u - 0.48) / 0.52
                        let envelope = max(0.0, 1.0 - tail)
                        let pulse = 0.65 + 0.35 * sin(tail * 4.5 * .pi + spark.twinklePhase)
                        opacities.append(min(1.0, envelope * (0.45 + 0.75 * pulse)))
                    }
                }
                let opacity = CAKeyframeAnimation(keyPath: "opacity")
                opacity.values = opacities
                opacity.keyTimes = evenKeyTimes(count: twinkleSamples)

                piece.add(makeGroup([pos, rot, scaleX, colorShift, opacity],
                                    duration: spark.duration,
                                    beginTime: baseTime + spark.delay),
                          forKey: "fireworkSpark")
                layers.append(piece)
            }
        }
        return layers
    }

    // MARK: - 3. Soap Bubbles

    private func makeBubblesLayers(for scene: BubblesScene, baseTime: CFTimeInterval) -> [CALayer] {
        var layers: [CALayer] = []

        for bubble in scene.bubbles {
            let d = CGFloat(bubble.diameter)
            let layer = CALayer()
            layer.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            layer.cornerRadius = d / 2
            layer.masksToBounds = true
            layer.position = bubble.positions.first ?? .zero
            layer.borderWidth = max(1.4, d * 0.045)
            layer.borderColor = cgColor(darker(bubble.color, by: 0.12), alpha: 0.72)
            layer.opacity = 0

            // Translucent iridescent soap-film gradient (clear center, dual-hue sheen at rim).
            let film = CAGradientLayer()
            film.frame = layer.bounds
            film.startPoint = CGPoint(x: 0.12, y: 0.88)
            film.endPoint = CGPoint(x: 0.88, y: 0.12)
            film.colors = [
                cgColor(lighter(bubble.color, by: 0.30), alpha: 0.34),
                cgColor(bubble.color, alpha: 0.08),
                cgColor(bubble.accentColor, alpha: 0.30),
            ]
            film.locations = [0.0, 0.50, 1.0]
            layer.addSublayer(film)

            // Crisp inner rim highlight so bubbles remain legible on light and dark wallpapers.
            let rim = CAShapeLayer()
            rim.frame = layer.bounds
            rim.path = CGPath(ellipseIn: layer.bounds.insetBy(dx: 1.5, dy: 1.5), transform: nil)
            rim.fillColor = nil
            rim.strokeColor = NSColor.white.withAlphaComponent(0.55).cgColor
            rim.lineWidth = 1.0
            layer.addSublayer(rim)

            // Upper-left glossy specular arc.
            let gloss = CAShapeLayer()
            let glossPath = CGMutablePath()
            glossPath.addArc(center: CGPoint(x: d / 2, y: d / 2),
                             radius: d * 0.34,
                             startAngle: .pi * 0.58,
                             endAngle: .pi * 0.92,
                             clockwise: false)
            gloss.path = glossPath
            gloss.fillColor = nil
            gloss.strokeColor = NSColor.white.withAlphaComponent(0.86).cgColor
            gloss.lineWidth = max(1.6, d * 0.065)
            gloss.lineCap = .round
            layer.addSublayer(gloss)

            // Secondary bottom-right iridescent glint dot.
            let glint = CALayer()
            let glintSize = max(3.0, d * 0.12)
            glint.bounds = CGRect(x: 0, y: 0, width: glintSize, height: glintSize)
            glint.cornerRadius = glintSize / 2
            glint.position = CGPoint(x: d * 0.70, y: d * 0.28)
            glint.backgroundColor = NSColor.white.withAlphaComponent(0.62).cgColor
            layer.addSublayer(glint)

            let pos = CAKeyframeAnimation(keyPath: "position")
            pos.values = bubble.positions.map { NSValue(point: $0) }
            pos.calculationMode = .cubic

            // Per-bubble organic jelly wobble driven by `bubble.wobbleCycles` and `bubble.wobblePhase`.
            let wobbleSamples = 14
            var wobbleTimes: [NSNumber] = []
            var scaleXs: [Double] = []
            var scaleYs: [Double] = []
            wobbleTimes.reserveCapacity(wobbleSamples)
            scaleXs.reserveCapacity(wobbleSamples)
            scaleYs.reserveCapacity(wobbleSamples)
            for step in 0..<wobbleSamples {
                if step == wobbleSamples - 1 {
                    wobbleTimes.append(1.0)
                    scaleXs.append(1.24)
                    scaleYs.append(1.24)
                } else {
                    let frac = (Double(step) / Double(wobbleSamples - 2)) * bubble.popFraction
                    let grow = min(1.0, 0.76 + frac * 1.8)
                    let wobble = 0.048 * sin(frac * bubble.wobbleCycles * 2.0 * .pi + bubble.wobblePhase)
                    wobbleTimes.append(NSNumber(value: frac))
                    scaleXs.append(grow * (1.0 + wobble))
                    scaleYs.append(grow * (1.0 - wobble))
                }
            }

            let scaleX = CAKeyframeAnimation(keyPath: "transform.scale.x")
            scaleX.values = scaleXs
            scaleX.keyTimes = wobbleTimes

            let scaleY = CAKeyframeAnimation(keyPath: "transform.scale.y")
            scaleY.values = scaleYs
            scaleY.keyTimes = wobbleTimes

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, 0.92, 0.92, 0.98, 0.0]
            opacity.keyTimes = [0.0, 0.08, NSNumber(value: bubble.popFraction - 0.03), NSNumber(value: bubble.popFraction), 1.0]

            layer.add(makeGroup([pos, scaleX, scaleY, opacity],
                                duration: bubble.duration,
                                beginTime: baseTime + bubble.delay),
                      forKey: "bubbleRise")
            layers.append(layer)

            // Crisp rotated pop ring + radial micro-droplet burst right as the bubble reaches its final pop point.
            if let popPoint = bubble.positions.last {
                let popBegin = baseTime + bubble.delay + bubble.duration

                let ring = CAShapeLayer()
                let ringDiameter = d * 1.32
                ring.bounds = CGRect(x: 0, y: 0, width: ringDiameter, height: ringDiameter)
                ring.position = popPoint
                ring.path = CGPath(ellipseIn: ring.bounds.insetBy(dx: 2, dy: 2), transform: nil)
                ring.fillColor = nil
                ring.strokeColor = cgColor(lighter(bubble.color, by: 0.36), alpha: 0.86)
                ring.lineWidth = 1.6
                ring.lineDashPattern = [NSNumber(value: Double(d * 0.18)), NSNumber(value: Double(d * 0.18))]
                ring.transform = CATransform3DMakeRotation(CGFloat(bubble.popRotation), 0, 0, 1)
                ring.opacity = 0

                let popScale = CABasicAnimation(keyPath: "transform.scale")
                popScale.fromValue = 0.92
                popScale.toValue = 1.38
                popScale.timingFunction = CAMediaTimingFunction(name: .easeOut)

                let popOpacity = CAKeyframeAnimation(keyPath: "opacity")
                popOpacity.values = [0.0, 0.80, 0.0]
                popOpacity.keyTimes = [0.0, 0.25, 1.0]

                ring.add(makeGroup([popScale, popOpacity], duration: 0.22, beginTime: popBegin),
                         forKey: "bubblePop")
                layers.append(ring)

                let dropletCount = 5
                for dropIndex in 0..<dropletCount {
                    let angle = bubble.popRotation + (Double(dropIndex) / Double(dropletCount)) * (2.0 * .pi)
                    let startR = Double(d) * 0.48
                    let endR = Double(d) * 0.88
                    let dropSize = max(2.2, d * 0.075)
                    let drop = CALayer()
                    drop.bounds = CGRect(x: 0, y: 0, width: dropSize, height: dropSize)
                    drop.cornerRadius = dropSize / 2
                    let startPt = CGPoint(x: popPoint.x + cos(angle) * startR, y: popPoint.y + sin(angle) * startR)
                    let endPt = CGPoint(x: popPoint.x + cos(angle) * endR, y: popPoint.y + sin(angle) * endR - 4.0)
                    drop.position = startPt
                    drop.backgroundColor = cgColor(lighter(bubble.accentColor, by: 0.45), alpha: 0.90)
                    drop.opacity = 0

                    let dropPos = CABasicAnimation(keyPath: "position")
                    dropPos.fromValue = NSValue(point: startPt)
                    dropPos.toValue = NSValue(point: endPt)
                    dropPos.timingFunction = CAMediaTimingFunction(name: .easeOut)

                    let dropScale = CABasicAnimation(keyPath: "transform.scale")
                    dropScale.fromValue = 1.0
                    dropScale.toValue = 0.25

                    let dropOpacity = CAKeyframeAnimation(keyPath: "opacity")
                    dropOpacity.values = [0.0, 0.90, 0.0]
                    dropOpacity.keyTimes = [0.0, 0.20, 1.0]

                    drop.add(makeGroup([dropPos, dropScale, dropOpacity], duration: 0.24, beginTime: popBegin),
                             forKey: "bubbleDroplet")
                    layers.append(drop)
                }
            }
        }

        return layers
    }

    // MARK: - 4. Aurora

    private func makeAuroraLayers(for scene: AuroraScene, baseTime: CFTimeInterval) -> [CALayer] {
        var layers: [CALayer] = []

        // Vertical shimmering aurora curtains with feathered horizontal edges (no hard box seams).
        for curtain in scene.curtains {
            let ray = CAGradientLayer()
            ray.bounds = CGRect(origin: .zero, size: curtain.size)
            ray.position = curtain.startPosition
            ray.startPoint = CGPoint(x: 0.5, y: 0.0)
            ray.endPoint = CGPoint(x: 0.5, y: 1.0)
            ray.colors = [
                cgColor(curtain.bottomColor, alpha: 0.0),
                cgColor(curtain.bottomColor, alpha: 0.92),
                cgColor(curtain.topColor, alpha: 0.56),
                cgColor(curtain.topColor, alpha: 0.14),
                cgColor(curtain.topColor, alpha: 0.0),
            ]
            ray.locations = [0.0, 0.22, 0.54, 0.84, 1.0]
            ray.transform = CATransform3DMakeRotation(CGFloat(curtain.tilt), 0, 0, 1)
            ray.opacity = 0

            let softMask = CAGradientLayer()
            softMask.frame = ray.bounds
            softMask.startPoint = CGPoint(x: 0.0, y: 0.5)
            softMask.endPoint = CGPoint(x: 1.0, y: 0.5)
            softMask.colors = [
                NSColor.clear.cgColor,
                NSColor.white.withAlphaComponent(0.75).cgColor,
                NSColor.white.cgColor,
                NSColor.white.withAlphaComponent(0.75).cgColor,
                NSColor.clear.cgColor,
            ]
            softMask.locations = [0.0, 0.26, 0.50, 0.74, 1.0]
            ray.mask = softMask

            let pos = CAKeyframeAnimation(keyPath: "position")
            pos.values = [
                NSValue(point: curtain.startPosition),
                NSValue(point: curtain.midPosition),
                NSValue(point: curtain.endPosition),
            ]
            pos.keyTimes = [0.0, 0.5, 1.0]
            pos.calculationMode = .cubic

            let scaleY = CAKeyframeAnimation(keyPath: "transform.scale.y")
            scaleY.values = [0.84, 1.14, 0.92, 1.10, 0.82]
            scaleY.keyTimes = [0.0, 0.28, 0.56, 0.80, 1.0]

            let shimmerSamples = 9
            var opacities: [Double] = []
            opacities.reserveCapacity(shimmerSamples)
            for step in 0..<shimmerSamples {
                let u = Double(step) / Double(shimmerSamples - 1)
                let env = sin(u * .pi)
                let wave = 0.78 + 0.22 * sin(u * 3.0 * .pi + curtain.shimmerPhase)
                opacities.append(curtain.peakOpacity * env * wave)
            }
            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = opacities
            opacity.keyTimes = evenKeyTimes(count: shimmerSamples)

            ray.add(makeGroup([pos, scaleY, opacity], duration: curtain.duration, beginTime: baseTime + curtain.delay),
                    forKey: "auroraCurtain")
            layers.append(ray)
        }

        for mote in scene.motes {
            let dot = CAShapeLayer()
            let s = CGFloat(mote.size)
            dot.bounds = CGRect(x: 0, y: 0, width: s * 2, height: s * 2)
            dot.position = mote.start
            dot.path = starPath(points: 4, outerRadius: s, innerRatio: 0.30)
            dot.fillColor = cgColor(mote.color)
            dot.shadowColor = cgColor(mote.color)
            dot.shadowRadius = 4
            dot.shadowOpacity = 0.85
            dot.shadowOffset = .zero
            dot.opacity = 0

            let pos = CABasicAnimation(keyPath: "position")
            pos.fromValue = NSValue(point: mote.start)
            pos.toValue = NSValue(point: mote.end)
            pos.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, 0.90, 0.36, 0.84, 0.0]
            opacity.keyTimes = [0.0, 0.20, 0.50, 0.76, 1.0]

            dot.add(makeGroup([pos, opacity], duration: mote.duration, beginTime: baseTime + mote.delay),
                    forKey: "auroraMote")
            layers.append(dot)
        }

        return layers
    }

    // MARK: - 5. Cyberpunk Glitch

    private func makeCyberpunkGlitchLayers(for scene: CyberpunkGlitchScene, baseTime: CFTimeInterval) -> [CALayer] {
        var layers: [CALayer] = []
        let fullRect = CGRect(origin: .zero, size: scene.boundsSize)

        // 1. Subtle edge-only chromatic vignette pulse (keeps center workspace clean).
        let vignette = CAGradientLayer()
        vignette.type = .radial
        vignette.frame = fullRect
        vignette.startPoint = CGPoint(x: 0.5, y: 0.5)
        vignette.endPoint = CGPoint(x: 1.0, y: 1.0)
        vignette.colors = [
            cgColor(CyberpunkGlitchSpec.cyan, alpha: 0.0),
            cgColor(CyberpunkGlitchSpec.cyan, alpha: 0.08),
            cgColor(CyberpunkGlitchSpec.magenta, alpha: 0.44),
        ]
        vignette.locations = [0.0, 0.64, 1.0]
        vignette.opacity = 0

        let vignetteFlicker = CAKeyframeAnimation(keyPath: "opacity")
        vignetteFlicker.values = scene.screenFlickerSteps
        vignetteFlicker.keyTimes = discreteKeyTimes(count: scene.screenFlickerSteps.count)
        vignetteFlicker.calculationMode = .discrete
        vignette.add(makeGroup([vignetteFlicker], duration: scene.flickerDuration, beginTime: baseTime),
                     forKey: "cyberpunkVignette")
        layers.append(vignette)

        // 2. Light CRT horizontal scanline grid.
        let scanlines = CAShapeLayer()
        scanlines.frame = fullRect
        let scanPath = CGMutablePath()
        let lineSpacing: CGFloat = 6.0
        var yPos: CGFloat = 0
        while yPos <= scene.boundsSize.height {
            scanPath.move(to: CGPoint(x: 0, y: yPos))
            scanPath.addLine(to: CGPoint(x: scene.boundsSize.width, y: yPos))
            yPos += lineSpacing
        }
        scanlines.path = scanPath
        scanlines.fillColor = nil
        scanlines.strokeColor = NSColor(srgbRed: 0.02, green: 0.34, blue: 0.42, alpha: 0.24).cgColor
        scanlines.lineWidth = 1.0
        scanlines.opacity = 0

        let scanOpacity = CAKeyframeAnimation(keyPath: "opacity")
        scanOpacity.values = scene.screenFlickerSteps.map { min(0.60, $0 * 2.1) }
        scanOpacity.keyTimes = discreteKeyTimes(count: scene.screenFlickerSteps.count)
        scanOpacity.calculationMode = .discrete
        scanlines.add(makeGroup([scanOpacity], duration: scene.flickerDuration, beginTime: baseTime),
                      forKey: "cyberpunkScanlines")
        layers.append(scanlines)

        // 3. Sweeping V-sync neon interference scan waves.
        for wave in scene.scanWaves {
            let band = CAGradientLayer()
            band.bounds = CGRect(x: 0, y: 0, width: scene.boundsSize.width, height: wave.thickness)
            band.position = CGPoint(x: scene.boundsSize.width * 0.5, y: wave.startY)
            band.startPoint = CGPoint(x: 0.5, y: 0.0)
            band.endPoint = CGPoint(x: 0.5, y: 1.0)
            band.colors = [
                cgColor(wave.color, alpha: 0.0),
                cgColor(wave.color, alpha: 0.62),
                NSColor.white.withAlphaComponent(0.82).cgColor,
                cgColor(wave.color, alpha: 0.62),
                cgColor(wave.color, alpha: 0.0),
            ]
            band.locations = [0.0, 0.36, 0.50, 0.64, 1.0]
            band.opacity = 0

            let sweep = CABasicAnimation(keyPath: "position.y")
            sweep.fromValue = wave.startY
            sweep.toValue = wave.endY
            sweep.timingFunction = CAMediaTimingFunction(name: .linear)

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, wave.peakOpacity, wave.peakOpacity * 0.4, wave.peakOpacity, 0.0]
            opacity.keyTimes = [0.0, 0.14, 0.48, 0.78, 1.0]

            band.add(makeGroup([sweep, opacity], duration: wave.duration, beginTime: baseTime + wave.delay),
                     forKey: "cyberpunkScanWave")
            layers.append(band)
        }

        // 4. Cyber-optic HUD corner brackets with chromatic aberration.
        let margin = min(scene.boundsSize.width, scene.boundsSize.height) * 0.045
        let armLen = max(16.0, min(50.0, min(scene.boundsSize.width, scene.boundsSize.height) * 0.052))
        let corners: [(CGPoint, CGFloat, CGFloat)] = [
            (CGPoint(x: margin, y: scene.boundsSize.height - margin), 1, -1),
            (CGPoint(x: scene.boundsSize.width - margin, y: scene.boundsSize.height - margin), -1, -1),
            (CGPoint(x: margin, y: margin), 1, 1),
            (CGPoint(x: scene.boundsSize.width - margin, y: margin), -1, 1),
        ]
        for (index, corner) in corners.enumerated() {
            let (pt, sx, sy) = corner
            let container = CALayer()
            container.frame = fullRect
            container.opacity = 0

            let bracketPath = CGMutablePath()
            bracketPath.move(to: CGPoint(x: pt.x + sx * armLen, y: pt.y))
            bracketPath.addLine(to: pt)
            bracketPath.addLine(to: CGPoint(x: pt.x, y: pt.y + sy * armLen))

            for (offset, color, alpha) in [
                (CGFloat(-4.0), CyberpunkGlitchSpec.cyan, CGFloat(0.80)),
                (CGFloat(4.0), CyberpunkGlitchSpec.magenta, CGFloat(0.80)),
                (CGFloat(0.0), CyberpunkGlitchSpec.yellow, CGFloat(0.92)),
            ] {
                let stroke = CAShapeLayer()
                stroke.path = bracketPath
                stroke.fillColor = nil
                stroke.strokeColor = cgColor(color, alpha: alpha)
                stroke.lineWidth = offset == 0 ? 2.4 : 1.8
                stroke.lineCap = .square
                stroke.transform = CATransform3DMakeTranslation(offset, 0, 0)
                container.addSublayer(stroke)
            }

            let jitter = CAKeyframeAnimation(keyPath: "transform.translation.x")
            let sign: Double = index % 2 == 0 ? 1.0 : -1.0
            jitter.values = [0.0, sign * 8.0, -sign * 5.0, 0.0, sign * 11.0, -sign * 6.0, 0.0, sign * 4.0, 0.0]
            jitter.keyTimes = discreteKeyTimes(count: 9)
            jitter.calculationMode = .discrete

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, 0.88, 0.22, 0.92, 0.0, 0.84, 0.30, 0.86, 0.0]
            opacity.keyTimes = discreteKeyTimes(count: 9)
            opacity.calculationMode = .discrete

            container.add(makeGroup([jitter, opacity], duration: scene.flickerDuration, beginTime: baseTime),
                          forKey: "cyberpunkCorner")
            layers.append(container)
        }

        // 5. Crisp thin RGB-split horizontal glitch tear slices.
        for slice in scene.slices {
            let offset = CGFloat(slice.chromaticOffset)
            let container = CALayer()
            container.bounds = CGRect(x: 0, y: 0, width: slice.rect.width + offset * 2, height: slice.rect.height)
            container.position = CGPoint(x: slice.rect.midX, y: slice.rect.midY)
            container.opacity = 0

            let leftGhost = CALayer()
            leftGhost.frame = CGRect(x: 0, y: 0, width: slice.rect.width, height: slice.rect.height)
            leftGhost.backgroundColor = cgColor(slice.secondaryColor, alpha: 0.56)
            container.addSublayer(leftGhost)

            let rightGhost = CALayer()
            rightGhost.frame = CGRect(x: offset * 2, y: 0, width: slice.rect.width, height: slice.rect.height)
            rightGhost.backgroundColor = cgColor(slice.primaryColor, alpha: 0.56)
            container.addSublayer(rightGhost)

            let core = CALayer()
            core.frame = CGRect(x: offset, y: 0, width: slice.rect.width, height: slice.rect.height)
            core.backgroundColor = cgColor(lighter(slice.primaryColor, by: 0.35), alpha: 0.36)
            container.addSublayer(core)

            let jitter = CAKeyframeAnimation(keyPath: "transform.translation.x")
            jitter.values = slice.jitterOffsets
            jitter.keyTimes = discreteKeyTimes(count: slice.jitterOffsets.count)
            jitter.calculationMode = .discrete

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = slice.opacitySteps
            opacity.keyTimes = discreteKeyTimes(count: slice.opacitySteps.count)
            opacity.calculationMode = .discrete

            container.add(makeGroup([jitter, opacity], duration: slice.duration, beginTime: baseTime + slice.delay),
                          forKey: "cyberpunkSlice")
            layers.append(container)
        }

        // 6. Tight micro-data wireframe HUD blocks.
        for block in scene.blocks {
            let layer = CALayer()
            layer.bounds = CGRect(origin: .zero, size: block.rect.size)
            layer.position = CGPoint(x: block.rect.midX, y: block.rect.midY)
            if block.filled {
                layer.backgroundColor = cgColor(block.color, alpha: 0.36)
            } else {
                layer.backgroundColor = cgColor(block.color, alpha: 0.08)
                layer.borderColor = cgColor(block.color, alpha: 0.88)
                layer.borderWidth = 1.6
            }
            layer.shadowColor = cgColor(block.color)
            layer.shadowRadius = 4
            layer.shadowOpacity = 0.58
            layer.shadowOffset = .zero
            layer.opacity = 0

            let jitter = CAKeyframeAnimation(keyPath: "transform.translation.x")
            jitter.values = block.jitterOffsets
            jitter.keyTimes = discreteKeyTimes(count: block.jitterOffsets.count)
            jitter.calculationMode = .discrete

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = block.opacitySteps
            opacity.keyTimes = discreteKeyTimes(count: block.opacitySteps.count)
            opacity.calculationMode = .discrete

            layer.add(makeGroup([jitter, opacity], duration: block.duration, beginTime: baseTime + block.delay),
                      forKey: "cyberpunkBlock")
            layers.append(layer)
        }

        return layers
    }

    // MARK: - 6. Bouncy Balls

    private func makeBouncyBallsLayers(for scene: BouncyBallsScene, baseTime: CFTimeInterval) -> [CALayer] {
        var layers: [CALayer] = []

        for ball in scene.balls {
            let d = CGFloat(ball.radius * 2)
            let wrapper = CALayer()
            wrapper.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            wrapper.cornerRadius = d / 2
            wrapper.masksToBounds = true
            wrapper.position = ball.positions.first ?? .zero
            wrapper.borderWidth = 1.4
            wrapper.borderColor = cgColor(darker(ball.color, by: 0.28), alpha: 0.90)
            wrapper.opacity = 0

            // Radial 3D sphere shading (lit upper-left -> base -> deeper lower-right).
            let shading = CAGradientLayer()
            shading.type = .radial
            shading.frame = wrapper.bounds
            shading.startPoint = CGPoint(x: 0.32, y: 0.72)
            shading.endPoint = CGPoint(x: 1.05, y: -0.05)
            shading.colors = [
                cgColor(lighter(ball.color, by: 0.42)),
                cgColor(ball.color),
                cgColor(darker(ball.color, by: 0.30)),
            ]
            shading.locations = [0.0, 0.52, 1.0]
            wrapper.addSublayer(shading)

            // Rotating seam layer so the bounce spin is clearly visible.
            let seamHolder = CALayer()
            seamHolder.frame = wrapper.bounds
            let seam = CAShapeLayer()
            let sPath = CGMutablePath()
            sPath.addArc(center: CGPoint(x: d * 0.14, y: d * 0.50),
                         radius: d * 0.36,
                         startAngle: -.pi * 0.42,
                         endAngle: .pi * 0.42,
                         clockwise: false)
            sPath.move(to: CGPoint(x: d * 0.86 - d * 0.36 * cos(.pi * 0.42), y: d * 0.50 + d * 0.36 * sin(.pi * 0.42)))
            sPath.addArc(center: CGPoint(x: d * 0.86, y: d * 0.50),
                         radius: d * 0.36,
                         startAngle: .pi * 0.58,
                         endAngle: .pi * 1.42,
                         clockwise: false)
            seam.path = sPath
            seam.fillColor = nil
            seam.strokeColor = NSColor.white.withAlphaComponent(0.75).cgColor
            seam.lineWidth = max(1.6, d * 0.08)
            seam.lineCap = .round
            seamHolder.addSublayer(seam)
            wrapper.addSublayer(seamHolder)

            // Fixed upper-left glossy highlight.
            let shine = CALayer()
            shine.bounds = CGRect(x: 0, y: 0, width: d * 0.28, height: d * 0.16)
            shine.cornerRadius = d * 0.08
            shine.position = CGPoint(x: d * 0.34, y: d * 0.73)
            shine.transform = CATransform3DMakeRotation(0.45, 0, 0, 1)
            shine.backgroundColor = NSColor.white.withAlphaComponent(0.54).cgColor
            wrapper.addSublayer(shine)

            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0.0
            spin.toValue = ball.angularVelocity * ball.duration
            spin.duration = ball.duration
            spin.beginTime = baseTime + ball.delay
            spin.isRemovedOnCompletion = false
            spin.fillMode = .both
            seamHolder.add(spin, forKey: "ballSpin")

            let pos = CAKeyframeAnimation(keyPath: "position")
            pos.values = ball.positions.map { NSValue(point: $0) }
            pos.keyTimes = ball.positionKeyTimes.map { NSNumber(value: $0) }
            pos.calculationMode = .linear

            var animations: [CAAnimation] = [pos]

            // Grounded squash-and-stretch: offset translation.y downward during squash so bottom stays glued to y = 0.
            if !ball.bounceFractions.isEmpty {
                var keyTimes: [NSNumber] = [0.0]
                var scaleXs: [Double] = [1.0]
                var scaleYs: [Double] = [1.0]
                var transYs: [Double] = [0.0]
                let squashScaleY = 0.76
                let squashDrop = -(1.0 - squashScaleY) * ball.radius

                for frac in ball.bounceFractions {
                    let pre = max(0.01, frac - 0.025)
                    let post = min(0.99, frac + 0.045)
                    if pre > keyTimes.last!.doubleValue {
                        keyTimes.append(NSNumber(value: pre))
                        scaleXs.append(0.95)
                        scaleYs.append(1.06)
                        transYs.append(0.0)
                    }
                    if frac > keyTimes.last!.doubleValue {
                        keyTimes.append(NSNumber(value: frac))
                        scaleXs.append(1.24)
                        scaleYs.append(squashScaleY)
                        transYs.append(squashDrop)
                    }
                    if post > keyTimes.last!.doubleValue {
                        keyTimes.append(NSNumber(value: post))
                        scaleXs.append(1.0)
                        scaleYs.append(1.0)
                        transYs.append(0.0)
                    }
                }
                if keyTimes.last!.doubleValue < 1.0 {
                    keyTimes.append(1.0)
                    scaleXs.append(1.0)
                    scaleYs.append(1.0)
                    transYs.append(0.0)
                }
                let sx = CAKeyframeAnimation(keyPath: "transform.scale.x")
                sx.values = scaleXs
                sx.keyTimes = keyTimes
                let sy = CAKeyframeAnimation(keyPath: "transform.scale.y")
                sy.values = scaleYs
                sy.keyTimes = keyTimes
                let ty = CAKeyframeAnimation(keyPath: "transform.translation.y")
                ty.values = transYs
                ty.keyTimes = keyTimes
                animations.append(sx)
                animations.append(sy)
                animations.append(ty)
            }

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, 1.0, 1.0, 0.0]
            opacity.keyTimes = [0.0, 0.04, NSNumber(value: ball.fadeStartFraction), 1.0]
            animations.append(opacity)

            wrapper.add(makeGroup(animations, duration: ball.duration, beginTime: baseTime + ball.delay),
                        forKey: "bouncyBall")
            layers.append(wrapper)

            // Fleeting floor contact shadow pulse at each bounce impact.
            for (bounceFrac, bounceX) in zip(ball.bounceFractions, ball.bounceXs) {
                let shadow = CAGradientLayer()
                shadow.type = .radial
                let sw = CGFloat(ball.radius * 2.4)
                let sh = CGFloat(max(5.0, ball.radius * 0.42))
                shadow.bounds = CGRect(x: 0, y: 0, width: sw, height: sh)
                shadow.position = CGPoint(x: bounceX, y: Double(sh) * 0.45)
                shadow.startPoint = CGPoint(x: 0.5, y: 0.5)
                shadow.endPoint = CGPoint(x: 1.0, y: 1.0)
                shadow.colors = [
                    NSColor.black.withAlphaComponent(0.30).cgColor,
                    NSColor.black.withAlphaComponent(0.0).cgColor,
                ]
                shadow.opacity = 0

                let shadowScale = CAKeyframeAnimation(keyPath: "transform.scale.x")
                shadowScale.values = [0.55, 1.15, 0.60]
                shadowScale.keyTimes = [0.0, 0.42, 1.0]

                let shadowOpacity = CAKeyframeAnimation(keyPath: "opacity")
                shadowOpacity.values = [0.0, 0.90, 0.0]
                shadowOpacity.keyTimes = [0.0, 0.42, 1.0]

                let impactTime = baseTime + ball.delay + ball.duration * bounceFrac
                shadow.add(makeGroup([shadowScale, shadowOpacity],
                                     duration: 0.20,
                                     beginTime: max(baseTime, impactTime - 0.085)),
                           forKey: "ballContactShadow")
                layers.append(shadow)
            }
        }

        return layers
    }

    // MARK: - 7. Sakura Petals

    private func makeSakuraPetalsLayers(for scene: SakuraPetalsScene, baseTime: CFTimeInterval) -> [CALayer] {
        var layers: [CALayer] = []

        for petal in scene.petals {
            let container = CALayer()
            container.bounds = CGRect(origin: .zero, size: petal.size)
            container.position = petal.positions.first ?? .zero
            container.opacity = 0

            let path = sakuraPetalPath(size: petal.size)

            // Soft blush gradient masked to the cherry-blossom silhouette.
            let fill = CAGradientLayer()
            fill.frame = container.bounds
            fill.startPoint = CGPoint(x: 0.5, y: 0.0)
            fill.endPoint = CGPoint(x: 0.5, y: 1.0)
            fill.colors = [
                cgColor(darker(petal.color, by: 0.10), alpha: 0.96),
                cgColor(petal.color, alpha: 0.94),
                cgColor(lighter(petal.color, by: 0.52), alpha: 0.90),
            ]
            fill.locations = [0.0, 0.46, 1.0]

            let maskLayer = CAShapeLayer()
            maskLayer.frame = container.bounds
            maskLayer.path = path
            fill.mask = maskLayer
            container.addSublayer(fill)

            let outline = CAShapeLayer()
            outline.frame = container.bounds
            outline.path = path
            outline.fillColor = nil
            outline.strokeColor = cgColor(darker(petal.color, by: 0.18), alpha: 0.52)
            outline.lineWidth = 0.75
            container.addSublayer(outline)

            let pos = CAKeyframeAnimation(keyPath: "position")
            pos.values = petal.positions.map { NSValue(point: $0) }
            pos.calculationMode = .cubic

            let tumble = CAKeyframeAnimation(keyPath: "transform")
            tumble.values = make3DTumbleKeyframes(
                duration: petal.duration,
                initialAngles: petal.initialAngles,
                angularVelocity: petal.angularVelocity
            )
            tumble.calculationMode = .linear

            // Parallax depth: background petals stay softer, foreground petals crisp.
            let peakOpacity = min(0.96, 0.44 + 0.48 * petal.depth)
            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, peakOpacity, peakOpacity, 0.0]
            opacity.keyTimes = [0.0, 0.08, NSNumber(value: petal.fadeStartFraction), 1.0]

            container.add(makeGroup([pos, tumble, opacity], duration: petal.duration, beginTime: baseTime + petal.delay),
                          forKey: "sakuraPetal")
            layers.append(container)
        }

        return layers
    }

    // MARK: - 8. Warm Embers

    private func makeEmbersLayers(for scene: EmbersScene, baseTime: CFTimeInterval) -> [CALayer] {
        var layers: [CALayer] = []

        for ember in scene.embers {
            let coreSize = CGFloat(ember.size)
            let haloSize = coreSize * 3.4
            let container = CALayer()
            container.bounds = CGRect(x: 0, y: 0, width: haloSize, height: haloSize)
            container.position = ember.positions.first ?? .zero
            container.opacity = 0

            // Warm soft radial halo.
            let halo = CAGradientLayer()
            halo.type = .radial
            halo.frame = container.bounds
            halo.startPoint = CGPoint(x: 0.5, y: 0.5)
            halo.endPoint = CGPoint(x: 1.0, y: 1.0)
            halo.colors = [
                cgColor(ember.glowColor, alpha: 0.62),
                cgColor(ember.glowColor, alpha: 0.22),
                cgColor(ember.glowColor, alpha: 0.0),
            ]
            halo.locations = [0.0, 0.48, 1.0]
            container.addSublayer(halo)

            // Crisp bright coal core with subtle copper rim so embers read cleanly on light desktops too.
            let core = CALayer()
            core.bounds = CGRect(x: 0, y: 0, width: coreSize, height: coreSize * 1.25)
            core.cornerRadius = coreSize / 2
            core.position = CGPoint(x: haloSize / 2, y: haloSize / 2)
            core.backgroundColor = cgColor(ember.coreColor)
            core.borderWidth = 0.6
            core.borderColor = cgColor(darker(ember.glowColor, by: 0.24), alpha: 0.72)
            container.addSublayer(core)

            let pos = CAKeyframeAnimation(keyPath: "position")
            pos.values = ember.positions.map { NSValue(point: $0) }
            pos.calculationMode = .cubic

            // Cooling taper as embers rise and shrink gently.
            let scale = CAKeyframeAnimation(keyPath: "transform.scale")
            scale.values = [0.65, 1.08, 0.94, 0.68, 0.32]
            scale.keyTimes = [0.0, 0.14, 0.52, 0.80, 1.0]

            // Individual hearth flicker driven by `ember.flickerPhase`.
            let flickerSamples = 11
            var opacities: [Double] = []
            opacities.reserveCapacity(flickerSamples)
            for step in 0..<flickerSamples {
                let u = Double(step) / Double(flickerSamples - 1)
                if step == 0 || step == flickerSamples - 1 {
                    opacities.append(0.0)
                } else {
                    let fadeIn = min(1.0, u / 0.12)
                    let fadeOut = u > 0.68 ? max(0.0, (1.0 - u) / 0.32) : 1.0
                    let flicker = 0.72 + 0.28 * sin(u * 6.0 * .pi + ember.flickerPhase)
                    opacities.append(ember.peakOpacity * fadeIn * fadeOut * flicker)
                }
            }
            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = opacities
            opacity.keyTimes = evenKeyTimes(count: flickerSamples)

            container.add(makeGroup([pos, scale, opacity], duration: ember.duration, beginTime: baseTime + ember.delay),
                          forKey: "warmEmber")
            layers.append(container)
        }

        return layers
    }

    // MARK: - 9. Sunlit Dust / Soft Bokeh

    private func makeSunlitDustLayers(for scene: SunlitDustScene, baseTime: CFTimeInterval) -> [CALayer] {
        var layers: [CALayer] = []

        for mote in scene.motes {
            let d = CGFloat(mote.size)
            let layer: CALayer

            if mote.isBokeh {
                // Soft out-of-focus lens bokeh disc: glowing tinted fill + crisp optical rim visible on white and dark desktops.
                let disc = CAGradientLayer()
                disc.type = .radial
                disc.bounds = CGRect(x: 0, y: 0, width: d, height: d)
                disc.cornerRadius = d / 2
                disc.masksToBounds = true
                disc.position = mote.positions.first ?? .zero
                disc.startPoint = CGPoint(x: 0.5, y: 0.5)
                disc.endPoint = CGPoint(x: 1.0, y: 1.0)
                disc.colors = [
                    cgColor(lighter(mote.color, by: 0.22), alpha: 0.24),
                    cgColor(mote.color, alpha: 0.44),
                    cgColor(mote.color, alpha: 0.68),
                    cgColor(darker(mote.color, by: 0.16), alpha: 0.18),
                ]
                disc.locations = [0.0, 0.58, 0.86, 1.0]
                disc.borderWidth = 1.4
                disc.borderColor = cgColor(darker(mote.color, by: 0.22), alpha: 0.82)
                disc.opacity = 0
                layer = disc
            } else {
                // Crisp sunlit dust speck: saturated golden/prism core with dark-tinted rim and warm aura.
                let speck = CALayer()
                speck.bounds = CGRect(x: 0, y: 0, width: d, height: d)
                speck.cornerRadius = d / 2
                speck.position = mote.positions.first ?? .zero
                speck.backgroundColor = cgColor(mote.color)
                speck.borderWidth = 1.0
                speck.borderColor = cgColor(darker(mote.color, by: 0.36), alpha: 0.88)
                speck.shadowColor = cgColor(mote.color)
                speck.shadowRadius = 4.0
                speck.shadowOpacity = 0.68
                speck.shadowOffset = .zero
                speck.opacity = 0

                // Subtle luminous pinpoint center so specks still sparkle brightly on dark wallpapers.
                let glint = CALayer()
                let glintSize = max(1.6, d * 0.42)
                glint.bounds = CGRect(x: 0, y: 0, width: glintSize, height: glintSize)
                glint.cornerRadius = glintSize / 2
                glint.position = CGPoint(x: d * 0.44, y: d * 0.56)
                glint.backgroundColor = NSColor.white.withAlphaComponent(0.75).cgColor
                speck.addSublayer(glint)
                layer = speck
            }

            let pos = CAKeyframeAnimation(keyPath: "position")
            pos.values = mote.positions.map { NSValue(point: $0) }
            pos.calculationMode = .cubic

            let shimmerSamples = 11
            var opacities: [Double] = []
            var scales: [Double] = []
            opacities.reserveCapacity(shimmerSamples)
            scales.reserveCapacity(shimmerSamples)
            for step in 0..<shimmerSamples {
                let u = Double(step) / Double(shimmerSamples - 1)
                let env = sin(u * .pi)
                let wave = mote.isBokeh
                    ? (0.82 + 0.18 * sin(u * 2.2 * .pi + mote.shimmerPhase))
                    : (0.55 + 0.45 * sin(u * 3.8 * .pi + mote.shimmerPhase))
                opacities.append(mote.peakOpacity * env * wave)
                scales.append(mote.isBokeh ? (0.88 + 0.18 * env) : (0.72 + 0.38 * wave))
            }

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = opacities
            opacity.keyTimes = evenKeyTimes(count: shimmerSamples)

            let scale = CAKeyframeAnimation(keyPath: "transform.scale")
            scale.values = scales
            scale.keyTimes = evenKeyTimes(count: shimmerSamples)

            layer.add(makeGroup([pos, opacity, scale], duration: mote.duration, beginTime: baseTime + mote.delay),
                      forKey: mote.isBokeh ? "sunlitBokeh" : "sunlitSpeck")
            layers.append(layer)
        }

        return layers
    }

    // MARK: - 10. Autumn Leaves

    private func makeAutumnLeavesLayers(for scene: AutumnLeavesScene, baseTime: CFTimeInterval) -> [CALayer] {
        var layers: [CALayer] = []

        for leaf in scene.leaves {
            let container = CALayer()
            container.bounds = CGRect(origin: .zero, size: leaf.size)
            container.position = leaf.positions.first ?? .zero
            container.opacity = 0

            let bladePath = autumnLeafPath(size: leaf.size)

            let fill = CAGradientLayer()
            fill.frame = container.bounds
            fill.startPoint = CGPoint(x: 0.5, y: 0.08)
            fill.endPoint = CGPoint(x: 0.5, y: 0.96)
            fill.colors = [
                cgColor(leaf.color, alpha: 0.96),
                cgColor(leaf.accentColor, alpha: 0.94),
            ]
            let maskLayer = CAShapeLayer()
            maskLayer.frame = container.bounds
            maskLayer.path = bladePath
            fill.mask = maskLayer
            container.addSublayer(fill)

            // Crisp contour + delicate central stem/vein.
            let detail = CAShapeLayer()
            detail.frame = container.bounds
            let detailPath = CGMutablePath()
            detailPath.addPath(bladePath)
            detailPath.move(to: CGPoint(x: leaf.size.width * 0.5, y: 0))
            detailPath.addLine(to: CGPoint(x: leaf.size.width * 0.5, y: leaf.size.height * 0.82))
            detail.path = detailPath
            detail.fillColor = nil
            detail.strokeColor = cgColor(darker(leaf.color, by: 0.34), alpha: 0.62)
            detail.lineWidth = 0.85
            detail.lineCap = .round
            container.addSublayer(detail)

            let pos = CAKeyframeAnimation(keyPath: "position")
            pos.values = leaf.positions.map { NSValue(point: $0) }
            pos.calculationMode = .cubic

            let tumble = CAKeyframeAnimation(keyPath: "transform")
            tumble.values = make3DTumbleKeyframes(
                duration: leaf.duration,
                initialAngles: leaf.initialAngles,
                angularVelocity: leaf.angularVelocity
            )
            tumble.calculationMode = .linear

            let peakOpacity = min(0.95, 0.44 + 0.46 * leaf.depth)
            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, peakOpacity, peakOpacity, 0.0]
            opacity.keyTimes = [0.0, 0.08, NSNumber(value: leaf.fadeStartFraction), 1.0]

            container.add(makeGroup([pos, tumble, opacity], duration: leaf.duration, beginTime: baseTime + leaf.delay),
                          forKey: "autumnLeaf")
            layers.append(container)
        }

        return layers
    }

    // MARK: - 11. Pixel Motes

    private func makePixelMotesLayers(for scene: PixelMotesScene, baseTime: CFTimeInterval) -> [CALayer] {
        var layers: [CALayer] = []

        for mote in scene.motes {
            let s = CGFloat(mote.size)
            let layer: CALayer

            switch mote.glyph {
            case .square:
                let sq = CALayer()
                sq.bounds = CGRect(x: 0, y: 0, width: s, height: s)
                sq.cornerRadius = 1.0
                sq.position = mote.positions.first ?? .zero
                sq.backgroundColor = cgColor(mote.color)
                sq.borderWidth = 0.6
                sq.borderColor = cgColor(darker(mote.color, by: 0.28), alpha: 0.55)
                sq.shadowColor = cgColor(mote.color)
                sq.shadowRadius = 3
                sq.shadowOpacity = 0.55
                sq.shadowOffset = .zero
                sq.opacity = 0
                layer = sq
            case .dot:
                let dot = CALayer()
                dot.bounds = CGRect(x: 0, y: 0, width: s, height: s)
                dot.cornerRadius = s / 2
                dot.position = mote.positions.first ?? .zero
                dot.backgroundColor = cgColor(mote.color)
                dot.borderWidth = 0.5
                dot.borderColor = cgColor(darker(mote.color, by: 0.26), alpha: 0.50)
                dot.shadowColor = cgColor(mote.color)
                dot.shadowRadius = 3
                dot.shadowOpacity = 0.55
                dot.shadowOffset = .zero
                dot.opacity = 0
                layer = dot
            case .plus:
                let cross = CAShapeLayer()
                cross.bounds = CGRect(x: 0, y: 0, width: s, height: s)
                cross.position = mote.positions.first ?? .zero
                let path = CGMutablePath()
                path.move(to: CGPoint(x: s / 2, y: 0))
                path.addLine(to: CGPoint(x: s / 2, y: s))
                path.move(to: CGPoint(x: 0, y: s / 2))
                path.addLine(to: CGPoint(x: s, y: s / 2))
                cross.path = path
                cross.fillColor = nil
                cross.strokeColor = cgColor(mote.color)
                cross.lineWidth = max(1.4, s * 0.20)
                cross.lineCap = .square
                cross.shadowColor = cgColor(mote.color)
                cross.shadowRadius = 3
                cross.shadowOpacity = 0.60
                cross.shadowOffset = .zero
                cross.opacity = 0
                layer = cross
            }

            let pos = CAKeyframeAnimation(keyPath: "position")
            pos.values = mote.positions.map { NSValue(point: $0) }
            pos.calculationMode = .cubic

            let scale = CAKeyframeAnimation(keyPath: "transform.scale")
            scale.values = [0.35, 1.05, 1.0, 0.72]
            scale.keyTimes = [0.0, 0.10, 0.76, 1.0]

            // Crisp terminal-like appear with one subtle mid-flight blink.
            let blinkDip = 0.42 + 0.34 * (0.5 + 0.5 * sin(mote.blinkPhase))
            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, mote.peakOpacity, mote.peakOpacity * blinkDip, mote.peakOpacity * 0.92, 0.0]
            opacity.keyTimes = [0.0, 0.08, 0.46, 0.72, 1.0]

            layer.add(makeGroup([pos, scale, opacity], duration: mote.duration, beginTime: baseTime + mote.delay),
                      forKey: "pixelMote")
            layers.append(layer)
        }

        return layers
    }

    // MARK: - Shared Helpers

    private func makeGroup(
        _ animations: [CAAnimation],
        duration: CFTimeInterval,
        beginTime: CFTimeInterval
    ) -> CAAnimationGroup {
        let group = CAAnimationGroup()
        group.animations = animations
        group.duration = duration
        group.beginTime = beginTime
        group.isRemovedOnCompletion = false
        group.fillMode = .both
        return group
    }

    private func make3DTumbleKeyframes(
        duration: Double,
        initialAngles: (x: Double, y: Double, z: Double),
        angularVelocity: (x: Double, y: Double, z: Double)
    ) -> [NSValue] {
        let count = Self.transformSampleCount
        let lastStep = Double(count - 1)
        var values: [NSValue] = []
        values.reserveCapacity(count)
        for step in 0..<count {
            let t = duration * (Double(step) / lastStep)
            let rx = initialAngles.x + angularVelocity.x * t
            let ry = initialAngles.y + angularVelocity.y * t
            let rz = initialAngles.z + angularVelocity.z * t
            var transform = CATransform3DIdentity
            transform = CATransform3DRotate(transform, CGFloat(rz), 0, 0, 1)
            transform = CATransform3DRotate(transform, CGFloat(rx), 1, 0, 0)
            transform = CATransform3DRotate(transform, CGFloat(ry), 0, 1, 0)
            values.append(NSValue(caTransform3D: transform))
        }
        return values
    }

    private func cgColor(_ color: ConfettiColor, alpha: CGFloat = 1.0) -> CGColor {
        NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: alpha).cgColor
    }

    private func lighter(_ color: ConfettiColor, by amount: Double) -> ConfettiColor {
        ConfettiColor(
            red: min(1.0, color.red + (1.0 - color.red) * amount),
            green: min(1.0, color.green + (1.0 - color.green) * amount),
            blue: min(1.0, color.blue + (1.0 - color.blue) * amount)
        )
    }

    private func darker(_ color: ConfettiColor, by amount: Double) -> ConfettiColor {
        ConfettiColor(
            red: max(0.0, color.red * (1.0 - amount)),
            green: max(0.0, color.green * (1.0 - amount)),
            blue: max(0.0, color.blue * (1.0 - amount))
        )
    }

    private func starPath(points: Int, outerRadius: CGFloat, innerRatio: CGFloat) -> CGPath {
        let count = max(3, points)
        let innerRadius = outerRadius * innerRatio
        let center = CGPoint(x: outerRadius, y: outerRadius)
        let path = CGMutablePath()
        for i in 0..<(count * 2) {
            let angle = (CGFloat(i) * .pi / CGFloat(count)) - (.pi / 2)
            let radius = i % 2 == 0 ? outerRadius : innerRadius
            let pt = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        path.closeSubpath()
        return path
    }

    private func evenKeyTimes(count: Int) -> [NSNumber] {
        guard count > 1 else { return [0.0] }
        let last = Double(count - 1)
        return (0..<count).map { NSNumber(value: Double($0) / last) }
    }

    /// CoreAnimation `.discrete` mode requires N + 1 boundary keyTimes for N values (`[0.0, ..., 1.0]`).
    private func discreteKeyTimes(count: Int) -> [NSNumber] {
        guard count > 0 else { return [0.0, 1.0] }
        let total = Double(count)
        return (0...count).map { NSNumber(value: Double($0) / total) }
    }

    private func sakuraPetalPath(size: CGSize) -> CGPath {
        let w = size.width
        let h = size.height
        let cx = w / 2
        let path = CGMutablePath()
        // Tapered base at bottom, rounded lobes with classic sakura notch at top.
        path.move(to: CGPoint(x: cx, y: 0))
        path.addCurve(
            to: CGPoint(x: w * 0.10, y: h * 0.72),
            control1: CGPoint(x: w * 0.08, y: h * 0.18),
            control2: CGPoint(x: 0, y: h * 0.50)
        )
        path.addQuadCurve(
            to: CGPoint(x: cx - w * 0.08, y: h * 0.98),
            control: CGPoint(x: w * 0.18, y: h)
        )
        path.addLine(to: CGPoint(x: cx, y: h * 0.84))
        path.addLine(to: CGPoint(x: cx + w * 0.08, y: h * 0.98))
        path.addQuadCurve(
            to: CGPoint(x: w * 0.90, y: h * 0.72),
            control: CGPoint(x: w * 0.82, y: h)
        )
        path.addCurve(
            to: CGPoint(x: cx, y: 0),
            control1: CGPoint(x: w, y: h * 0.50),
            control2: CGPoint(x: w * 0.92, y: h * 0.18)
        )
        path.closeSubpath()
        return path
    }

    private func autumnLeafPath(size: CGSize) -> CGPath {
        let w = size.width
        let h = size.height
        let cx = w / 2
        let path = CGMutablePath()
        // Minimalist pointed oval leaf blade above a short stem base.
        path.move(to: CGPoint(x: cx, y: h * 0.14))
        path.addCurve(
            to: CGPoint(x: cx, y: h),
            control1: CGPoint(x: 0, y: h * 0.36),
            control2: CGPoint(x: w * 0.10, y: h * 0.78)
        )
        path.addCurve(
            to: CGPoint(x: cx, y: h * 0.14),
            control1: CGPoint(x: w * 0.90, y: h * 0.78),
            control2: CGPoint(x: w, y: h * 0.36)
        )
        path.closeSubpath()
        return path
    }
}
