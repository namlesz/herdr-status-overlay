import Foundation
import CoreGraphics


/// Pure screen bounds calculation shared by the AppKit panel and headless checks.
public enum PanelGeometry {
    public static func mascotSide(baseSide: CGFloat, scalePercent: Int, in visibleFrame: CGRect) -> CGFloat {
        let requested = baseSide * CGFloat(scalePercent) / 100
        let maxPanelHeight = visibleFrame.height * 0.4
        let contentViewport = min(80, max(0, maxPanelHeight - 4 - baseSide))
        let available = min(max(0, visibleFrame.width - 16), max(0, maxPanelHeight - 4 - contentViewport))
        return min(requested, available)
    }

    public static func anchoredFrame(size: CGSize, of frame: CGRect, direction: PanelDirection) -> CGRect {
        CGRect(x: direction.extendsLeft ? frame.maxX - size.width : frame.minX,
               y: direction.extendsUp ? frame.minY : frame.maxY - size.height,
               width: size.width, height: size.height)
    }

    public static func clamp(_ frame: CGRect, to visible: CGRect) -> CGRect {
        let width = min(frame.width, visible.width)
        let height = min(frame.height, visible.height * 0.4)
        return CGRect(x: min(max(frame.minX, visible.minX), visible.maxX - width),
                      y: min(max(frame.maxY - height, visible.minY), visible.maxY - height),
                      width: width, height: height)
    }

    /// Reserve the expanded footprint even when collapsed, so hover never moves the mascot.
    public static func autoHideFrame(_ frame: CGRect, expandedWidth: CGFloat,
                                     direction: PanelDirection = .topLeft,
                                     in visible: CGRect) -> CGRect {
        let size = CGSize(width: min(expandedWidth, visible.width), height: visible.height * 0.4)
        let footprint = clamp(anchoredFrame(size: size, of: frame, direction: direction), to: visible)
        return anchoredFrame(size: CGSize(width: min(frame.width, footprint.width),
                                          height: min(frame.height, footprint.height)),
                             of: footprint, direction: direction)
    }

    /// Selects the expansion direction pointing inward from the mascot's screen quadrant.
    public static func automaticDirection(for mascotFrame: CGRect, in visible: CGRect) -> PanelDirection {
        let extendsLeft = mascotFrame.midX >= visible.midX
        let extendsUp = mascotFrame.midY <= visible.midY
        switch (extendsLeft, extendsUp) {
        case (true, true): return .topLeft
        case (false, true): return .topRight
        case (true, false): return .bottomLeft
        case (false, false): return .bottomRight
        }
    }

    /// Gently snaps a finished drag to the screen margin when released close to an edge.
    public static func snap(_ frame: CGRect, to visible: CGRect,
                            margin: CGFloat = 16, threshold: CGFloat = 18) -> CGRect {
        var result = frame
        if visible.width >= frame.width + 2 * margin {
            let leftTarget = visible.minX + margin
            let rightTarget = visible.maxX - margin - frame.width
            if abs(frame.minX - leftTarget) <= threshold {
                result.origin.x = leftTarget
            } else if abs(frame.minX - rightTarget) <= threshold {
                result.origin.x = rightTarget
            }
        }
        if visible.height >= frame.height + 2 * margin {
            let bottomTarget = visible.minY + margin
            let topTarget = visible.maxY - margin - frame.height
            if abs(frame.minY - bottomTarget) <= threshold {
                result.origin.y = bottomTarget
            } else if abs(frame.minY - topTarget) <= threshold {
                result.origin.y = topTarget
            }
        }
        return clamp(result, to: visible)
    }
}
