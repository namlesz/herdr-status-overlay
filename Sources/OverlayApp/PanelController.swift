import AppKit
import ImageIO
import OverlayCore
import QuartzCore


private final class OverlayPanel: NSPanel {
    var onCommandClick: (() -> Void)?
    private var cmdClick: (start: NSPoint, row: ClickableRow?, cancelled: Bool)?

    private func commandRow(at point: NSPoint) -> ClickableRow? {
        guard let row = contentView?.hitTest(point) as? ClickableRow, row.onCopyLink != nil else { return nil }
        return row
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .flagsChanged:
            commandRow(at: mouseLocationOutsideOfEventStream)?.showCopyHint(event.modifierFlags.contains(.command))
        case .leftMouseDown where event.modifierFlags.contains(.command):
            if contentView?.bounds.contains(event.locationInWindow) == true {
                cmdClick = (event.locationInWindow, commandRow(at: event.locationInWindow), false)
                return
            }
        case .leftMouseDragged where cmdClick != nil:
            if var state = cmdClick, !state.cancelled {
                let dx = event.locationInWindow.x - state.start.x
                let dy = event.locationInWindow.y - state.start.y
                if dx * dx + dy * dy >= 16 {
                    state.cancelled = true
                    cmdClick = state
                }
            }
            return
        case .leftMouseUp where cmdClick != nil:
            let state = cmdClick!
            cmdClick = nil
            if !state.cancelled, contentView?.bounds.contains(event.locationInWindow) == true {
                guard state.row === commandRow(at: event.locationInWindow) else { return }
                if let row = state.row { row.onCopyLink?() } else { onCommandClick?() }
            }
            return
        case .rightMouseDown, .otherMouseDown:
            cmdClick = nil
        default:
            break
        }
        super.sendEvent(event)
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class HoverTrackingView: NSView {
    var onHoverChange: (() -> Void)?
    var onHoverMove: (() -> Void)?
    var onContextMenu: (() -> NSMenu?)?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { onHoverChange?() }
    override func mouseExited(with event: NSEvent) { onHoverChange?() }
    override func mouseMoved(with event: NSEvent) { onHoverMove?() }
    override func menu(for event: NSEvent) -> NSMenu? { onContextMenu?() }
}

/// Non-interactive edge indicators showing when the expanded list can scroll further.
private final class ScrollOverflowView: NSView {
    private let topFade = CAGradientLayer()
    private let bottomFade = CAGradientLayer()
    private var showTop = false
    private var showBottom = false
    private var reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        topFade.startPoint = CGPoint(x: 0.5, y: 0)
        topFade.endPoint = CGPoint(x: 0.5, y: 1)
        topFade.opacity = 0
        bottomFade.startPoint = CGPoint(x: 0.5, y: 0)
        bottomFade.endPoint = CGPoint(x: 0.5, y: 1)
        bottomFade.opacity = 0
        layer?.addSublayer(topFade)
        layer?.addSublayer(bottomFade)
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setReduceTransparency(_ enabled: Bool) {
        reduceTransparency = enabled
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyColors()
        layoutFades()
        CATransaction.commit()
    }

    func update(showTop: Bool, showBottom: Bool) {
        self.showTop = showTop
        self.showBottom = showBottom
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutFades()
        topFade.opacity = showTop ? 1 : 0
        bottomFade.opacity = showBottom ? 1 : 0
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutFades()
        CATransaction.commit()
    }

    private func applyColors() {
        if reduceTransparency {
            let solid = NSColor(srgbRed: 0.34, green: 0.36, blue: 0.40, alpha: 1).cgColor
            topFade.colors = [solid, solid]
            bottomFade.colors = [solid, solid]
        } else {
            let edge = NSColor(srgbRed: 0.06, green: 0.07, blue: 0.09, alpha: 0.72).cgColor
            let clear = NSColor(srgbRed: 0.06, green: 0.07, blue: 0.09, alpha: 0).cgColor
            topFade.colors = [clear, edge]
            bottomFade.colors = [edge, clear]
        }
    }

    private func layoutFades() {
        let fadeHeight: CGFloat = reduceTransparency ? 2 : 18
        topFade.frame = CGRect(x: 0, y: max(0, bounds.height - fadeHeight), width: bounds.width, height: fadeHeight)
        bottomFade.frame = CGRect(x: 0, y: 0, width: bounds.width, height: fadeHeight)
    }
}
/// Illustrated dog frames, decoded lazily on demand with a bounded LRU cache so RAM stays low.
private enum DogArt {
    private static let maxCachedFrames = 48
    private static var cache: [String: NSImage] = [:]
    private static var order: [String] = []
    private static var missing: Set<String> = []

    static func image(for frame: MascotFrame) -> NSImage? {
        image(named: frame.resourceName)
    }

    static func stairsImage(for stairs: AutoHideStairs, progress: CGFloat) -> NSImage? {
        image(named: stairs.frameNames[stairs.frameIndex(at: progress)])
    }

    private static func image(named name: String) -> NSImage? {
        if let cached = cache[name] {
            if let idx = order.firstIndex(of: name) {
                order.remove(at: idx)
                order.append(name)
            }
            return cached
        }
        guard !missing.contains(name) else { return nil }
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let url = Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "Dog"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(source, 0, options) else {
            missing.insert(name)
            NSLog("Herdr Status Overlay: missing dog frame %@", name)
            return nil
        }
        let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        cache[name] = img
        order.append(name)
        while order.count > maxCachedFrames {
            let evicted = order.removeFirst()
            cache.removeValue(forKey: evicted)
        }
        return img
    }
}

enum AutoHideStairs: CaseIterable {
    case leaving, returning

    var duration: TimeInterval { self == .leaving ? 1.2 : 0.48 }
    var frameNames: [String] {
        switch self {
        case .leaving:
            return [
                "stairs-climb-0", "stairs-climb-mid-0", "stairs-climb-1", "stairs-climb-2",
                "stairs-climb-mid-1", "stairs-climb-mid-2", "stairs-climb-3", "stairs-climb-mid-3",
            ]
        case .returning:
            return [
                "stairs-descend-0", "stairs-descend-mid-0", "stairs-descend-1", "stairs-descend-mid-1",
                "stairs-descend-2", "stairs-descend-mid-2", "stairs-descend-mid-3", "stairs-descend-3",
            ]
        }
    }

    func frameIndex(at progress: CGFloat) -> Int {
        let count = frameNames.count
        guard count > 0 else { return 0 }
        guard progress.isFinite else { return progress == .infinity ? count - 1 : 0 }
        let clamped = min(1, max(0, progress))
        return min(count - 1, Int(clamped * CGFloat(count)))
    }
}

private final class DogView: NSView {
    static let side: CGFloat = 96
    private var currentImage: NSImage?
    private var imageKey = ""
    private var lift: CGFloat = 0

    private var sleepPhases: [Double] = []
    var onPet: (() -> Void)?
    var onQuickJump: (() -> Void)?
    var onDragBegin: (() -> Void)?
    var onContextMenu: (() -> NSMenu?)?
    var listCue: String? { didSet { if listCue != oldValue { needsDisplay = true } } }
    private let attentionDot = CALayer()
    private var activeParticles: [CALayer] = []

