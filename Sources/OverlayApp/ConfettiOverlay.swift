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
        case .meteorShower(let shower):
            return makeMeteorShowerLayers(for: shower, baseTime: baseTime)
        case .bubbles(let bubbles):
            return makeBubblesLayers(for: bubbles, baseTime: baseTime)
        case .balloons(let balloons):
            return makeBalloonsLayers(for: balloons, baseTime: baseTime)
        case .starlightRain(let rain):
            return makeStarlightRainLayers(for: rain, baseTime: baseTime)
        case .aurora(let aurora):
            return makeAuroraLayers(for: aurora, baseTime: baseTime)
        case .pulseRings(let pulse):
            return makePulseRingsLayers(for: pulse, baseTime: baseTime)
        case .streamers(let streamers):
            return makeStreamersLayers(for: streamers, baseTime: baseTime)
        case .bouncyBalls(let balls):
            return makeBouncyBallsLayers(for: balls, baseTime: baseTime)
        case .sakuraPetals(let petals):
            return makeSakuraPetalsLayers(for: petals, baseTime: baseTime)
        }
    }

    // MARK: - 1. Confetti

    private func makeConfettiLayer(for particle: ConfettiParticle, baseTime: CFTimeInterval) -> CALayer {
        let layer = CALayer()
        layer.bounds = CGRect(origin: .zero, size: particle.size)
        layer.position = particle.positions.first ?? .zero
        layer.backgroundColor = cgColor(particle.color)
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
        positionAnimation.calculationMode = .linear

        let transformAnimation = CAKeyframeAnimation(keyPath: "transform")
        transformAnimation.values = make3DTumbleKeyframes(
            duration: particle.duration,
            initialAngles: particle.initialAngles,
            angularVelocity: particle.angularVelocity
        )
        transformAnimation.calculationMode = .linear

        let opacityAnimation = CAKeyframeAnimation(keyPath: "opacity")
        opacityAnimation.values = [0.0, 1.0, 1.0, 0.0]
        opacityAnimation.keyTimes = [0.0, 0.04, NSNumber(value: particle.fadeStartFraction), 1.0]

        let group = makeGroup([positionAnimation, transformAnimation, opacityAnimation],
                              duration: particle.duration,
                              beginTime: baseTime + particle.delay)
        layer.add(group, forKey: "confettiBurst")
        return layer
    }

    // MARK: - 2. Fireworks

    private func makeFireworksLayers(for scene: FireworksScene, baseTime: CFTimeInterval) -> [CALayer] {
        var layers: [CALayer] = []
        for shell in scene.shells {
            // Rising launch trail.
            let trail = CAShapeLayer()
            let path = CGMutablePath()
            path.move(to: shell.launchStart)
            path.addLine(to: shell.burstCenter)
            trail.path = path
            trail.fillColor = nil
            trail.strokeColor = cgColor(lighter(shell.color, by: 0.45), alpha: 0.95)
            trail.lineWidth = 2.6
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
                cgColor(shell.color, alpha: 0.65),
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

            // Radial sparks.
            for spark in shell.sparks {
                let piece = CALayer()
                piece.bounds = CGRect(x: 0, y: 0, width: spark.length, height: spark.thickness)
                piece.cornerRadius = spark.thickness / 2
                piece.position = spark.positions.first ?? shell.burstCenter
                piece.backgroundColor = cgColor(spark.color)
                piece.shadowColor = cgColor(spark.color)
                piece.shadowRadius = 4
                piece.shadowOpacity = 0.85
                piece.shadowOffset = .zero
                piece.opacity = 0

                let pos = CAKeyframeAnimation(keyPath: "position")
                pos.values = spark.positions.map { NSValue(point: $0) }
                pos.calculationMode = .linear

                let rot = CAKeyframeAnimation(keyPath: "transform.rotation.z")
                rot.values = spark.angles
                rot.calculationMode = .linear

                let scaleX = CAKeyframeAnimation(keyPath: "transform.scale.x")
                scaleX.values = [0.35, 1.15, 0.9, 0.45]
                scaleX.keyTimes = [0.0, 0.14, 0.65, 1.0]

                let opacity = CAKeyframeAnimation(keyPath: "opacity")
                opacity.values = [0.0, 1.0, 1.0, 0.55, 0.92, 0.35, 0.0]
                opacity.keyTimes = [0.0, 0.05, 0.52, 0.66, 0.78, 0.90, 1.0]

                piece.add(makeGroup([pos, rot, scaleX, opacity],
                                    duration: spark.duration,
                                    beginTime: baseTime + spark.delay),
                          forKey: "fireworkSpark")
                layers.append(piece)
            }
        }
        return layers
    }

    // MARK: - 3. Meteor Shower

    private func makeMeteorShowerLayers(for scene: MeteorShowerScene, baseTime: CFTimeInterval) -> [CALayer] {
        var layers: [CALayer] = []

        for meteor in scene.meteors {
            let container = CALayer()
            let headSize = meteor.thickness * 3.4
            let width = meteor.tailLength + headSize * 0.5
            let height = max(headSize, meteor.thickness * 2)
            container.bounds = CGRect(x: 0, y: 0, width: width, height: height)
            container.anchorPoint = CGPoint(x: 0.92, y: 0.5)
            container.position = meteor.start
            container.transform = CATransform3DMakeRotation(CGFloat(meteor.angle), 0, 0, 1)
            container.opacity = 0

            let tail = CAGradientLayer()
            tail.frame = CGRect(x: 0, y: (height - meteor.thickness) / 2,
                                width: meteor.tailLength, height: meteor.thickness)
            tail.cornerRadius = meteor.thickness / 2
            tail.startPoint = CGPoint(x: 0, y: 0.5)
            tail.endPoint = CGPoint(x: 1, y: 0.5)
            tail.colors = [
                cgColor(meteor.color, alpha: 0.0),
                cgColor(meteor.color, alpha: 0.38),
                cgColor(lighter(meteor.color, by: 0.35), alpha: 0.92),
                NSColor.white.cgColor,
            ]
            tail.locations = [0.0, 0.42, 0.82, 1.0]
            container.addSublayer(tail)

            let head = CAShapeLayer()
            head.bounds = CGRect(x: 0, y: 0, width: headSize, height: headSize)
            head.position = CGPoint(x: meteor.tailLength, y: height / 2)
            head.path = starPath(points: 4, outerRadius: headSize / 2, innerRatio: 0.28)
            head.fillColor = NSColor.white.cgColor
            head.shadowColor = cgColor(meteor.color)
            head.shadowRadius = 6
            head.shadowOpacity = 0.95
            head.shadowOffset = .zero
            container.addSublayer(head)

            let pos = CABasicAnimation(keyPath: "position")
            pos.fromValue = NSValue(point: meteor.start)
            pos.toValue = NSValue(point: meteor.end)
            pos.timingFunction = CAMediaTimingFunction(name: .easeOut)

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, 1.0, 1.0, 0.0]
            opacity.keyTimes = [0.0, 0.12, 0.72, 1.0]

            container.add(makeGroup([pos, opacity], duration: meteor.duration, beginTime: baseTime + meteor.delay),
                          forKey: "meteorStreak")
            layers.append(container)
        }

        for mote in scene.motes {
            let dot = CAShapeLayer()
            dot.bounds = CGRect(x: 0, y: 0, width: mote.size * 2, height: mote.size * 2)
            dot.position = mote.start
            dot.path = starPath(points: 4, outerRadius: mote.size, innerRatio: 0.34)
            dot.fillColor = cgColor(lighter(mote.color, by: 0.35))
            dot.shadowColor = cgColor(mote.color)
            dot.shadowRadius = 3
            dot.shadowOpacity = 0.85
            dot.shadowOffset = .zero
            dot.opacity = 0

            let pos = CABasicAnimation(keyPath: "position")
            pos.fromValue = NSValue(point: mote.start)
            pos.toValue = NSValue(point: mote.end)

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, 0.95, 0.42, 0.85, 0.0]
            opacity.keyTimes = [0.0, 0.15, 0.48, 0.74, 1.0]

            let scale = CAKeyframeAnimation(keyPath: "transform.scale")
            scale.values = [0.4, 1.05, 0.75, 0.95, 0.2]
            scale.keyTimes = [0.0, 0.18, 0.5, 0.76, 1.0]

            dot.add(makeGroup([pos, opacity, scale], duration: mote.duration, beginTime: baseTime + mote.delay),
                    forKey: "stardustMote")
            layers.append(dot)
        }

        return layers
    }

    // MARK: - 4. Soap Bubbles

    private func makeBubblesLayers(for scene: BubblesScene, baseTime: CFTimeInterval) -> [CALayer] {
        var layers: [CALayer] = []

        for bubble in scene.bubbles {
            let d = CGFloat(bubble.diameter)
            let layer = CALayer()
            layer.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            layer.cornerRadius = d / 2
            layer.position = bubble.positions.first ?? .zero
            layer.backgroundColor = cgColor(bubble.color, alpha: 0.22)
            layer.borderWidth = max(1.4, d * 0.045)
            layer.borderColor = cgColor(lighter(bubble.color, by: 0.42), alpha: 0.82)
            layer.shadowColor = cgColor(bubble.color)
            layer.shadowRadius = 4
            layer.shadowOpacity = 0.30
            layer.shadowOffset = .zero
            layer.opacity = 0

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
            gloss.strokeColor = NSColor.white.withAlphaComponent(0.82).cgColor
            gloss.lineWidth = max(1.6, d * 0.065)
            gloss.lineCap = .round
            layer.addSublayer(gloss)

            // Secondary bottom-right iridescent glint dot.
            let glint = CALayer()
            let glintSize = max(3.0, d * 0.12)
            glint.bounds = CGRect(x: 0, y: 0, width: glintSize, height: glintSize)
            glint.cornerRadius = glintSize / 2
            glint.position = CGPoint(x: d * 0.70, y: d * 0.28)
            glint.backgroundColor = NSColor.white.withAlphaComponent(0.55).cgColor
            layer.addSublayer(glint)

            let pos = CAKeyframeAnimation(keyPath: "position")
            pos.values = bubble.positions.map { NSValue(point: $0) }
            pos.calculationMode = .linear

            let scaleX = CAKeyframeAnimation(keyPath: "transform.scale.x")
            scaleX.values = [0.78, 1.04, 0.96, 1.03, 0.97, 1.24]
            scaleX.keyTimes = [0.0, 0.16, 0.40, 0.64, NSNumber(value: bubble.popFraction), 1.0]

            let scaleY = CAKeyframeAnimation(keyPath: "transform.scale.y")
            scaleY.values = [0.78, 0.96, 1.04, 0.97, 1.03, 1.24]
            scaleY.keyTimes = [0.0, 0.16, 0.40, 0.64, NSNumber(value: bubble.popFraction), 1.0]

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, 0.92, 0.92, 0.98, 0.0]
            opacity.keyTimes = [0.0, 0.08, NSNumber(value: bubble.popFraction - 0.03), NSNumber(value: bubble.popFraction), 1.0]

            layer.add(makeGroup([pos, scaleX, scaleY, opacity],
                                duration: bubble.duration,
                                beginTime: baseTime + bubble.delay),
                      forKey: "bubbleRise")
            layers.append(layer)

            // Crisp pop ring at the final bubble location.
            if let popPoint = bubble.positions.last {
                let ring = CAShapeLayer()
                let ringDiameter = d * 1.35
                ring.bounds = CGRect(x: 0, y: 0, width: ringDiameter, height: ringDiameter)
                ring.position = popPoint
                ring.path = CGPath(ellipseIn: ring.bounds.insetBy(dx: 2, dy: 2), transform: nil)
                ring.fillColor = nil
                ring.strokeColor = cgColor(lighter(bubble.color, by: 0.48), alpha: 0.90)
                ring.lineWidth = 1.8
                ring.lineDashPattern = [NSNumber(value: Double(d * 0.20)), NSNumber(value: Double(d * 0.16))]
                ring.opacity = 0

                let popScale = CABasicAnimation(keyPath: "transform.scale")
                popScale.fromValue = 0.75
                popScale.toValue = 1.38
                popScale.timingFunction = CAMediaTimingFunction(name: .easeOut)

                let popOpacity = CAKeyframeAnimation(keyPath: "opacity")
                popOpacity.values = [0.0, 0.85, 0.0]
                popOpacity.keyTimes = [0.0, 0.25, 1.0]

                ring.add(makeGroup([popScale, popOpacity],
                                   duration: 0.22,
                                   beginTime: baseTime + bubble.delay + bubble.duration * bubble.popFraction),
                         forKey: "bubblePop")
                layers.append(ring)
            }
        }

        return layers
    }

    // MARK: - 5. Party Balloons

    private func makeBalloonsLayers(for scene: BalloonsScene, baseTime: CFTimeInterval) -> [CALayer] {
        var layers: [CALayer] = []

        for balloon in scene.balloons {
            let bw = CGFloat(balloon.size.width)
            let bh = CGFloat(balloon.size.height)
            let stringLen = CGFloat(balloon.stringLength)
            let totalH = bh + stringLen + 6

            let container = CALayer()
            container.bounds = CGRect(x: 0, y: 0, width: bw + 10, height: totalH)
            container.position = balloon.positions.first ?? .zero
            container.opacity = 0

            let midX = container.bounds.midX
            let bodyBottom = stringLen + 4

            // Wavy hanging string.
            let stringLayer = CAShapeLayer()
            let sPath = CGMutablePath()
            sPath.move(to: CGPoint(x: midX, y: bodyBottom))
            sPath.addCurve(to: CGPoint(x: midX, y: 2),
                           control1: CGPoint(x: midX + 6, y: bodyBottom * 0.66),
                           control2: CGPoint(x: midX - 6, y: bodyBottom * 0.33))
            stringLayer.path = sPath
            stringLayer.fillColor = nil
            stringLayer.strokeColor = NSColor.white.withAlphaComponent(0.72).cgColor
            stringLayer.lineWidth = 1.3
            stringLayer.lineCap = .round
            stringLayer.shadowColor = NSColor.black.cgColor
            stringLayer.shadowRadius = 1.2
            stringLayer.shadowOpacity = 0.35
            stringLayer.shadowOffset = .zero
            container.addSublayer(stringLayer)

            // Tiny knot under balloon.
            let knot = CAShapeLayer()
            let kPath = CGMutablePath()
            kPath.move(to: CGPoint(x: midX, y: bodyBottom + 2))
            kPath.addLine(to: CGPoint(x: midX - 4, y: bodyBottom - 3))
            kPath.addLine(to: CGPoint(x: midX + 4, y: bodyBottom - 3))
            kPath.closeSubpath()
            knot.path = kPath
            knot.fillColor = cgColor(darker(balloon.color, by: 0.14), alpha: 0.95)
            container.addSublayer(knot)

            // Smooth tapered balloon body.
            let body = CAShapeLayer()
            let bodyRect = CGRect(x: midX - bw / 2, y: bodyBottom, width: bw, height: bh)
            body.path = balloonBodyPath(in: bodyRect)
            body.fillColor = cgColor(balloon.color, alpha: 0.92)
            body.strokeColor = cgColor(darker(balloon.color, by: 0.18), alpha: 0.85)
            body.lineWidth = 1.2
            body.shadowColor = NSColor.black.cgColor
            body.shadowRadius = 4
            body.shadowOpacity = 0.18
            body.shadowOffset = CGSize(width: 0, height: -2)
            container.addSublayer(body)

            // Specular glossy highlight inside upper-left of balloon.
            let shine = CAShapeLayer()
            let shinePath = CGMutablePath()
            shinePath.move(to: CGPoint(x: bodyRect.minX + bw * 0.24, y: bodyRect.minY + bh * 0.56))
            shinePath.addQuadCurve(
                to: CGPoint(x: bodyRect.minX + bw * 0.38, y: bodyRect.minY + bh * 0.84),
                control: CGPoint(x: bodyRect.minX + bw * 0.20, y: bodyRect.minY + bh * 0.76)
            )
            shine.path = shinePath
            shine.fillColor = nil
            shine.strokeColor = NSColor.white.withAlphaComponent(0.58).cgColor
            shine.lineWidth = max(2.2, bw * 0.08)
            shine.lineCap = .round
            container.addSublayer(shine)

            let pos = CAKeyframeAnimation(keyPath: "position")
            pos.values = balloon.positions.map { NSValue(point: $0) }
            pos.calculationMode = .linear

            let tilt = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            tilt.values = balloon.tiltAngles
            tilt.calculationMode = .linear

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, 1.0, 1.0, 0.0]
            opacity.keyTimes = [0.0, 0.06, 0.86, 1.0]

            container.add(makeGroup([pos, tilt, opacity],
                                    duration: balloon.duration,
                                    beginTime: baseTime + balloon.delay),
                          forKey: "balloonFloat")
            layers.append(container)
        }

        return layers
    }

    // MARK: - 6. Starlight Rain

    private func makeStarlightRainLayers(for scene: StarlightRainScene, baseTime: CFTimeInterval) -> [CALayer] {
        var layers: [CALayer] = []

        for star in scene.stars {
            let s = CGFloat(star.size)
            let layer = CAShapeLayer()
            layer.bounds = CGRect(x: 0, y: 0, width: s, height: s)
            layer.position = star.positions.first ?? .zero
            layer.path = starPath(points: star.points, outerRadius: s / 2, innerRatio: star.points == 4 ? 0.32 : 0.44)
            layer.fillColor = cgColor(star.color)
            layer.strokeColor = cgColor(darker(star.color, by: 0.22), alpha: 0.70)
            layer.lineWidth = 0.8
            layer.shadowColor = cgColor(star.color)
            layer.shadowRadius = 4.5
            layer.shadowOpacity = 0.75
            layer.shadowOffset = .zero
            layer.opacity = 0

            let pos = CAKeyframeAnimation(keyPath: "position")
            pos.values = star.positions.map { NSValue(point: $0) }
            pos.calculationMode = .linear

            let transform = CAKeyframeAnimation(keyPath: "transform")
            transform.values = make3DTumbleKeyframes(
                duration: star.duration,
                initialAngles: (x: 0, y: 0, z: star.initialRotation),
                angularVelocity: (x: 0.4, y: star.spinYVelocity, z: star.spinZVelocity)
            )
            transform.calculationMode = .linear

            let minOp = star.twinkleMinOpacity
            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, 1.0, minOp, 1.0, minOp, 0.95, 0.0]
            opacity.keyTimes = [0.0, 0.08, 0.28, 0.48, 0.68, 0.82, 1.0]

            layer.add(makeGroup([pos, transform, opacity],
                                duration: star.duration,
                                beginTime: baseTime + star.delay),
                      forKey: "starRain")
            layers.append(layer)
        }

        return layers
    }

    // MARK: - 7. Aurora

    private func makeAuroraLayers(for scene: AuroraScene, baseTime: CFTimeInterval) -> [CALayer] {
        var layers: [CALayer] = []

        for band in scene.bands {
            let glow = CAGradientLayer()
            glow.type = .radial
            glow.bounds = CGRect(origin: .zero, size: band.size)
            glow.position = band.startPosition
            glow.startPoint = CGPoint(x: 0.5, y: 0.5)
            glow.endPoint = CGPoint(x: 1.0, y: 1.0)
            let c0 = band.colors.first ?? ConfettiColor(red: 0.2, green: 0.85, blue: 0.7)
            let c1 = band.colors.last ?? c0
            glow.colors = [
                cgColor(c0, alpha: 0.88),
                cgColor(c1, alpha: 0.46),
                cgColor(c1, alpha: 0.12),
                cgColor(c1, alpha: 0.0),
            ]
            glow.locations = [0.0, 0.42, 0.76, 1.0]
            glow.transform = CATransform3DMakeRotation(CGFloat(band.rotation), 0, 0, 1)
            glow.opacity = 0

            let pos = CAKeyframeAnimation(keyPath: "position")
            pos.values = [
                NSValue(point: band.startPosition),
                NSValue(point: band.midPosition),
                NSValue(point: band.endPosition),
            ]
            pos.keyTimes = [0.0, 0.5, 1.0]
            pos.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

            let scaleY = CAKeyframeAnimation(keyPath: "transform.scale.y")
            scaleY.values = [0.85, 1.18, 0.92, 1.10, 0.85]
            scaleY.keyTimes = [0.0, 0.30, 0.58, 0.82, 1.0]

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, band.peakOpacity, band.peakOpacity * 0.88, 0.0]
            opacity.keyTimes = [0.0, 0.24, 0.72, 1.0]

            glow.add(makeGroup([pos, scaleY, opacity], duration: band.duration, beginTime: baseTime + band.delay),
                     forKey: "auroraBand")
            layers.append(glow)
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
            opacity.values = [0.0, 0.92, 0.38, 0.88, 0.0]
            opacity.keyTimes = [0.0, 0.20, 0.50, 0.76, 1.0]

            dot.add(makeGroup([pos, opacity], duration: mote.duration, beginTime: baseTime + mote.delay),
                    forKey: "auroraMote")
            layers.append(dot)
        }

        return layers
    }

    // MARK: - 8. Pulse Rings

    private func makePulseRingsLayers(for scene: PulseRingsScene, baseTime: CFTimeInterval) -> [CALayer] {
        var layers: [CALayer] = []

        for ring in scene.rings {
            let d = CGFloat(ring.endRadius * 2)
            let layer = CAShapeLayer()
            layer.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            layer.position = ring.center
            layer.path = CGPath(ellipseIn: layer.bounds.insetBy(dx: CGFloat(ring.lineWidth), dy: CGFloat(ring.lineWidth)),
                                transform: nil)
            layer.fillColor = nil
            layer.strokeColor = cgColor(ring.color, alpha: 0.92)
            layer.lineWidth = CGFloat(ring.lineWidth)
            layer.shadowColor = cgColor(ring.color)
            layer.shadowRadius = 7
            layer.shadowOpacity = 0.75
            layer.shadowOffset = .zero
            layer.opacity = 0

            let startScale = max(0.04, ring.startRadius / max(1.0, ring.endRadius))
            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = startScale
            scale.toValue = 1.0
            scale.timingFunction = CAMediaTimingFunction(name: .easeOut)

            let lineWidth = CABasicAnimation(keyPath: "lineWidth")
            lineWidth.fromValue = ring.lineWidth * 1.4
            lineWidth.toValue = 1.0
            lineWidth.timingFunction = CAMediaTimingFunction(name: .easeOut)

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, 0.88, 0.58, 0.0]
            opacity.keyTimes = [0.0, 0.10, 0.55, 1.0]

            layer.add(makeGroup([scale, lineWidth, opacity], duration: ring.duration, beginTime: baseTime + ring.delay),
                      forKey: "pulseRing")
            layers.append(layer)
        }

        for spark in scene.sparks {
            let s = CGFloat(spark.size)
            let layer = CAShapeLayer()
            layer.bounds = CGRect(x: 0, y: 0, width: s * 2, height: s * 2)
            layer.position = spark.start
            layer.path = starPath(points: 4, outerRadius: s, innerRatio: 0.34)
            layer.fillColor = cgColor(lighter(spark.color, by: 0.25))
            layer.shadowColor = cgColor(spark.color)
            layer.shadowRadius = 4
            layer.shadowOpacity = 0.85
            layer.shadowOffset = .zero
            layer.opacity = 0

            let pos = CABasicAnimation(keyPath: "position")
            pos.fromValue = NSValue(point: spark.start)
            pos.toValue = NSValue(point: spark.end)
            pos.timingFunction = CAMediaTimingFunction(name: .easeOut)

            let scale = CAKeyframeAnimation(keyPath: "transform.scale")
            scale.values = [0.3, 1.15, 0.75, 0.2]
            scale.keyTimes = [0.0, 0.20, 0.70, 1.0]

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, 1.0, 0.85, 0.0]
            opacity.keyTimes = [0.0, 0.12, 0.68, 1.0]

            layer.add(makeGroup([pos, scale, opacity], duration: spark.duration, beginTime: baseTime + spark.delay),
                      forKey: "pulseSpark")
            layers.append(layer)
        }

        return layers
    }

    // MARK: - 9. Streamers

    private func makeStreamersLayers(for scene: StreamersScene, baseTime: CFTimeInterval) -> [CALayer] {
        var layers: [CALayer] = []

        for ribbon in scene.ribbons {
            let layer = CAShapeLayer()
            layer.path = smoothPolylinePath(through: ribbon.points)
            layer.fillColor = nil
            layer.strokeColor = cgColor(ribbon.color)
            layer.lineWidth = CGFloat(ribbon.lineWidth)
            layer.lineCap = .round
            layer.lineJoin = .round
            layer.shadowColor = NSColor.black.cgColor
            layer.shadowRadius = 2
            layer.shadowOpacity = 0.18
            layer.shadowOffset = CGSize(width: 0, height: -1)
            layer.strokeStart = 0
            layer.strokeEnd = 0
            layer.opacity = 0

            let strokeEnd = CAKeyframeAnimation(keyPath: "strokeEnd")
            strokeEnd.values = [0.0, 1.0, 1.0]
            strokeEnd.keyTimes = [0.0, 0.36, 1.0]
            strokeEnd.timingFunctions = [
                CAMediaTimingFunction(name: .easeOut),
                CAMediaTimingFunction(name: .linear),
            ]

            let strokeStart = CAKeyframeAnimation(keyPath: "strokeStart")
            strokeStart.values = [0.0, 0.0, 0.88]
            strokeStart.keyTimes = [0.0, 0.30, 1.0]
            strokeStart.timingFunctions = [
                CAMediaTimingFunction(name: .linear),
                CAMediaTimingFunction(name: .easeInEaseOut),
            ]

            let drop = CAKeyframeAnimation(keyPath: "transform.translation.y")
            drop.values = [0.0, 0.0, -ribbon.dropDistance]
            drop.keyTimes = [0.0, 0.25, 1.0]
            drop.timingFunctions = [
                CAMediaTimingFunction(name: .linear),
                CAMediaTimingFunction(name: .easeIn),
            ]

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, 1.0, 1.0, 0.0]
            opacity.keyTimes = [0.0, 0.04, 0.78, 1.0]

            layer.add(makeGroup([strokeEnd, strokeStart, drop, opacity],
                                duration: ribbon.duration,
                                beginTime: baseTime + ribbon.delay),
                      forKey: "streamerRibbon")
            layers.append(layer)
        }

        for dot in scene.dots {
            let s = CGFloat(dot.size)
            let layer = CALayer()
            layer.bounds = CGRect(x: 0, y: 0, width: s, height: s)
            layer.cornerRadius = s / 2
            layer.position = dot.start
            layer.backgroundColor = cgColor(dot.color)
            layer.opacity = 0

            let pos = CAKeyframeAnimation(keyPath: "position")
            pos.values = [NSValue(point: dot.start), NSValue(point: dot.peak), NSValue(point: dot.end)]
            pos.keyTimes = [0.0, 0.42, 1.0]
            pos.timingFunctions = [
                CAMediaTimingFunction(name: .easeOut),
                CAMediaTimingFunction(name: .easeIn),
            ]

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, 1.0, 1.0, 0.0]
            opacity.keyTimes = [0.0, 0.06, 0.72, 1.0]

            layer.add(makeGroup([pos, opacity], duration: dot.duration, beginTime: baseTime + dot.delay),
                      forKey: "streamerDot")
            layers.append(layer)
        }

        return layers
    }

    // MARK: - 10. Bouncy Balls

    private func makeBouncyBallsLayers(for scene: BouncyBallsScene, baseTime: CFTimeInterval) -> [CALayer] {
        var layers: [CALayer] = []

        for ball in scene.balls {
            let d = CGFloat(ball.radius * 2)
            let wrapper = CALayer()
            wrapper.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            wrapper.cornerRadius = d / 2
            wrapper.masksToBounds = true
            wrapper.position = ball.positions.first ?? .zero
            wrapper.backgroundColor = cgColor(ball.color)
            wrapper.borderWidth = 1.6
            wrapper.borderColor = cgColor(darker(ball.color, by: 0.24), alpha: 0.90)
            wrapper.opacity = 0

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
            shine.bounds = CGRect(x: 0, y: 0, width: d * 0.30, height: d * 0.18)
            shine.cornerRadius = d * 0.09
            shine.position = CGPoint(x: d * 0.34, y: d * 0.72)
            shine.transform = CATransform3DMakeRotation(0.45, 0, 0, 1)
            shine.backgroundColor = NSColor.white.withAlphaComponent(0.58).cgColor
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
            pos.calculationMode = .linear

            var animations: [CAAnimation] = [pos]

            // Add subtle squash-and-stretch at each floor impact.
            if !ball.bounceFractions.isEmpty {
                var keyTimes: [NSNumber] = [0.0]
                var scaleXs: [Double] = [1.0]
                var scaleYs: [Double] = [1.0]
                for frac in ball.bounceFractions {
                    let pre = max(0.01, frac - 0.025)
                    let post = min(0.99, frac + 0.045)
                    if pre > keyTimes.last!.doubleValue {
                        keyTimes.append(NSNumber(value: pre))
                        scaleXs.append(0.95)
                        scaleYs.append(1.06)
                    }
                    if frac > keyTimes.last!.doubleValue {
                        keyTimes.append(NSNumber(value: frac))
                        scaleXs.append(1.24)
                        scaleYs.append(0.76)
                    }
                    if post > keyTimes.last!.doubleValue {
                        keyTimes.append(NSNumber(value: post))
                        scaleXs.append(1.0)
                        scaleYs.append(1.0)
                    }
                }
                if keyTimes.last!.doubleValue < 1.0 {
                    keyTimes.append(1.0)
                    scaleXs.append(1.0)
                    scaleYs.append(1.0)
                }
                let sx = CAKeyframeAnimation(keyPath: "transform.scale.x")
                sx.values = scaleXs
                sx.keyTimes = keyTimes
                let sy = CAKeyframeAnimation(keyPath: "transform.scale.y")
                sy.values = scaleYs
                sy.keyTimes = keyTimes
                animations.append(sx)
                animations.append(sy)
            }

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, 1.0, 1.0, 0.0]
            opacity.keyTimes = [0.0, 0.04, NSNumber(value: ball.fadeStartFraction), 1.0]
            animations.append(opacity)

            wrapper.add(makeGroup(animations, duration: ball.duration, beginTime: baseTime + ball.delay),
                        forKey: "bouncyBall")
            layers.append(wrapper)
        }

        return layers
    }

    // MARK: - 11. Sakura Petals

    private func makeSakuraPetalsLayers(for scene: SakuraPetalsScene, baseTime: CFTimeInterval) -> [CALayer] {
        var layers: [CALayer] = []

        for petal in scene.petals {
            let layer = CAShapeLayer()
            layer.bounds = CGRect(origin: .zero, size: petal.size)
            layer.position = petal.positions.first ?? .zero
            layer.path = sakuraPetalPath(size: petal.size)
            layer.fillColor = cgColor(petal.color, alpha: 0.94)
            layer.strokeColor = cgColor(darker(petal.color, by: 0.16), alpha: 0.65)
            layer.lineWidth = 0.8
            layer.opacity = 0

            let pos = CAKeyframeAnimation(keyPath: "position")
            pos.values = petal.positions.map { NSValue(point: $0) }
            pos.calculationMode = .linear

            let tumble = CAKeyframeAnimation(keyPath: "transform")
            tumble.values = make3DTumbleKeyframes(
                duration: petal.duration,
                initialAngles: petal.initialAngles,
                angularVelocity: petal.angularVelocity
            )
            tumble.calculationMode = .linear

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, 0.96, 0.96, 0.0]
            opacity.keyTimes = [0.0, 0.08, NSNumber(value: petal.fadeStartFraction), 1.0]

            layer.add(makeGroup([pos, tumble, opacity], duration: petal.duration, beginTime: baseTime + petal.delay),
                      forKey: "sakuraPetal")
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

    private func balloonBodyPath(in rect: CGRect) -> CGPath {
        let w = rect.width
        let h = rect.height
        let cx = rect.midX
        let top = rect.maxY
        let bottom = rect.minY
        let path = CGMutablePath()
        path.move(to: CGPoint(x: cx, y: bottom))
        path.addCurve(
            to: CGPoint(x: rect.minX, y: bottom + h * 0.60),
            control1: CGPoint(x: cx - w * 0.24, y: bottom + h * 0.14),
            control2: CGPoint(x: rect.minX, y: bottom + h * 0.36)
        )
        path.addCurve(
            to: CGPoint(x: cx, y: top),
            control1: CGPoint(x: rect.minX, y: bottom + h * 0.86),
            control2: CGPoint(x: cx - w * 0.28, y: top)
        )
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: bottom + h * 0.60),
            control1: CGPoint(x: cx + w * 0.28, y: top),
            control2: CGPoint(x: rect.maxX, y: bottom + h * 0.86)
        )
        path.addCurve(
            to: CGPoint(x: cx, y: bottom),
            control1: CGPoint(x: rect.maxX, y: bottom + h * 0.36),
            control2: CGPoint(x: cx + w * 0.24, y: bottom + h * 0.14)
        )
        path.closeSubpath()
        return path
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

    private func smoothPolylinePath(through points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 1 else { return path }
        if points.count == 2 {
            path.addLine(to: points[1])
            return path
        }
        for i in 1..<(points.count - 1) {
            let mid = CGPoint(
                x: (points[i].x + points[i + 1].x) * 0.5,
                y: (points[i].y + points[i + 1].y) * 0.5
            )
            path.addQuadCurve(to: mid, control: points[i])
        }
        path.addLine(to: points[points.count - 1])
        return path
    }
}
