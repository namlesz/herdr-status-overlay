import AppKit
import OverlayCore
import QuartzCore

/// Dedicated click-through full-screen panel that plays a GPU-composited CoreAnimation confetti cannon burst.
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

    /// Launches a dual bottom-corner cannon burst on `screen` (never steals focus or intercepts input).
    func fire(on screen: NSScreen?) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let target = screen ?? Self.focusedScreen(fallback: nil) else { return }

        dismiss()

        let frame = target.frame
        let particles = ConfettiBurstSpec.makeParticles(in: frame.size)
        guard !particles.isEmpty else { return }

        panel.setFrame(frame, display: false)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let localBounds = CGRect(origin: .zero, size: frame.size)
        panel.contentView?.frame = localBounds
        stageLayer.frame = localBounds
        CATransaction.commit()

        let now = CACurrentMediaTime()
        for particle in particles {
            let piece = makeLayer(for: particle, baseTime: now)
            stageLayer.addSublayer(piece)
        }

        panel.orderFrontRegardless()

        let total = ConfettiBurstSpec.totalDuration(of: particles) + 0.15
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

    private func makeLayer(for particle: ConfettiParticle, baseTime: CFTimeInterval) -> CALayer {
        let layer = CALayer()
        layer.bounds = CGRect(origin: .zero, size: particle.size)
        layer.position = particle.positions.first ?? .zero
        layer.backgroundColor = NSColor(
            srgbRed: particle.color.red,
            green: particle.color.green,
            blue: particle.color.blue,
            alpha: 1
        ).cgColor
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
        transformAnimation.values = makeTransformKeyframes(for: particle)
        transformAnimation.calculationMode = .linear

        let opacityAnimation = CAKeyframeAnimation(keyPath: "opacity")
        opacityAnimation.values = [0.0, 1.0, 1.0, 0.0]
        opacityAnimation.keyTimes = [0.0, 0.04, NSNumber(value: particle.fadeStartFraction), 1.0]

        let group = CAAnimationGroup()
        group.animations = [positionAnimation, transformAnimation, opacityAnimation]
        group.duration = particle.duration
        group.beginTime = baseTime + particle.delay
        group.isRemovedOnCompletion = false
        group.fillMode = .both
        layer.add(group, forKey: "confettiBurst")
        return layer
    }

    private func makeTransformKeyframes(for particle: ConfettiParticle) -> [NSValue] {
        let count = Self.transformSampleCount
        let lastStep = Double(count - 1)
        var values: [NSValue] = []
        values.reserveCapacity(count)
        for step in 0..<count {
            let t = particle.duration * (Double(step) / lastStep)
            let rx = particle.initialAngles.x + particle.angularVelocity.x * t
            let ry = particle.initialAngles.y + particle.angularVelocity.y * t
            let rz = particle.initialAngles.z + particle.angularVelocity.z * t
            var transform = CATransform3DIdentity
            transform = CATransform3DRotate(transform, CGFloat(rz), 0, 0, 1)
            transform = CATransform3DRotate(transform, CGFloat(rx), 1, 0, 0)
            transform = CATransform3DRotate(transform, CGFloat(ry), 0, 1, 0)
            values.append(NSValue(caTransform3D: transform))
        }
        return values
    }
}