    func emitHearts(count: Int, celebration: Bool, reduceMotion: Bool) {
        guard !reduceMotion, count > 0 else { return }
        wantsLayer = true
        guard let host = layer, bounds.width > 0, bounds.height > 0 else { return }
        let clamped = min(count, 3)
        let scale = bounds.width / Self.side
        let colors: [NSColor] = celebration
            ? [
                NSColor(srgbRed: 0.98, green: 0.32, blue: 0.42, alpha: 1),
                NSColor(srgbRed: 1.0, green: 0.72, blue: 0.25, alpha: 1),
                NSColor(srgbRed: 1.0, green: 0.48, blue: 0.68, alpha: 1),
            ]
            : [
                NSColor(srgbRed: 0.96, green: 0.26, blue: 0.36, alpha: 1),
                NSColor(srgbRed: 1.0, green: 0.46, blue: 0.56, alpha: 1),
                NSColor(srgbRed: 0.98, green: 0.36, blue: 0.48, alpha: 1),
            ]
        for index in 0..<clamped {
            let particle = CATextLayer()
            let fontSize = (celebration ? 15 : 13) * max(0.75, min(1.6, scale))
            particle.string = celebration && index == 1 ? "★" : "♥"
            particle.font = NSFont.systemFont(ofSize: fontSize, weight: .bold)
            particle.fontSize = fontSize
            particle.alignmentMode = .center
            particle.foregroundColor = colors[index % colors.count].cgColor
            particle.contentsScale = window?.backingScaleFactor ?? 2
            particle.shadowColor = NSColor.black.cgColor
            particle.shadowOpacity = 0.45
            particle.shadowRadius = 2
            particle.shadowOffset = .zero
            let spread = CGFloat(index) - CGFloat(clamped - 1) / 2
            let startX = bounds.midX + spread * (16 * scale)
            let startY = bounds.height * 0.62
            let size = ceil(fontSize * 1.35)
            particle.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            particle.position = CGPoint(x: startX, y: startY)
            particle.opacity = 0
            host.addSublayer(particle)
            activeParticles.append(particle)

            let duration: CFTimeInterval = celebration ? 0.95 : 0.82
            let delay = CFTimeInterval(index) * 0.07
            let rise = (celebration ? 34 : 26) * max(0.7, min(1.5, scale))
            let drift = spread * (12 * scale)

            let posX = CAKeyframeAnimation(keyPath: "position.x")
            posX.values = [startX, startX + drift * 0.5 + 3 * scale, startX + drift]
            posX.keyTimes = [0, 0.5, 1]

            let posY = CABasicAnimation(keyPath: "position.y")
            posY.fromValue = startY
            posY.toValue = startY + rise

            let scaleAnim = CAKeyframeAnimation(keyPath: "transform.scale")
            scaleAnim.values = [0.45, 1.18, 0.9]
            scaleAnim.keyTimes = [0, 0.28, 1]

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, 1.0, 0.92, 0.0]
            opacity.keyTimes = [0, 0.16, 0.68, 1]

            let group = CAAnimationGroup()
            group.animations = [posX, posY, scaleAnim, opacity]
            group.duration = duration
            group.beginTime = CACurrentMediaTime() + delay
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            group.isRemovedOnCompletion = false
            group.fillMode = .forwards

            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self, weak particle] in
                particle?.removeFromSuperlayer()
                self?.activeParticles.removeAll { $0 === particle }
            }
            particle.add(group, forKey: "heartFloat")
            CATransaction.commit()
        }
    }

    func emitPulseCue(color: NSColor, reduceMotion: Bool) {
        guard !reduceMotion else { return }
        wantsLayer = true
        guard let host = layer, bounds.width > 0, bounds.height > 0 else { return }
        let ring = CAShapeLayer()
        let diameter = min(bounds.width, bounds.height) * 0.32
        ring.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        ring.position = CGPoint(x: bounds.midX, y: bounds.midY)
        ring.path = CGPath(ellipseIn: ring.bounds, transform: nil)
        ring.fillColor = nil
        ring.strokeColor = color.cgColor
        ring.lineWidth = 2
        ring.opacity = 0
        host.addSublayer(ring)
        activeParticles.append(ring)

        let scaleAnim = CABasicAnimation(keyPath: "transform.scale")
        scaleAnim.fromValue = 0.7
        scaleAnim.toValue = 2.1

        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [0.0, 0.9, 0.0]
        opacity.keyTimes = [0, 0.25, 1]

        let group = CAAnimationGroup()
        group.animations = [scaleAnim, opacity]
        group.duration = 0.42
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        group.isRemovedOnCompletion = false
        group.fillMode = .forwards

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak ring] in
            ring?.removeFromSuperlayer()
            self?.activeParticles.removeAll { $0 === ring }
        }
        ring.add(group, forKey: "tapRing")
        CATransaction.commit()
    }

    func clearParticles() {
        for particle in activeParticles {
            particle.removeAllAnimations()
            particle.removeFromSuperlayer()
        }
        activeParticles.removeAll()
    }

    func showAttention(_ visible: Bool, towardTop: Bool, reduceMotion: Bool) {
        if attentionDot.superlayer == nil {
            guard visible else { return }
            wantsLayer = true
            attentionDot.opacity = 0
            attentionDot.backgroundColor = NSColor(srgbRed: 0.96, green: 0.85, blue: 0.63, alpha: 1).cgColor
            attentionDot.cornerRadius = 3
            layer?.addSublayer(attentionDot)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        attentionDot.frame = CGRect(x: 5, y: towardTop ? bounds.height - 11 : 5, width: 6, height: 6)
        attentionDot.opacity = visible ? 0.85 : 0
        CATransaction.commit()
        if !visible || reduceMotion {
            attentionDot.removeAnimation(forKey: "attentionPulse")
        } else if attentionDot.animation(forKey: "attentionPulse") == nil {
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 0.35
            pulse.toValue = 0.85
            pulse.duration = 0.6
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            attentionDot.add(pulse, forKey: "attentionPulse")
        }
    }
    private var press: NSEvent?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { press = event }
    override func mouseDragged(with event: NSEvent) {
        guard let start = press else { return }
        let dx = event.locationInWindow.x - start.locationInWindow.x
        let dy = event.locationInWindow.y - start.locationInWindow.y
        guard dx * dx + dy * dy >= 16 else { return }
        press = nil
        guard !start.modifierFlags.contains(.command) else { return }
        onDragBegin?()
        window?.performDrag(with: start)
    }
    override func mouseUp(with event: NSEvent) {
        guard let start = press else { return }
        press = nil
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        if start.modifierFlags.contains(.command) {
            onQuickJump?()
        } else {
            onPet?()
        }
    }
    override func menu(for event: NSEvent) -> NSMenu? { onContextMenu?() }
    override func accessibilityPerformPress() -> Bool {
        guard let onPet else { return false }
        onPet()
        return true
    }
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard let onQuickJump else { return nil }
        return [NSAccessibilityCustomAction(name: "Open priority agent in Herdr") {
            onQuickJump()
            return true
        }]
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            press = nil
            clearParticles()
        }
        super.viewWillMove(toWindow: newWindow)
    }
    var stairs: AutoHideStairs? { didSet { needsDisplay = true } }
    var stairsProgress: CGFloat = 0 { didSet { needsDisplay = true } }

    func show(_ frame: MascotFrame, lift: CGFloat, sleepPhases: [Double]) {
        let key = frame.resourceName
        let keyChanged = key != imageKey
        guard keyChanged || abs(lift - self.lift) > 0.01 || sleepPhases != self.sleepPhases else { return }
        if keyChanged {
            self.currentImage = DogArt.image(for: frame)
            self.imageKey = key
        }
        self.lift = lift
        self.sleepPhases = sleepPhases
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let scale = bounds.width / Self.side
        guard scale > 0 else { return }
        context.saveGState()
        context.scaleBy(x: scale, y: scale)
        defer { context.restoreGState() }
        if let stairs {
            drawStairs(stairs)
            return
        }
        // Inset so the highest hop (5 pt) still fits inside the view.
        currentImage?.draw(in: NSRect(x: 3, y: 1 + lift, width: Self.side - 6, height: Self.side - 6))
        if let listCue {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black
            shadow.shadowBlurRadius = 3
            let color: NSColor = listCue == "♥"
                ? NSColor(srgbRed: 0.96, green: 0.24, blue: 0.32, alpha: 1)
                : .white
            (listCue as NSString).draw(at: NSPoint(x: 2, y: listCue == "↑" ? 70 : 2), withAttributes: [
                .font: NSFont.systemFont(ofSize: 20, weight: .bold), .foregroundColor: color, .shadow: shadow,
            ])
        }
        for phase in sleepPhases {
            let p = CGFloat(phase)
            let text = p < 0.6 ? "z" : "Z"
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
            shadow.shadowBlurRadius = 2
            (text as NSString).draw(at: NSPoint(x: 56 + 17 * p + 3 * sin(p * .pi * 2), y: 48 + 28 * p),
                                   withAttributes: [.font: NSFont.systemFont(ofSize: 10 + 9 * p, weight: .bold),
                                                    .foregroundColor: NSColor(calibratedRed: 0.78, green: 0.88, blue: 1,
                                                                              alpha: sin(p * .pi)),
                                                    .shadow: shadow])
        }
    }

    private func drawStairs(_ stairs: AutoHideStairs) {
        let climb = stairs == .leaving ? stairsProgress : 1 - stairsProgress
        let blend = min(1, climb * 8)
        let sceneOpacity = blend * min(1, (1 - climb) * 8)
        let rect = NSRect(x: 0, y: 0, width: Self.side, height: Self.side)
        currentImage?.draw(in: rect.insetBy(dx: 3, dy: 3), from: .zero,
                           operation: .sourceOver, fraction: 1 - blend)
        DogArt.stairsImage(for: stairs, progress: stairsProgress)?
            .draw(in: rect, from: .zero, operation: .sourceOver, fraction: sceneOpacity)
    }
}



private final class CardBackdropView: NSVisualEffectView {
    static let tailHeight: CGFloat = 9
    private let speechTail: Bool
    private let direction: PanelDirection

    init(speechTail: Bool, reduceTransparency: Bool, direction: PanelDirection) {
        self.speechTail = speechTail
        self.direction = direction
        super.init(frame: .zero)
        material = .hudWindow
        blendingMode = .behindWindow
        wantsLayer = true
        setReduceTransparency(reduceTransparency)
    }

    func setReduceTransparency(_ enabled: Bool) {
        if enabled {
            state = .inactive
            layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.97).cgColor
        } else {
            state = .active
            layer?.backgroundColor = NSColor.clear.cgColor
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

    override func layout() {
        super.layout()
        guard let layer else { return }
        let mask = CAShapeLayer()
        let path = CGMutablePath()
        let tail = speechTail ? Self.tailHeight : 0
        let radius: CGFloat = 10
        // Unflipped layer coordinates: minY is the bottom edge, where the tail points down at the dog.
        let rect = NSRect(x: bounds.minX, y: bounds.minY + tail, width: bounds.width, height: bounds.height - tail)
        if speechTail {
            let mid = bounds.midX
            path.move(to: CGPoint(x: rect.minX + radius, y: rect.minY))
            path.addLine(to: CGPoint(x: mid - 8, y: rect.minY))
            path.addLine(to: CGPoint(x: mid, y: bounds.minY))
            path.addLine(to: CGPoint(x: mid + 8, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.minY))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + radius), control: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
            path.addQuadCurve(to: CGPoint(x: rect.maxX - radius, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
            path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - radius), control: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
            path.addQuadCurve(to: CGPoint(x: rect.minX + radius, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
            path.closeSubpath()
        } else {
            path.addRoundedRect(in: bounds, cornerWidth: radius, cornerHeight: radius)
        }
        var transform = CGAffineTransform(a: 1, b: 0, c: 0, d: direction.extendsUp ? 1 : -1,
                                          tx: 0, ty: direction.extendsUp ? 0 : bounds.height)
        mask.path = path.copy(using: &transform)
        layer.mask = mask
    }
}
/// The panel never becomes key, so AppKit skips cursor rects and cursorUpdate;
/// only enter/exit events arrive, so they switch the cursor.
private func trackPointingHand(_ view: NSView) {
    for area in view.trackingAreas where area.userInfo?["pointingHand"] != nil { view.removeTrackingArea(area) }
    view.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                        owner: view, userInfo: ["pointingHand": true]))
}

/// Compact badge container that forwards right-click context menus.
private final class CompactBadgeView: NSStackView {
    var onContextMenu: (() -> NSMenu?)?
    override func menu(for event: NSEvent) -> NSMenu? { onContextMenu?() }
}

/// Agent row that reacts to a click without dragging the panel or needing it to be key first.
private final class ClickableRow: NSStackView {
    private(set) var hovered = false
    private var blockedAccentVisible = false
    private var focusingActive = false
    var onClick: (() -> Void)?
    var onCopyLink: (() -> Void)?
    var copyHint: ((Bool) -> Void)?

    func showCopyHint(_ active: Bool) { copyHint?(active && hovered) }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard let onCopyLink else { return nil }
        return [NSAccessibilityCustomAction(name: "Copy merge request link") {
            onCopyLink()
            return true
        }]
    }
    var onContextMenu: (() -> NSMenu?)?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// The whole row, labels and icons included, takes the click.
    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() }
    }
    override func accessibilityPerformPress() -> Bool {
        guard let onClick else { return false }
        onClick()
        return true
    }
    override func menu(for event: NSEvent) -> NSMenu? { onContextMenu?() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackPointingHand(self)
    }
    override func mouseEntered(with event: NSEvent) {
        hovered = true
        showCopyHint(event.modifierFlags.contains(.command))
        NSCursor.pointingHand.set()
        showHighlight(true)
    }
    override func mouseExited(with event: NSEvent) {
        hovered = false
        showCopyHint(false)
        NSCursor.arrow.set()
        showHighlight(false)
    }

    override func layout() {
        super.layout()
        if hovered { showHighlight(true) }
        if blockedAccentVisible { layoutBlockedLayers() }
        if focusingActive || focusLayer.superlayer != nil { layoutFocusLayer() }
    }

    /// Soft backdrop under the hovered row, slightly wider than its content; rows sit on dark cards.
    /// Kept strictly at sublayer index 0 so hover highlight layout remains deterministic.
    private let highlight: CALayer = {
        let layer = CALayer()
        layer.cornerRadius = 6
        layer.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        layer.opacity = 0
        return layer
    }()

    private let blockedFill: CALayer = {
        let layer = CALayer()
        layer.cornerRadius = 6
        layer.backgroundColor = NSColor.systemYellow.withAlphaComponent(0.11).cgColor
        layer.opacity = 0
        return layer
    }()

    private let blockedBar: CALayer = {
        let layer = CALayer()
        layer.cornerRadius = 1.25
        layer.backgroundColor = NSColor.systemYellow.withAlphaComponent(0.85).cgColor
        layer.opacity = 0
        return layer
    }()

    private let focusLayer: CALayer = {
        let layer = CALayer()
        layer.cornerRadius = 6
        layer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.24).cgColor
        layer.opacity = 0
        return layer
    }()

    private func ensureHighlightAtIndexZero() {
        wantsLayer = true
        if highlight.superlayer == nil { layer?.insertSublayer(highlight, at: 0) }
    }

    private func showHighlight(_ visible: Bool) {
        ensureHighlightAtIndexZero()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        highlight.frame = bounds.insetBy(dx: -6, dy: -2)
        CATransaction.commit()
        // Implicit animation fades the backdrop in and out.
        highlight.opacity = visible ? 1 : 0
    }

    func setBlockedAccent(_ visible: Bool, color: NSColor = .systemYellow) {
        blockedAccentVisible = visible
        guard visible || blockedFill.superlayer != nil else { return }
        ensureHighlightAtIndexZero()
        blockedFill.backgroundColor = color.withAlphaComponent(0.11).cgColor
        blockedBar.backgroundColor = color.withAlphaComponent(0.85).cgColor
        if blockedFill.superlayer == nil { layer?.insertSublayer(blockedFill, above: highlight) }
        if blockedBar.superlayer == nil { layer?.insertSublayer(blockedBar, above: blockedFill) }
        layoutBlockedLayers()
        blockedFill.opacity = visible ? 1 : 0
        blockedBar.opacity = visible ? 1 : 0
    }

    private func layoutBlockedLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let box = bounds.insetBy(dx: -6, dy: -2)
        blockedFill.frame = box
        blockedBar.frame = CGRect(x: box.minX + 1, y: box.minY + 3, width: 2.5, height: max(0, box.height - 6))
        CATransaction.commit()
    }

    func setFocusing(_ active: Bool, reduceMotion: Bool) {
        focusingActive = active
        guard active || focusLayer.superlayer != nil else { return }
        ensureHighlightAtIndexZero()
        if focusLayer.superlayer == nil {
            let anchor = blockedBar.superlayer != nil ? blockedBar : highlight
            layer?.insertSublayer(focusLayer, above: anchor)
        }
        focusLayer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.24).cgColor
        layoutFocusLayer()
        focusLayer.removeAnimation(forKey: "focusPulse")
        if active {
            if reduceMotion {
                focusLayer.opacity = 0.85
            } else {
                focusLayer.opacity = 0.9
                let pulse = CABasicAnimation(keyPath: "opacity")
                pulse.fromValue = 0.35
                pulse.toValue = 0.95
                pulse.duration = 0.5
                pulse.autoreverses = true
                pulse.repeatCount = .infinity
                focusLayer.add(pulse, forKey: "focusPulse")
            }
        } else {
            focusLayer.opacity = 0
        }
    }

    func flashFocusError(reduceMotion: Bool) {
        ensureHighlightAtIndexZero()
        if focusLayer.superlayer == nil {
            let anchor = blockedBar.superlayer != nil ? blockedBar : highlight
            layer?.insertSublayer(focusLayer, above: anchor)
        }
        focusLayer.removeAnimation(forKey: "focusPulse")
        focusLayer.backgroundColor = NSColor.systemRed.withAlphaComponent(0.28).cgColor
        layoutFocusLayer()
        if reduceMotion {
            focusLayer.opacity = 0
            return
        }
        let flash = CAKeyframeAnimation(keyPath: "opacity")
        flash.values = [0.0, 1.0, 0.0]
        flash.keyTimes = [0, 0.2, 1]
        flash.duration = 0.45
        focusLayer.opacity = 0
        focusLayer.add(flash, forKey: "focusError")
    }

    private func layoutFocusLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        focusLayer.frame = bounds.insetBy(dx: -6, dy: -2)
        CATransaction.commit()
    }
}

/// Chevron toggle that shows the hand like the clickable rows and brightens on hover.
private final class PointerButton: NSButton {
    private(set) var hovered = false
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackPointingHand(self)
    }
    override func mouseEntered(with event: NSEvent) {
        hovered = true
        NSCursor.pointingHand.set()
        contentTintColor = .labelColor
        super.mouseEntered(with: event)
    }
    override func mouseExited(with event: NSEvent) {
        hovered = false
        NSCursor.arrow.set()
        contentTintColor = .secondaryLabelColor
        super.mouseExited(with: event)
    }
}

final class PanelController: NSObject, NSWindowDelegate {
    private static let width: CGFloat = 420
    private static let margin: CGFloat = 16
    /// Band under the scrolling cards sized for the mascot scene.
    private var mascotSide: CGFloat = DogView.side
    private var mascotFooter: CGFloat { mascotSide + 4 }

    private let panel: OverlayPanel
    private let scroll = NSScrollView()
    private let scrollOverflow = ScrollOverflowView()
    private let stack = NSStackView()
    private let stateFile: URL
    private let canSaveState: Bool
    private var state: PanelState
    private var rendered: [SectionView]?
    private var mrSnapshot: MergeRequestSnapshot = .disabled
    private var sectionCards: [String: NSStackView] = [:]
    private var mrCard: NSStackView?
    private var rowViews: [String: [AgentKey: ClickableRow]] = [:]
    private var focusingKey: AgentKey?
    private let dog = DogView(frame: NSRect(x: 0, y: 0, width: DogView.side, height: DogView.side))
    private var compactBadge: NSStackView?
    private weak var compactBadgeSpinner: CAShapeLayer?
    private var animationTimer: Timer?
    private var celebrationTimer: Timer?
    private var confettiTrigger = ConfettiTrigger()
    private var celebrationPicker = CelebrationPicker()
    private let confetti = ConfettiOverlay()
    private var hover = AutoHideHover()
    private var hoverTimer: Timer?
    private var idleHideTimer: Timer?
    private var idleHidden = false
    private var stairsTimer: Timer?
    private var hoverMonitors: [Any] = []
    private var dragEndMonitors: [Any] = []
    private var compact: Bool { state.showsCompact(hovered: hover.expanded) }
    private var mood: MascotMood?
    private var listHovered = false
    private var isDraggingDog = false
    private var hoverFrame: MascotFrame? {
        mood.flatMap { MascotAnimation.hoverFrame(for: $0, pointerInside: listHovered) }
    }
    private var moodElapsed: TimeInterval = 0
    private var activityElapsed: TimeInterval = 0
    private var lastTickAt: TimeInterval = ProcessInfo.processInfo.systemUptime
    private var workActivity = MascotActivity.allCases.randomElement()!
    private var pairAnimation = MascotPairAnimation()
    private var pairEntryGate = PairEntryGate()
    private var petCombo = PetComboTracker()
    private var flipStartedAt: TimeInterval?
    private var reactionTimer: Timer?
    private var reaction: (kind: MascotReaction, startedAt: TimeInterval, cueOnly: Bool)?
    private var mascotCornerConstraints: [NSLayoutConstraint] = []
    private var scrollBottom: NSLayoutConstraint!
    private var scrollTop: NSLayoutConstraint!
    private var dogWidthConstraint: NSLayoutConstraint!
    private var dogHeightConstraint: NSLayoutConstraint!

    private var adjustingFrame = false
    private var contentWidth: CGFloat = PanelController.width
    /// Called on the main thread when the user clicks an agent row.
    var onSelect: ((RowView) -> Void)?
    /// Called on the main thread when the user clicks an MR row to dismiss that revision until its next change.
    var onDismissMR: ((String, String) -> Void)?
    var mrLinkForItem: ((MergeRequestAttention) -> String?)?
    var mrPasteboard: NSPasteboard = .general
    /// Command-click outside linked MR rows focuses the highest-priority agent, or activates Herdr if idle.
    var onQuickJump: ((RowView?) -> Void)?
    /// Builds a right-click context menu for the mascot, compact badge, and panel.
    var contextMenuProvider: (() -> NSMenu)?
    /// Notifies the host app when panel preferences change (e.g. auto-direction quadrant switch).
    var onStateChange: (() -> Void)?

    init(stateFile: URL) {
        self.stateFile = stateFile
        do {
            state = try JSONDecoder().decode(PanelState.self, from: Data(contentsOf: stateFile))
            canSaveState = !state.hasUnsupportedDirection
            if !canSaveState {
                NSLog("Herdr Status Overlay: unsupported panel direction in %@; settings will not be saved this session", stateFile.path)
            }
        } catch CocoaError.fileReadNoSuchFile {
            state = PanelState()
            canSaveState = true
        } catch {
            state = PanelState()
            canSaveState = false
            NSLog("Herdr Status Overlay: could not read %@; settings will not be saved this session: %@",
                  stateFile.path, String(describing: error))
        }
        panel = OverlayPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 120),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        configurePanel()
        // Restore placement only after applying the saved mode's actual dimensions.
        rebuildContent()
        placeFromState()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification,
                                               object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(scrollBoundsChanged),
                                               name: NSView.boundsDidChangeNotification,
                                               object: scroll.contentView)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(accessibilityDisplayChanged),
                                                          name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                                                          object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activeSpaceChanged),
                                                          name: NSWorkspace.activeSpaceDidChangeNotification,
                                                          object: nil)
    }

    deinit {
        reactionTimer?.invalidate()
        hoverTimer?.invalidate()
        idleHideTimer?.invalidate()
        stairsTimer?.invalidate()
        animationTimer?.invalidate()
        celebrationTimer?.invalidate()
        confetti.dismiss()
        hoverMonitors.forEach { NSEvent.removeMonitor($0) }
        dragEndMonitors.forEach { NSEvent.removeMonitor($0) }
    }

    /// User preference, independent of automatic hiding when no cards are available.
    var isVisibilityEnabled: Bool { state.visible }

    var isAutoHideEnabled: Bool { state.autoHide }
    var isAutoDirectionEnabled: Bool { state.autoDirection }
    var isConfettiOnCompleteEnabled: Bool { state.confettiOnComplete }
    var celebrationEffect: CelebrationSelection { state.celebrationEffect }
    var direction: PanelDirection { state.direction }

    func setDirection(_ direction: PanelDirection) {
        let modeChanged = state.autoDirection
        state.autoDirection = false
        guard direction != state.direction else {
            if modeChanged {
                saveState()
                onStateChange?()
            }
            return
        }
        guard let screen = currentScreen else { return }
        applyDirection(direction, in: screen, save: true)
    }

    func setAutoDirection(_ enabled: Bool) {
        guard enabled != state.autoDirection else { return }
        state.autoDirection = enabled
        if enabled, let screen = currentScreen {
            _ = applyAutoDirectionIfNeeded(in: screen)
        }
        saveState()
        onStateChange?()
    }

    private func applyDirection(_ direction: PanelDirection, in screen: NSScreen, save: Bool) {
        let dogRect = PanelGeometry.anchoredFrame(size: restingSize(in: screen.visibleFrame),
                                                  of: panel.frame, direction: state.direction)
        state.direction = direction
        adjustingFrame = true
        panel.setFrame(PanelGeometry.anchoredFrame(size: panel.frame.size, of: dogRect, direction: direction), display: false)
        adjustingFrame = false
        rebuildContent()
        recordPosition()
        if save { saveState() }
        onStateChange?()
    }

    @discardableResult
    private func applyAutoDirectionIfNeeded(in screen: NSScreen) -> Bool {
        guard state.autoDirection else { return false }
        let dogRect = PanelGeometry.anchoredFrame(size: restingSize(in: screen.visibleFrame),
                                                  of: panel.frame, direction: state.direction)
        let next = PanelGeometry.automaticDirection(for: dogRect, in: screen.visibleFrame)
        guard next != state.direction else { return false }
        applyDirection(next, in: screen, save: false)
        return true
    }

    var dogScalePercent: Int { state.dogScalePercent }

    func setDogScalePercent(_ percent: Int, save: Bool = true) {
        guard PanelState.dogScalePercentRange.contains(percent), percent != state.dogScalePercent else { return }
        state.dogScalePercent = percent
        if let screen = currentScreen {
            if updateMascotSize(for: screen.visibleFrame) { rebuildContent() }
            resize(to: screen)
            recordPosition()
        }
        if save { saveState() }
    }

    var badgeOpacityPercent: Int { state.badgeOpacityPercent }

    func setBadgeOpacityPercent(_ percent: Int, save: Bool = true) {
        guard PanelState.badgeOpacityPercentRange.contains(percent), percent != state.badgeOpacityPercent else { return }
        state.badgeOpacityPercent = percent
        updateCompactBadgeBackground()
        if save { saveState() }
    }

    func setFocusing(_ key: AgentKey?) {
        guard key != focusingKey else { return }
        let previous = focusingKey
        focusingKey = key
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if let previous {
            for rows in rowViews.values {
                rows[previous]?.setFocusing(false, reduceMotion: reduceMotion)
            }
        }
        if let key {
            for rows in rowViews.values {
                rows[key]?.setFocusing(true, reduceMotion: reduceMotion)
            }
        }
    }

    func flashFocusFailure(for key: AgentKey) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for rows in rowViews.values {
            rows[key]?.flashFocusError(reduceMotion: reduceMotion)
        }
    }

    func setAutoHide(_ enabled: Bool) {
        state.autoHide = enabled
        hover = AutoHideHover()
        rebuildContent()
        updateHoverMonitoring()
        recordPosition()
        saveState()
    }

    func setConfettiOnComplete(_ enabled: Bool, preview: Bool = false) {
        let next: CelebrationSelection = enabled
            ? (state.celebrationEffect.isEnabled ? state.celebrationEffect : .random)
            : .off
        setCelebrationEffect(next, preview: preview)
    }

    func setCelebrationEffect(_ selection: CelebrationSelection, preview: Bool = false) {
        state.celebrationEffect = selection
        confettiTrigger.resetSeen(from: rendered ?? [])
        saveState()
        if !selection.isEnabled {
            confetti.dismiss()
        } else if preview {
            fireCelebration()
        }
    }

    private func fireCelebration() {
        guard let effect = celebrationPicker.pick(for: state.celebrationEffect),
              let screen = ConfettiOverlay.focusedScreen(fallback: currentScreen) else { return }
        confetti.fire(effect: effect, on: screen, origin: mascotOrigin(on: screen))
    }

    private func mascotOrigin(on screen: NSScreen) -> CGPoint? {
        guard panel.isVisible else { return nil }
        let dogFrameOnScreen = panel.convertToScreen(dog.convert(dog.bounds, to: nil))
        let center = CGPoint(x: dogFrameOnScreen.midX, y: dogFrameOnScreen.midY)
        guard screen.frame.contains(center) else { return nil }
        return CGPoint(x: center.x - screen.frame.minX, y: center.y - screen.frame.minY)
    }

    func dismissTransientOverlays() {
        confetti.dismiss()
    }

    private var pointerInsidePanel: Bool {
        panel.isVisible && panel.frame.contains(NSEvent.mouseLocation)
    }

    func expandedListContains(_ pointInWindow: NSPoint) -> Bool {
        !compact && scroll.bounds.contains(scroll.convert(pointInWindow, from: nil))
    }

    private var pointerOverExpandedList: Bool {
        pointerInsidePanel && expandedListContains(panel.convertPoint(fromScreen: NSEvent.mouseLocation))
    }

    private func updateListHover() {
        if pointerOverExpandedList != listHovered { updateDogMood() }
    }

    private func updateHover() {
        defer { updateListHover() }
        guard state.autoHide, panel.isVisible else { return }
        let inside = panel.frame.contains(NSEvent.mouseLocation)
            || (hover.expanded && NSEvent.pressedMouseButtons != 0)
        if inside {
            hoverTimer?.invalidate()
            hoverTimer = nil
        }
        let wasExpanded = hover.expanded
        if hover.update(inside: inside, now: ProcessInfo.processInfo.systemUptime) {
            rebuildContent()
            if !wasExpanded && hover.expanded {
                animateAutoHideExpand()
            }
            recordPosition()
            saveState()
        }
        if !inside && hover.expanded && hoverTimer == nil {
            hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
                self?.hoverTimer = nil
                self?.updateHover()
            }
        }
        updateVisibility()
    }

    private func updateHoverMonitoring() {
        hoverTimer?.invalidate()
        hoverTimer = nil
        hoverMonitors.forEach { NSEvent.removeMonitor($0) }
        hoverMonitors.removeAll()
        guard state.autoHide, panel.isVisible else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseUp, .rightMouseUp, .otherMouseUp]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in DispatchQueue.main.async { self?.updateHover() } }) {
            hoverMonitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            DispatchQueue.main.async { self?.updateHover() }
            return event
        }) { hoverMonitors.append(monitor) }
        updateHover()
    }

    func restoreVisibility() { setVisible(state.visible) }

    /// Never makes the panel key or activates the app.
    func setVisible(_ visible: Bool) {
        state.visible = visible
        if !visible { confetti.dismiss() }
        updateVisibility()
        saveState()
    }

    func saveState() {
        guard canSaveState else { return }
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: stateFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stateFile.path)
    }

    /// Compact content depends on counters and availability, not agent titles or row order.
    func render(_ sections: [SectionView]) {
        guard sections != rendered else { return }
        let sameSummary = compact && rendered.map { previous in
            previous.isEmpty == sections.isEmpty
                && SectionView.activeCounts(in: previous) == SectionView.activeCounts(in: sections)
                && previous.filter(\.stale).map(\.label) == sections.filter(\.stale).map(\.label)
        } == true
        let previous = rendered
        rendered = sections
        if sameSummary { updateDogMood() }
        else if !compact, let previous {
            updateSections(sections, previous: previous)
        } else { rebuildContent() }
        updateVisibility()
        if previous == nil {
            confettiTrigger.resetSeen(from: sections)
        } else if confettiTrigger.shouldFire(
            in: sections,
            now: MonotonicClock.now(),
            enabled: state.confettiOnComplete,
            panelVisible: state.visible,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        ) {
            fireCelebration()
        }
    }

    func renderMergeRequests(_ snapshot: MergeRequestSnapshot) {
        guard snapshot != mrSnapshot else { return }
        let previous = mrSnapshot
        mrSnapshot = snapshot
        let sameVisibleUI: Bool
        if compact {
            sameVisibleUI = previous.totalCount == snapshot.totalCount
                && previous.isStale == snapshot.isStale
                && (previous.blockingCount > 0) == (snapshot.blockingCount > 0)
                && previous.items.map(\.iid) == snapshot.items.map(\.iid)
        } else {
            sameVisibleUI = previous.items == snapshot.items && previous.state == snapshot.state
        }
        if !sameVisibleUI {
            rebuildContent()
        } else {
            updateVisibility()
        }
    }

    @objc private func accessibilityDisplayChanged() {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        if reduceMotion {
            confetti.dismiss()
            dog.clearParticles()
            scroll.layer?.removeAnimation(forKey: "expandReveal")
        }
        scrollOverflow.setReduceTransparency(reduceTransparency)
        updateCardBackdrops(reduceTransparency: reduceTransparency)
        updateCompactBadgeBackground()
        refreshFocusingStyle(reduceMotion: reduceMotion)
        updateDogMood()
        updateVisibility()
    }

    private func updateCardBackdrops(reduceTransparency: Bool) {
        for view in stack.arrangedSubviews {
            for subview in view.subviews {
                (subview as? CardBackdropView)?.setReduceTransparency(reduceTransparency)
            }
        }
    }

    private func refreshFocusingStyle(reduceMotion: Bool) {
        guard let focusingKey else { return }
        for rows in rowViews.values {
            rows[focusingKey]?.setFocusing(true, reduceMotion: reduceMotion)
        }
    }

    private func rebuildContent() {
        defer { updateListHover() }
        sectionCards.removeAll()
        mrCard = nil
        rowViews.removeAll()
        compactBadge?.removeFromSuperview()
        compactBadge = nil
        compactBadgeSpinner = nil
        // Removed rows and buttons never get mouseExited, so drop a hand left over from them.
        NSCursor.arrow.set()
        let sections = rendered ?? []
        // A collapsed badge has no scrolling content.
        scroll.hasVerticalScroller = !(state.autoHide && compact)
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        contentWidth = Self.width
        stack.alignment = .leading
        if compact {
            addCompactSummary(sections)
        } else {
            addDogCorner()
            for section in sections { addSection(section) }
            addMergeRequestCardIfNeeded()
        }
        updateDogMood()
        resize()
        updateVisibility()
    }

    private func updateVisibility(idleTimerElapsed: Bool = false) {
        let sections = rendered ?? []
        let wasIdleHidden = idleHidden
        let canAnimate = state.visible && state.autoHide && !sections.isEmpty
            && mood != .blocked && !pointerInsidePanel
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let canIdleHide = state.visible && state.autoHide && !hover.expanded
            && !pointerInsidePanel
            && SectionView.isQuiet(sections)
            && mrSnapshot.totalCount == 0
        if !canIdleHide {
            idleHideTimer?.invalidate()
            idleHideTimer = nil
            idleHidden = false
        } else if idleTimerElapsed {
            idleHidden = true
        } else if !idleHidden && idleHideTimer == nil {
            idleHideTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in
                self?.idleHideTimer = nil
                self?.updateVisibility(idleTimerElapsed: true)
            }
        }
        if dog.stairs == .leaving && canAnimate && idleHidden { return }
        if canAnimate && idleHidden && idleTimerElapsed && panel.isVisible {
            startStairs(.leaving)
            return
        }
        let visible = state.visible && !sections.isEmpty && !idleHidden
        if !canAnimate || !visible || dog.stairs == .leaving { stopStairs() }
        if visible == panel.isVisible { return }
        defer { updateListHover() }
        if visible {
            if canAnimate && wasIdleHidden { startStairs(.returning) }
            panel.orderFrontRegardless()
        } else {
            reactionTimer?.invalidate()
            reaction = nil
            petCombo.reset()
            dog.clearParticles()
            clearDragEndMonitors()
            isDraggingDog = false
            panel.orderOut(nil)
        }
        updateHoverMonitoring()
        if !visible { hover = AutoHideHover(); rebuildContent() }
        updateDogMood()
    }

    private func startStairs(_ stairs: AutoHideStairs) {
        stopStairs()
        dog.stairs = stairs
        let start = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            let progress = (ProcessInfo.processInfo.systemUptime - start) / stairs.duration
            if progress >= 1 {
                self.stopStairs()
                self.updateVisibility()
            } else {
                self.dog.stairsProgress = CGFloat(progress)
            }
        }
        stairsTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopStairs() {
        guard stairsTimer != nil else { return }
        stairsTimer?.invalidate()
        stairsTimer = nil
        dog.stairs = nil
        dog.stairsProgress = 0
    }

    // MARK: Panel setup

    private func configurePanel() {
        dog.setAccessibilityElement(true)
        dog.setAccessibilityRole(.button)
        dog.setAccessibilityLabel("Pet status dog")
        dog.toolTip = "Click to pet; ⌘-click to open Herdr; right-click for options; drag to move."
        dog.onPet = { [weak self] in self?.petDog() }
        dog.onQuickJump = { [weak self] in self?.triggerQuickJump() }
        dog.onDragBegin = { [weak self] in self?.handleDogDragBegin() }
        dog.onContextMenu = { [weak self] in self?.contextMenuProvider?() }
        panel.onCommandClick = { [weak self] in self?.triggerQuickJump() }
        panel.acceptsMouseMovedEvents = true
        dog.translatesAutoresizingMaskIntoConstraints = false
        dogWidthConstraint = dog.widthAnchor.constraint(equalToConstant: mascotSide)
        dogHeightConstraint = dog.heightAnchor.constraint(equalToConstant: mascotSide)
        NSLayoutConstraint.activate([dogWidthConstraint, dogHeightConstraint])
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications]
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.delegate = self
        panel.setAccessibilityLabel("Herdr Status Overlay")

        let background = HoverTrackingView()
        background.onHoverChange = { [weak self] in self?.updateHover() }
        background.onHoverMove = { [weak self] in self?.updateListHover() }
        background.onContextMenu = { [weak self] in self?.contextMenuProvider?() }
        panel.contentView = background

        scroll.wantsLayer = true
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(scroll)
        scrollBottom = scroll.bottomAnchor.constraint(equalTo: background.bottomAnchor)
        scrollTop = scroll.topAnchor.constraint(equalTo: background.topAnchor)

        scrollOverflow.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(scrollOverflow)

        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)

        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            scrollTop,
            scrollBottom,
            scrollOverflow.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            scrollOverflow.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            scrollOverflow.topAnchor.constraint(equalTo: scroll.topAnchor),
            scrollOverflow.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
        ])
    }

    @objc private func scrollBoundsChanged() {
        updateScrollOverflow()
    }

    private func updateScrollOverflow() {
        guard !compact, let document = scroll.documentView else {
            scrollOverflow.update(showTop: false, showBottom: false)
            return
        }
        let docHeight = document.bounds.height
        let clip = scroll.contentView.bounds
        let showTop = clip.minY > 2
        let showBottom = docHeight - clip.maxY > 2
        scrollOverflow.update(showTop: showTop, showBottom: showBottom)
    }

    private func animateAutoHideExpand() {
        guard panel.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let layer = scroll.layer else { return }
        layer.removeAnimation(forKey: "expandReveal")
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.0
        fade.toValue = 1.0
        let slide = CABasicAnimation(keyPath: "transform.translation.y")
        slide.fromValue = state.direction.extendsUp ? -6.0 : 6.0
        slide.toValue = 0.0
        let group = CAAnimationGroup()
        group.animations = [fade, slide]
        group.duration = 0.16
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(group, forKey: "expandReveal")
    }

    // MARK: Content

    private func makeCard(fillWidth: Bool = true, speechTail: Bool = false) -> NSStackView {
        let card = NSStackView()
        card.appearance = NSAppearance(named: .darkAqua)
        card.orientation = .vertical
        card.alignment = .leading
        card.spacing = 4
        let tail = speechTail ? CardBackdropView.tailHeight : 0
        card.edgeInsets = NSEdgeInsets(top: 10 + (state.direction.extendsUp ? 0 : tail), left: 12,
                                       bottom: 10 + (state.direction.extendsUp ? tail : 0), right: 12)
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        card.wantsLayer = true
        card.layer?.backgroundColor = NSColor.clear.cgColor
        card.layer?.cornerRadius = 10
        card.layer?.masksToBounds = true
        card.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(card)
        let backdrop = CardBackdropView(speechTail: speechTail, reduceTransparency: reduceTransparency,
                                        direction: state.direction)
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(backdrop, positioned: .below, relativeTo: nil)
        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: card.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: card.bottomAnchor)
        ])
        if fillWidth { card.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        return card
    }

    /// Keeps the mascot outside the scrolling cards, opposite the list's direction.
    private func addDogCorner() {
        guard let background = panel.contentView else { return }
        NSLayoutConstraint.deactivate(mascotCornerConstraints)
        dog.removeFromSuperview()
        background.addSubview(dog)
        scrollTop.constant = state.direction.extendsUp ? 0 : mascotFooter
        scrollBottom.constant = state.direction.extendsUp ? -mascotFooter : 0
        mascotCornerConstraints = [
            state.direction.extendsLeft
                ? dog.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -8)
                : dog.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 8),
            state.direction.extendsUp
                ? dog.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -2)
                : dog.topAnchor.constraint(equalTo: background.topAnchor, constant: 2)
        ]
        NSLayoutConstraint.activate(mascotCornerConstraints)
    }

    func herdrDidReturn() { react(mood == .blocked ? .blockedHint : .greeting) }

    private func triggerQuickJump() {
        let row = SectionView.priorityRow(in: rendered ?? [])
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let cueColor: NSColor
        switch row?.status {
        case .blocked: cueColor = .systemYellow
        case .done: cueColor = .systemGreen
        case .working: cueColor = .systemBlue
        default: cueColor = .white
        }
        dog.emitPulseCue(color: cueColor, reduceMotion: reduceMotion)
        onQuickJump?(row)
    }

    private func petDog() {
        guard panel.isVisible, dog.stairs == nil, let mood else { return }
        guard !pointerOverExpandedList,
              MascotReaction.pet.frame(for: mood, elapsed: 0, reduceMotion: true) != nil else { return }
        let uptime = ProcessInfo.processInfo.systemUptime
        let combo = petCombo.registerPet(at: uptime)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let pairVisible = pairAnimation.needsTicks || mood == .pairWorking || pairEntryGate.pending
        if combo.triggerTrick && !pairVisible && !reduceMotion,
           MascotAnimation.flipFrame(for: mood, elapsed: 0, reduceMotion: false) != nil {
            reaction = nil
            reactionTimer?.invalidate()
            flipStartedAt = uptime
            dog.emitHearts(count: 3, celebration: true, reduceMotion: false)
            updateDogMood()
            return
        }
        react(.pet)
        dog.emitHearts(count: combo.streak, celebration: false, reduceMotion: reduceMotion)
    }

    @objc private func handleDogDragBegin() {
        isDraggingDog = true
        showDogFrame()
        installDragEndMonitors()
    }

    private func installDragEndMonitors() {
        clearDragEndMonitors()
        let mask: NSEvent.EventTypeMask = [.leftMouseUp]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            DispatchQueue.main.async { self?.handleDogDragEnd() }
        }) {
            dragEndMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            DispatchQueue.main.async { self?.handleDogDragEnd() }
            return event
        }) {
            dragEndMonitors.append(local)
        }
    }

    private func clearDragEndMonitors() {
        dragEndMonitors.forEach { NSEvent.removeMonitor($0) }
        dragEndMonitors.removeAll()
    }

    @objc private func handleDogDragEnd() {
        guard isDraggingDog else { return }
        clearDragEndMonitors()
        isDraggingDog = false
        if let screen = currentScreen {
            if updateMascotSize(for: screen.visibleFrame) { rebuildContent() }
            _ = applyAutoDirectionIfNeeded(in: screen)
            let visible = screen.visibleFrame
            let mascotRect = PanelGeometry.anchoredFrame(size: restingSize(in: visible),
                                                         of: panel.frame, direction: state.direction)
            let snappedMascot = PanelGeometry.snap(mascotRect, to: visible, margin: Self.margin)
            let targetPanel = PanelGeometry.anchoredFrame(size: panel.frame.size, of: snappedMascot, direction: state.direction)
            adjustingFrame = true
            panel.setFrame(clamped(targetPanel, to: screen), display: true)
            adjustingFrame = false
            recordPosition()
            saveState()
        }
        updateDogMood()
    }

    private func react(_ kind: MascotReaction) {
        guard panel.isVisible, dog.stairs == nil, let mood else { return }
        if kind == .blockedHint {
            guard mood == .blocked else { return }
        } else {
            guard !pointerOverExpandedList, kind.frame(for: mood, elapsed: 0, reduceMotion: true) != nil else { return }
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard kind.takesPriority(over: reaction?.kind) else { return }
        flipStartedAt = nil
        let cueOnly = pairAnimation.needsTicks || mood == .pairWorking || pairEntryGate.pending
        reaction = (kind, now, cueOnly)
        reactionTimer?.invalidate()
        reactionTimer = Timer.scheduledTimer(withTimeInterval: kind.duration, repeats: false) { [weak self] _ in
            self?.reaction = nil
            self?.updateDogMood()
        }
        updateDogMood()
    }
    @objc private func activeSpaceChanged() {
        updateHover()
        updateDogMood()
        guard panel.isVisible, !listHovered, !pairEntryGate.pending, !pairAnimation.needsTicks, mood != .pairWorking,
              flipStartedAt == nil, reaction == nil, let mood,
              MascotAnimation.flipFrame(for: mood, elapsed: 0,
                  reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) != nil else { return }
        flipStartedAt = ProcessInfo.processInfo.systemUptime
        updateDogMood()
    }

    /// Select mood on data changes or celebration expiry, never on every animation frame.
    @objc private func updateDogMood() {
        let now = MonotonicClock.now()
        let uptime = ProcessInfo.processInfo.systemUptime
        let sections = rendered ?? []
        let selectedMood = MascotMood.select(in: sections, now: now)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        listHovered = pointerOverExpandedList
        let deferPairEntry = pairEntryGate.update(
            selectedMood: selectedMood,
            currentMood: self.mood,
            visible: panel.isVisible,
            reduceMotion: reduceMotion,
            activityElapsed: activityElapsed,
            cycleDuration: workActivity.cycleDuration
        )
        let mood: MascotMood = deferPairEntry ? .working : selectedMood
        if mood != self.mood {
            self.mood = mood
            if mood == .blocked || mood == .unavailable || mood == .celebrating || reaction?.kind == .blockedHint {
                reaction = nil
                reactionTimer?.invalidate()
                flipStartedAt = nil
            }
            moodElapsed = 0
            activityElapsed = 0
            lastTickAt = uptime
            if mood == .working { workActivity = MascotActivity.allCases.randomElement()! }
            dog.setAccessibilityValue(mood == .waitingForRead ? "Unread result" : String(describing: mood))
        }
        if mood == .blocked || mood == .unavailable {
            pairAnimation.interrupt()
        } else {
            pairAnimation.setActive(!pairEntryGate.pending && MascotMood.workingCount(in: sections) >= 2,
                                    reduceMotion: reduceMotion)
        }
        let showingHover = hoverFrame != nil
        if showingHover || mood == .blocked { stopStairs() }
        if showingHover {
            reaction = nil
            reactionTimer?.invalidate()
            flipStartedAt = nil
        }
        dog.showAttention(showingHover, towardTop: state.direction.extendsUp, reduceMotion: reduceMotion)
        updateCompactBadgeSpinner()
        showDogFrame()
        celebrationTimer?.invalidate()
        celebrationTimer = nil
        if panel.isVisible, mood == .celebrating,
           let event = sections.filter({ !$0.stale }).flatMap(\.rows)
            .compactMap(\.completionEventAt).filter({ $0 <= now }).max() {
            let remaining = Double(seconds(3) - (now - event)) / 1_000_000_000
            celebrationTimer = Timer.scheduledTimer(withTimeInterval: remaining, repeats: false) { [weak self] _ in
                self?.updateDogMood()
            }
        }
        let animate = MascotAnimation.isAnimated(for: mood, reduceMotion: reduceMotion)
        let animateReaction = !reduceMotion && (reaction?.kind == .greeting || reaction?.kind == .pet)
        if panel.isVisible && !showingHover && (animate || animateReaction || pairAnimation.needsTicks || flipStartedAt != nil) {
            let slowIdle = mood == .sleeping && !animateReaction && !pairAnimation.needsTicks && flipStartedAt == nil
            let interval = slowIdle ? MascotAnimation.idleFrameInterval : MascotAnimation.smoothFrameInterval
            guard animationTimer?.timeInterval != interval else { return }
            animationTimer?.invalidate()
            lastTickAt = uptime
            let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
                guard let self else { return }
                let nowUptime = ProcessInfo.processInfo.systemUptime
                let dt = max(0, min(0.25, nowUptime - self.lastTickAt))
                self.lastTickAt = nowUptime
                let wasFlipping = self.flipStartedAt != nil
                let wasPairTicking = self.pairAnimation.needsTicks
                let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

                if self.pairAnimation.needsTicks {
                    self.pairAnimation.advance(by: dt, visible: self.panel.isVisible)
                }
                if let mood = self.mood, MascotAnimation.isAnimated(for: mood, reduceMotion: reduceMotion),
                   self.panel.isVisible, self.hoverFrame == nil {
                    self.moodElapsed += dt
                    if mood == .working {
                        self.activityElapsed += dt
                        if self.pairEntryGate.pending, let target = self.pairEntryGate.targetElapsed,
                           self.activityElapsed + 1e-6 >= target {
                            self.updateDogMood()
                            return
                        }
                        if self.activityElapsed >= self.workActivity.activityDuration {
                            self.workActivity = self.workActivity.randomSuccessor()
                            self.activityElapsed = 0
                        }
                    }
                }
                self.showDogFrame()
                if wasPairTicking && !self.pairAnimation.needsTicks { self.updateDogMood() }
                if wasFlipping && self.flipStartedAt == nil { self.updateDogMood() }
            }
            animationTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        } else {
            animationTimer?.invalidate()
            animationTimer = nil
        }
    }

    private func showDogFrame() {
        guard let mood else { return }
        let uptime = ProcessInfo.processInfo.systemUptime

        if let hoverFrame {
            dog.listCue = nil
            dog.show(hoverFrame, lift: 0, sleepPhases: [])
            return
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if isDraggingDog, let dragFrame = MascotAnimation.dragFrame(for: mood, reduceMotion: reduceMotion) {
            dog.listCue = nil
            dog.show(dragFrame, lift: 0, sleepPhases: [])
            return
        }
        let pairFrame = pairAnimation.frame(reduceMotion: reduceMotion)
        var listCue: String?
        defer { dog.listCue = listCue }
        if let reaction, panel.isVisible {
            let elapsed = uptime - reaction.startedAt
            if elapsed < reaction.kind.duration {
                if reaction.kind == .blockedHint && mood == .blocked {
                    listCue = state.direction.extendsUp ? "↑" : "↓"
                } else if (reaction.cueOnly || pairFrame != nil) && mood != .celebrating {
                    if reaction.kind == .pet && reduceMotion { listCue = "♥" }
                }
            }
            let pairVisible = reaction.cueOnly || pairFrame != nil
            if let frame = reaction.kind.frame(for: mood, elapsed: elapsed, reduceMotion: reduceMotion,
                                               pairVisible: pairVisible) {
                dog.show(frame, lift: 0, sleepPhases: [])
                return
            }
        }
        if let pairFrame {
            flipStartedAt = nil
            dog.show(pairFrame, lift: 0, sleepPhases: [])
            return
        }
        if let startedAt = flipStartedAt, panel.isVisible,
           let flipFrame = MascotAnimation.flipFrame(for: mood, elapsed: uptime - startedAt, reduceMotion: reduceMotion) {
            dog.show(flipFrame, lift: 0, sleepPhases: [])
            return
        }
        flipStartedAt = nil
        let seqElapsed = mood == .working ? activityElapsed : moodElapsed
        let baseFrame = MascotAnimation.frame(for: mood, elapsed: seqElapsed, reduceMotion: reduceMotion, activity: workActivity)
        dog.show(baseFrame,
                 lift: CGFloat(MascotAnimation.lift(for: mood, elapsed: moodElapsed, reduceMotion: reduceMotion)),
                 sleepPhases: mood == .sleeping ? MascotAnimation.sleepPhases(elapsed: moodElapsed, reduceMotion: reduceMotion) : [])
    }

    private func toggleButton() -> NSButton {
        let title = state.minimized ? "Expand overlay" : "Minimize overlay"
        let button = PointerButton(image: NSImage(systemSymbolName: state.minimized ? "chevron.right" : "chevron.down",
                                            accessibilityDescription: title)!,
                              target: self, action: #selector(toggleMinimized))
        button.isBordered = false
        button.isHidden = state.autoHide
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = title
        button.setAccessibilityLabel(title)
        return button
    }

    @objc private func toggleMinimized() {
        state.minimized.toggle()
        rebuildContent()
        recordPosition()
        saveState()
    }

    private func addCompactSummary(_ sections: [SectionView]) {
        let counts = SectionView.activeCounts(in: sections)
        addDogCorner()
        let unavailable = sections.filter(\.stale).map(\.label)
        if state.autoHide {
            contentWidth = mascotSide + 16
            if counts?.isEmpty != true || mrSnapshot.totalCount > 0 {
                addCompactBadge(counts, unavailable: unavailable)
            }
            return
        }
        let card = makeCard(fillWidth: false, speechTail: true)
        let counters = compactCounterView(counts, badgeStyle: false, emptyText: "No active agents")
        // Measure before attaching to the old panel width; stack fitting sizes can retain that width.
        let counterWidth = counters.fittingSize.width
        let button = toggleButton()
        let line = NSStackView(views: [button, counters])
        line.orientation = .horizontal
        line.alignment = .centerY
        line.spacing = 10
        card.addArrangedSubview(line)
        card.toolTip = unavailable.isEmpty ? counters.toolTip
            : "Fresh sources only. Unavailable: " + unavailable.joined(separator: ", ")
        let width = min(Self.width, ceil(counterWidth + 24 + button.fittingSize.width + line.spacing))
        card.widthAnchor.constraint(equalToConstant: width).isActive = true
        contentWidth = max(mascotSide + 16, width)
        stack.alignment = state.direction.extendsLeft ? .trailing : .leading
    }

    private func updateCompactBadgeBackground() {
        guard let layer = compactBadge?.layer else { return }
        let alpha = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : CGFloat(badgeOpacityPercent) / 100
        layer.backgroundColor = NSColor(srgbRed: 0.075, green: 0.10, blue: 0.125, alpha: alpha).cgColor
    }

    private func addCompactBadge(_ counts: [DisplayStatus: Int]?, unavailable: [String]) {
        guard let root = panel.contentView else { return }
        let counters = compactCounterView(counts, badgeStyle: true)
        let badge = CompactBadgeView(views: [counters])
        badge.onContextMenu = { [weak self] in self?.contextMenuProvider?() }
        let horizontalInset: CGFloat = 11.25
        let width = ceil(counters.fittingSize.width + 2 * horizontalInset)
        let height: CGFloat = 32.5
        badge.alignment = .centerY
        badge.edgeInsets = NSEdgeInsets(top: 0, left: horizontalInset, bottom: 0, right: horizontalInset)
        badge.appearance = NSAppearance(named: .darkAqua)
        badge.wantsLayer = true
        badge.layer?.cornerRadius = height / 2
        let summary = counters.toolTip ?? "Agent status unavailable"
        badge.toolTip = unavailable.isEmpty ? summary : summary + ". Unavailable: " + unavailable.joined(separator: ", ")
        badge.setAccessibilityElement(true)
        badge.setAccessibilityRole(.staticText)
        badge.setAccessibilityLabel(badge.toolTip)
        badge.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(badge, positioned: .above, relativeTo: dog)
        compactBadge = badge
        updateCompactBadgeBackground()

        let gap: CGFloat = 6
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: width),
            badge.heightAnchor.constraint(equalToConstant: height),
            state.direction.extendsLeft
                ? badge.trailingAnchor.constraint(equalTo: dog.leadingAnchor, constant: -gap)
                : badge.leadingAnchor.constraint(equalTo: dog.trailingAnchor, constant: gap),
            state.direction.extendsUp
                ? badge.topAnchor.constraint(equalTo: dog.topAnchor)
                : badge.bottomAnchor.constraint(equalTo: dog.bottomAnchor)
        ])
        contentWidth += width + gap
    }

    private func updateSections(_ sections: [SectionView], previous: [SectionView]) {
        let origin = scroll.contentView.bounds.origin
        let ids = Set(sections.map(\.id))
        let previousSections = Dictionary(uniqueKeysWithValues: previous.map { ($0.id, $0) })
        // All labels are single-line; only row/detail/problem presence can change card height.
        let layoutChanged = sections.count != previous.count || sections.contains { section in
            guard let old = previousSections[section.id], old.rows.count == section.rows.count,
                  (old.problem == nil) == (section.problem == nil) else { return true }
            return zip(old.rows, section.rows).contains { before, after in
                (rowDetail(before) == nil) != (rowDetail(after) == nil)
            }
        }
        for (id, card) in sectionCards where !ids.contains(id) {
            let button = (card.arrangedSubviews.first as? NSStackView)?.arrangedSubviews.compactMap { $0 as? PointerButton }.first
            let removedHover = button?.hovered == true || rowViews[id]?.values.contains(where: { $0.hovered }) == true
            let remainingRowHover = rowViews.contains { $0.key != id && $0.value.values.contains(where: { $0.hovered }) }
            if removedHover && !remainingRowHover { NSCursor.arrow.set() }
            card.removeFromSuperview()
            sectionCards.removeValue(forKey: id)
            rowViews.removeValue(forKey: id)
        }
        for section in sections {
            addSection(section, previous: previousSections[section.id])
        }
        for (index, section) in sections.enumerated() {
            guard let card = sectionCards[section.id], stack.arrangedSubviews[index] !== card else { continue }
            stack.removeArrangedSubview(card)
            stack.insertArrangedSubview(card, at: index)
        }
        if let card = mrCard, stack.arrangedSubviews.last !== card {
            stack.removeArrangedSubview(card)
            stack.addArrangedSubview(card)
        }
        updateDogMood()
        if layoutChanged { resize() }
        scroll.contentView.scroll(to: origin)
        scroll.reflectScrolledClipView(scroll.contentView)
        updateScrollOverflow()
        updateVisibility()
    }
    private func addSection(_ section: SectionView, previous: SectionView? = nil) {
        let card = sectionCards[section.id] ?? makeCard()
        sectionCards[section.id] = card
        let keys = Set(section.rows.map(\.key))
        let previousRows = Dictionary(uniqueKeysWithValues: (previous?.rows ?? []).map { ($0.key, $0) })
        for (key, view) in rowViews[section.id] ?? [:] where !keys.contains(key) {
            if view.hovered { NSCursor.arrow.set() }
            view.removeFromSuperview()
        }
        let title = section.stale ? "\(section.label) — stale data" : section.label
        let titleLine: NSStackView
        if let existing = card.arrangedSubviews.first as? NSStackView, !(existing is ClickableRow) {
            titleLine = existing
            let titleField = titleLine.arrangedSubviews[0] as! NSTextField
            titleField.stringValue = title
            titleField.textColor = section.stale ? .secondaryLabelColor : .labelColor
            titleField.toolTip = title
            if previous?.counts != section.counts {
                titleLine.arrangedSubviews[2].removeFromSuperview()
                titleLine.insertArrangedSubview(countView(section.counts), at: 2)
            }
            let button = titleLine.arrangedSubviews.compactMap { $0 as? PointerButton }.first
            if section.id == rendered?.first?.id {
                if button == nil { titleLine.addArrangedSubview(toggleButton()) }
            } else if let button {
                if button.hovered && !rowViews.values.contains(where: { $0.values.contains(where: { $0.hovered }) }) {
                    NSCursor.arrow.set()
                }
                button.removeFromSuperview()
            }
        } else {
            let titleField = label(title, size: 15, bold: true, secondary: section.stale)
            titleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            titleField.toolTip = title
            titleLine = NSStackView(views: [titleField, NSView(), countView(section.counts)])
            titleLine.orientation = .horizontal
            titleLine.alignment = .centerY
            titleLine.spacing = 6
            if section.id == rendered?.first?.id { titleLine.addArrangedSubview(toggleButton()) }
            card.insertArrangedSubview(titleLine, at: 0)
            titleLine.widthAnchor.constraint(equalTo: card.widthAnchor, constant: -24).isActive = true
        }
        card.arrangedSubviews.filter { $0 !== titleLine && !($0 is ClickableRow) }.forEach { $0.removeFromSuperview() }
        if let problem = section.problem {
            card.insertArrangedSubview(label(describe(problem), size: 11, secondary: true), at: 1)
        }
        var rows: [AgentKey: ClickableRow] = [:]
        var orderedViews = card.arrangedSubviews
        for (index, row) in section.rows.enumerated() {
            let view: ClickableRow
            if let existing = rowViews[section.id]?[row.key] {
                if previous?.stale != section.stale || previousRows[row.key] != row {
                    updateRow(existing, row: row, stale: section.stale, previous: previousRows[row.key], previousStale: previous?.stale)
                }
                existing.onClick = { [weak self] in self?.onSelect?(row) }
                view = existing
            } else { view = rowView(row, stale: section.stale) as! ClickableRow }
            rows[row.key] = view
            let position = index + (section.problem == nil ? 1 : 2)
            if view.superview == nil {
                card.insertArrangedSubview(view, at: position)
                orderedViews.insert(view, at: position)
                view.widthAnchor.constraint(equalTo: card.widthAnchor, constant: -24).isActive = true
            } else if orderedViews[position] !== view {
                orderedViews.remove(at: orderedViews.firstIndex { $0 === view }!)
                orderedViews.insert(view, at: position)
                card.removeArrangedSubview(view)
                card.insertArrangedSubview(view, at: position)
            }
        }
        rowViews[section.id] = rows
    }

    /// Counters as colored icons with numbers; words only in the tooltip.
    private func countView(_ counts: [DisplayStatus: Int]?,
                           order: [DisplayStatus] = [.working, .blocked, .done, .idle, .unknown],
                           emptyText: String = "no agents", badgeStyle: Bool = false) -> NSView {
        guard let counts else { return label("—", size: badgeStyle ? 15 : 13, secondary: true) }
        var views: [NSView] = []
        var summary: [String] = []
        for status in order {
            guard let count = counts[status], count > 0 else { continue }
            let color = badgeStyle && status == .working
                ? NSColor(srgbRed: 0.82, green: 0.73, blue: 0.56, alpha: 1) : statusColor(status)
            let number = label("\(count)", size: badgeStyle ? 15 : 13)
            number.textColor = badgeStyle
                ? NSColor(srgbRed: 0.98, green: 0.95, blue: 0.89, alpha: 1) : color
            let icon: NSView = badgeStyle && status == .working
                ? workingBadgeSpinner(color: color)
                : statusIcon(status, size: badgeStyle ? 11.25 : 12, color: color)
            let pair = NSStackView(views: [icon, number])
            pair.alignment = .centerY
            pair.spacing = badgeStyle ? 5 : 3
            views.append(pair)
            summary.append("\(count) \(statusName(status))")
        }
        guard !views.isEmpty else { return label(emptyText, size: 13, secondary: true) }
        let counters = NSStackView(views: views)
        counters.spacing = badgeStyle ? 8.75 : 10
        counters.toolTip = summary.joined(separator: " · ")
        return counters
    }

    private func compactCounterView(_ counts: [DisplayStatus: Int]?, badgeStyle: Bool,
                                    emptyText: String = "no agents") -> NSView {
        let mrCount = mrSnapshot.totalCount
        guard mrCount > 0 else {
            return countView(counts, order: [.working, .blocked, .done], emptyText: emptyText, badgeStyle: badgeStyle)
        }
        let mrStale = mrSnapshot.isStale
        let mrColor: NSColor = mrStale
            ? .secondaryLabelColor
            : (mrSnapshot.blockingCount > 0 ? .systemOrange : .systemGreen)
        let mrNumber = label("\(mrCount)", size: badgeStyle ? 15 : 13)
        mrNumber.textColor = mrStale
            ? .secondaryLabelColor
            : (badgeStyle ? NSColor(srgbRed: 0.98, green: 0.95, blue: 0.89, alpha: 1) : mrColor)
        let mrSymbol = mrStale
            ? "exclamationmark.circle"
            : (mrSnapshot.blockingCount > 0 ? "arrow.triangle.merge" : "checkmark.seal.fill")
        let mrIcon = NSImageView()
        mrIcon.image = NSImage(systemSymbolName: mrSymbol, accessibilityDescription: "Merge requests")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: badgeStyle ? 11.25 : 12, weight: .regular))
        mrIcon.contentTintColor = mrColor
        mrIcon.widthAnchor.constraint(equalToConstant: (badgeStyle ? 11.25 : 12) + 2).isActive = true
        let mrPair = NSStackView(views: [mrIcon, mrNumber])
        mrPair.alignment = .centerY
        mrPair.spacing = badgeStyle ? 5 : 3

        let mrList = mrSnapshot.items.prefix(3).map { "!\($0.iid)" }.joined(separator: ", ")
            + (mrCount > 3 ? "…" : "")
        let staleNote = mrStale ? " — stale" : ""
        let mrSummary = (mrCount == 1
            ? "1 MR needs attention (\(mrList))"
            : "\(mrCount) MRs need attention (\(mrList))") + staleNote

        let hasAgentPart = counts == nil || counts?.isEmpty == false
        guard hasAgentPart else {
            mrPair.toolTip = mrSummary
            return mrPair
        }
        let agentCounters = countView(counts, order: [.working, .blocked, .done],
                                      emptyText: emptyText, badgeStyle: badgeStyle)
        let combined = NSStackView(views: [agentCounters, mrPair])
        combined.orientation = .horizontal
        combined.alignment = .centerY
        combined.spacing = badgeStyle ? 8.75 : 10
        let parts = [agentCounters.toolTip, mrSummary].compactMap { $0 }.filter { !$0.isEmpty }
        combined.toolTip = parts.joined(separator: " · ")
        return combined
    }

    private func addMergeRequestCardIfNeeded() {
        let errorMessage: String?
        if case .error(let msg) = mrSnapshot.state { errorMessage = msg } else { errorMessage = nil }
        guard mrSnapshot.totalCount > 0 || errorMessage != nil else { return }
        let stale = mrSnapshot.isStale
        let card = makeCard()
        mrCard = card

        let headerTitle = stale ? "Merge Requests — stale data" : "Merge Requests"
        let titleField = label(headerTitle, size: 15, bold: true, secondary: stale)
        titleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleField.toolTip = stale ? (errorMessage ?? "Last MR check failed") : "Merge Requests created by you"

        var headerCounters: [NSView] = []
        if !stale {
            if mrSnapshot.blockingCount > 0 {
                let icon = mrHeaderIcon("arrow.triangle.merge", color: .systemOrange, description: "MRs needing action")
                let count = label("\(mrSnapshot.blockingCount)", size: 13)
                count.textColor = .systemOrange
                let pair = NSStackView(views: [icon, count])
                pair.alignment = .centerY
                pair.spacing = 3
                headerCounters.append(pair)
            }
            let greenCount = mrSnapshot.totalCount - mrSnapshot.blockingCount
            if greenCount > 0 {
                let icon = mrHeaderIcon("checkmark.seal.fill", color: .systemGreen, description: "Ready or merged MRs")
                let count = label("\(greenCount)", size: 13)
                count.textColor = .systemGreen
                let pair = NSStackView(views: [icon, count])
                pair.alignment = .centerY
                pair.spacing = 3
                headerCounters.append(pair)
            }
        } else {
            headerCounters.append(label("—", size: 13, secondary: true))
        }
        let counterStack = NSStackView(views: headerCounters)
        counterStack.orientation = .horizontal
        counterStack.alignment = .centerY
        counterStack.spacing = 10

        let titleLine = NSStackView(views: [titleField, NSView(), counterStack])
        titleLine.orientation = .horizontal
        titleLine.alignment = .centerY
        titleLine.spacing = 6
        card.addArrangedSubview(titleLine)
        titleLine.widthAnchor.constraint(equalTo: card.widthAnchor, constant: -24).isActive = true

        if let errorMessage {
            card.addArrangedSubview(label(errorMessage, size: 11, secondary: true))
        }

        for item in mrSnapshot.items {
            let row = mrRowView(item, stale: stale)
            card.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: card.widthAnchor, constant: -24).isActive = true
        }
    }

    private func mrHeaderIcon(_ symbol: String, color: NSColor, description: String) -> NSImageView {
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: description)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .regular))
        icon.contentTintColor = color
        icon.widthAnchor.constraint(equalToConstant: 14).isActive = true
        return icon
    }

    private func mrRowView(_ item: MergeRequestAttention, stale: Bool) -> ClickableRow {
        let color: NSColor = stale ? .secondaryLabelColor : (item.isBlocking ? .systemOrange : .systemGreen)
        let symbol: String
        switch item.primaryReason {
        case .changesRequested: symbol = "exclamationmark.bubble.fill"
        case .comment: symbol = "bubble.left.fill"
        case .pipelineFailed: symbol = "xmark.octagon.fill"
        case .conflict: symbol = "exclamationmark.triangle.fill"
        case .readyToMerge: symbol = "checkmark.seal.fill"
        case .merged: symbol = "arrow.triangle.merge"
        }
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: item.primaryReason.shortLabel)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14, weight: .regular))
        icon.contentTintColor = color
        icon.widthAnchor.constraint(equalToConstant: 16).isActive = true

        let number = label("!\(item.iid)", size: 14, bold: true, secondary: stale)
        number.setContentHuggingPriority(.required, for: .horizontal)
        number.setContentCompressionResistancePriority(.required, for: .horizontal)
        let repo = label(item.repo, size: 14, secondary: true)
        repo.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let line = NSStackView(views: [icon, number, repo, NSView()])
        line.orientation = .horizontal
        line.alignment = .centerY
        line.spacing = 6

        let details = ClickableRow(views: [line])
        details.orientation = .vertical
        details.alignment = .leading
        details.spacing = 2
        let staleText = stale ? " (stale)" : ""
        let link = mrLinkForItem?(item)
        let copyHint = link == nil ? "" : " ⌘ Click to copy link."
        details.toolTip = "!\(item.iid) · \(item.repo) — \(item.actionText)\(staleText). Click to dismiss until next update.\(copyHint)"
        details.setAccessibilityElement(true)
        details.setAccessibilityRole(.button)
        details.setAccessibilityLabel("Merge Request !\(item.iid), \(item.repo), \(item.actionText)\(stale ? ", stale data" : "")")
        details.setAccessibilityHelp("Dismiss until next update.\(copyHint)")
        details.onClick = { [weak self] in self?.onDismissMR?(item.id, item.fingerprint) }
        details.onContextMenu = { [weak self] in self?.contextMenuProvider?() }
        details.setBlockedAccent(!stale, color: color)
        line.widthAnchor.constraint(equalTo: details.widthAnchor).isActive = true
        let activity = addActivity(item.actionText, to: details)
        if let link {
            let original = icon.image
            details.copyHint = { active in
                icon.image = active ? NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil) : original
            }
            details.onCopyLink = { [weak activity, mrPasteboard] in
                mrPasteboard.clearContents()
                let copied = mrPasteboard.setString(link, forType: .string)
                activity?.stringValue = copied ? "Link copied" : "Could not copy link"
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak activity] in
                    activity?.stringValue = item.actionText
                }
            }
        }
        return details
    }

    private func rowView(_ row: RowView, stale: Bool) -> NSView {
        let icon = statusIcon(row.status, size: 14, color: stale ? .secondaryLabelColor : statusColor(row.status))
        let name = label(row.label, size: 14, bold: true, secondary: stale)
        let place = label(row.place ?? "—", size: 14, secondary: true)
        place.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let duration = label(row.statusDuration ?? "", size: 11, secondary: true)
        duration.textColor = (row.urgentDuration && !stale) ? .systemYellow : .secondaryLabelColor
        duration.isHidden = row.statusDuration == nil
        duration.setContentHuggingPriority(.required, for: .horizontal)
        duration.setContentCompressionResistancePriority(.required, for: .horizontal)
        let line = NSStackView(views: [icon, name, place, NSView(), duration])
        line.orientation = .horizontal
        line.alignment = .centerY
        line.spacing = 6
        let details = ClickableRow(views: [line])
        details.toolTip = rowToolTip(row)
        details.setAccessibilityElement(true)
        details.setAccessibilityRole(.button)
        details.setAccessibilityLabel(rowAccessibilityLabel(row, stale: stale))
        details.setAccessibilityHelp("Open in Herdr")
        details.onClick = { [weak self] in self?.onSelect?(row) }
        details.onContextMenu = { [weak self] in self?.contextMenuProvider?() }
        details.setBlockedAccent(row.status == .blocked && !stale)
        details.setFocusing(row.key == focusingKey,
                            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        details.orientation = .vertical
        details.alignment = .leading
        details.spacing = 2
        line.widthAnchor.constraint(equalTo: details.widthAnchor).isActive = true
        if let activity = rowDetail(row) {
            addActivity(activity, to: details)
        }
        return details
    }

    private func rowAccessibilityLabel(_ row: RowView, stale: Bool) -> String {
        [row.label, row.place, statusName(row.status), row.statusDuration, rowDetail(row), stale ? "stale data" : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }
    private func rowToolTip(_ row: RowView) -> String {
        let age = row.statusDuration.map { " (\($0))" } ?? ""
        return "\(row.label) · \(row.place ?? "—") — \(statusName(row.status))\(age). Click to open."
    }

    private func rowDetail(_ row: RowView) -> String? {
        row.activity == row.label ? nil : row.activity
    }
    @discardableResult
    private func addActivity(_ activity: String, to details: ClickableRow) -> NSTextField {
        let field = label(activity, size: 12, secondary: true)
        field.toolTip = activity
        let line = NSStackView(views: [NSView(), field])
        line.orientation = .horizontal
        line.spacing = 6
        line.views[0].widthAnchor.constraint(equalToConstant: 16).isActive = true
        details.addArrangedSubview(line)
        line.widthAnchor.constraint(equalTo: details.widthAnchor).isActive = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    private func updateRow(_ details: ClickableRow, row: RowView, stale: Bool, previous: RowView?, previousStale: Bool?) {
        details.setAccessibilityLabel(rowAccessibilityLabel(row, stale: stale))
        let line = details.arrangedSubviews[0] as! NSStackView
        let icon = line.arrangedSubviews[0] as! NSImageView
        let name = line.arrangedSubviews[1] as! NSTextField
        let place = line.arrangedSubviews[2] as! NSTextField
        let duration = line.arrangedSubviews[4] as! NSTextField
        if previous?.status != row.status { icon.image = statusImage(row.status, size: 14) }
        if previousStale != stale || previous?.status != row.status {
            icon.contentTintColor = stale ? .secondaryLabelColor : statusColor(row.status)
            details.setBlockedAccent(row.status == .blocked && !stale)
        }
        if previous?.label != row.label { name.stringValue = row.label }
        if previousStale != stale { name.textColor = stale ? .secondaryLabelColor : .labelColor }
        if previous?.place != row.place { place.stringValue = row.place ?? "—" }
        let nextDuration = row.statusDuration ?? ""
        if duration.stringValue != nextDuration { duration.stringValue = nextDuration }
        duration.isHidden = row.statusDuration == nil
        duration.textColor = (row.urgentDuration && !stale) ? .systemYellow : .secondaryLabelColor
        if previous?.label != row.label || previous?.place != row.place || previous?.status != row.status
            || previous?.statusDuration != row.statusDuration {
            details.toolTip = rowToolTip(row)
        }
        let activity = rowDetail(row)
        if details.arrangedSubviews.count > 1 {
            let activityLine = details.arrangedSubviews[1] as! NSStackView
            if let activity {
                let field = activityLine.arrangedSubviews[1] as! NSTextField
                if field.stringValue != activity { field.stringValue = activity }
                field.toolTip = activity
            } else { activityLine.removeFromSuperview() }
        } else if let activity { addActivity(activity, to: details) }
    }

    private func workingBadgeSpinner(color: NSColor) -> NSView {
        let size: CGFloat = 13.75
        let icon = NSView()
        icon.wantsLayer = true
        icon.widthAnchor.constraint(equalToConstant: size).isActive = true
        icon.heightAnchor.constraint(equalToConstant: size).isActive = true

        let arc = CAShapeLayer()
        arc.frame = CGRect(x: 0, y: 0, width: size, height: size)
        let path = CGMutablePath()
        path.addArc(center: CGPoint(x: size / 2, y: size / 2), radius: 5,
                    startAngle: 0, endAngle: 1.5 * .pi, clockwise: false)
        arc.path = path
        arc.fillColor = nil
        arc.strokeColor = color.cgColor
        arc.lineWidth = 1.875
        arc.lineCap = .round
        icon.layer?.addSublayer(arc)
        compactBadgeSpinner = arc
        updateCompactBadgeSpinner()
        return icon
    }

    private func updateCompactBadgeSpinner() {
        guard let arc = compactBadgeSpinner else { return }
        if mood == .blocked || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            arc.removeAnimation(forKey: "spin")
        } else if arc.animation(forKey: "spin") == nil {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = -2 * Double.pi
            spin.duration = 0.85
            spin.repeatCount = .infinity
            arc.add(spin, forKey: "spin")
        }
    }

    private func statusImage(_ status: DisplayStatus, size: CGFloat) -> NSImage? {
        let symbol: String
        switch status {
        case .working: symbol = "circle.fill"
        case .blocked: symbol = "exclamationmark.triangle.fill"
        case .done: symbol = "checkmark.circle.fill"
        case .idle: symbol = "moon.fill"
        case .unknown: symbol = "questionmark.circle"
        }
        return NSImage(systemSymbolName: symbol, accessibilityDescription: statusName(status))?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .regular))
    }

    private func statusIcon(_ status: DisplayStatus, size: CGFloat, color: NSColor) -> NSImageView {
        let icon = NSImageView()
        icon.image = statusImage(status, size: size)
        icon.contentTintColor = color
        icon.widthAnchor.constraint(equalToConstant: size + 2).isActive = true
        return icon
    }

    private func statusName(_ status: DisplayStatus) -> String {
        status == .working ? "in progress" : status.rawValue
    }

    /// JetBrains Mono when installed, otherwise the system font.
    private static func font(size: CGFloat, bold: Bool) -> NSFont {
        NSFont(name: bold ? "JetBrainsMono-Bold" : "JetBrainsMono-Regular", size: size)
            ?? (bold ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size))
    }

    private func statusColor(_ status: DisplayStatus) -> NSColor {
        switch status {
        case .working: return .systemBlue
        case .blocked: return .systemYellow
        case .done: return .systemGreen
        case .idle, .unknown: return .secondaryLabelColor
        }
    }

    private func describe(_ problem: SectionView.Problem) -> String {
        switch problem {
        case .waiting: return "No data yet — waiting for the first read."
        case .outdated: return "No fresh read."
        case .afterWake: return "After wake — waiting for a fresh read."
        case .failed(let failure):
            switch failure {
            case .timeout: return "Herdr did not respond in time."
            case .oversized: return "Herdr response exceeded the size limit."
            case .malformed: return "Malformed API response."
            }
        }
    }

    private func label(_ text: String, size: CGFloat, bold: Bool = false, secondary: Bool = false) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = Self.font(size: size, bold: bold)
        field.textColor = secondary ? .secondaryLabelColor : .labelColor
        field.maximumNumberOfLines = 1
        field.lineBreakMode = .byTruncatingTail
        field.widthAnchor.constraint(lessThanOrEqualToConstant: Self.width - 30).isActive = true
        return field
    }

    // MARK: Geometry

    private var currentScreen: NSScreen? { panel.screen ?? NSScreen.main ?? NSScreen.screens.first }

    /// Height follows content up to 40% of the screen's visible frame; the rest scrolls.
    private func resize(to destination: NSScreen? = nil) {
        guard !adjustingFrame else { return }
        adjustingFrame = true
        defer { adjustingFrame = false }
        stack.layoutSubtreeIfNeeded()
        guard let screen = destination ?? currentScreen else { return }
        let footer = mascotFooter
        let height = min(stack.fittingSize.height + footer, screen.visibleFrame.height * 0.4).rounded(.up)
        let frame = PanelGeometry.anchoredFrame(size: NSSize(width: contentWidth, height: max(height, 40)),
                                                of: panel.frame, direction: state.direction)
        panel.setFrame(clamped(frame, to: screen), display: true)
        updateScrollOverflow()
        if panel.isVisible { DispatchQueue.main.async { [weak self] in self?.updateHover() } }
    }

    private func updateMascotSize(for visible: NSRect) -> Bool {
        let side = PanelGeometry.mascotSide(baseSide: DogView.side,
                                            scalePercent: state.dogScalePercent, in: visible)
        guard abs(side - mascotSide) > 0.5 else { return false }
        mascotSide = side
        dogWidthConstraint.constant = side
        dogHeightConstraint.constant = side
        dog.setNeedsDisplay(dog.bounds)
        return true
    }

    private func restingSize(in visible: NSRect) -> NSSize {
        NSSize(width: min(mascotSide + 16, visible.width),
               height: min(mascotFooter, visible.height * 0.4))
    }

    private func placeFromState() {
        let saved = NSScreen.screens.first { number(of: $0) == state.screen }
        guard let screen = saved ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        if updateMascotSize(for: visible) { rebuildContent() }
        var frame = panel.frame
        if saved != nil, let left = state.left, let top = state.top {
            let size = state.autoHide || state.mascotAnchored ? restingSize(in: visible) : frame.size
            let savedFrame = NSRect(x: visible.minX + left, y: visible.maxY - top - size.height,
                                    width: size.width, height: size.height)
            frame = PanelGeometry.anchoredFrame(size: frame.size, of: savedFrame, direction: state.direction)
        } else {
            frame.origin = NSPoint(x: visible.maxX - frame.width - Self.margin,
                                   y: visible.maxY - frame.height - Self.margin)
        }
        panel.setFrame(clamped(frame, to: screen), display: false)
        recordPosition()
    }

    private func clamped(_ frame: NSRect, to screen: NSScreen) -> NSRect {
        state.autoHide
            ? PanelGeometry.autoHideFrame(frame, expandedWidth: max(Self.width, contentWidth),
                                          direction: state.direction, in: screen.visibleFrame)
            : PanelGeometry.clamp(frame, to: screen.visibleFrame)
    }

    private func number(of screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    private func recordPosition() {
        guard let screen = currentScreen else { return }
        let visible = screen.visibleFrame
        state.screen = number(of: screen)
        // Content can change before or after restart; persist only the fixed mascot footprint.
        let frame = PanelGeometry.anchoredFrame(size: restingSize(in: visible),
                                                of: panel.frame, direction: state.direction)
        state.mascotAnchored = true
        state.left = Double(frame.minX - visible.minX)
        state.top = Double(visible.maxY - frame.maxY)
    }

    func windowDidMove(_ notification: Notification) {
        defer { updateListHover() }
        guard !adjustingFrame, !isDraggingDog else { return }
        if let screen = currentScreen {
            if updateMascotSize(for: screen.visibleFrame) { rebuildContent() }
            _ = applyAutoDirectionIfNeeded(in: screen)
        }
        resize()
        recordPosition()
        saveState()
    }

    /// A disconnected monitor or resolution change moves the panel back into a visible area.
    @objc private func screensChanged() {
        confetti.dismiss()
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(panel.frame) })
                ?? NSScreen.main ?? NSScreen.screens.first else { return }
        if updateMascotSize(for: screen.visibleFrame) { rebuildContent() }
        resize(to: screen)
        recordPosition()
        saveState()
    }
}
