import CoreGraphics
import Foundation

/// Pure CoreGraphics geometry for speech bubbles. The same paths drive the
/// on-screen SwiftUI layer and the PNG/JPEG/PDF renderer, so exports match
/// what the artist sees exactly.
///
/// Body and tail are merged with `CGPath.union`, producing a single closed
/// outline: the tail flows into the bubble with no interior border line.
enum BubbleGeometry {
    static let strokeWidth: CGFloat = 2

    static func outlinePath(for bubble: SpeechBubble) -> CGPath {
        let rect = bubble.frame.standardized
        guard rect.width > 1, rect.height > 1 else { return CGPath(rect: rect, transform: nil) }
        let wantsTail = bubble.showsTail && bubble.kind.supportsTail && !ellipseContains(rect, bubble.tailTip)

        switch bubble.kind {
        case .speech:
            let body = CGPath(ellipseIn: rect, transform: nil)
            guard wantsTail else { return body }
            return body.union(speechTail(rect: rect, tip: bubble.tailTip))
        case .thought:
            let cloud = cloudPath(rect: rect)
            guard wantsTail else { return cloud }
            let path = CGMutablePath()
            path.addPath(cloud)
            path.addPath(thoughtTrail(rect: rect, tip: bubble.tailTip))
            return path
        case .shout:
            let burst = burstPath(rect: rect, seed: bubble.id)
            guard wantsTail else { return burst }
            return burst.union(shoutTail(rect: rect, tip: bubble.tailTip))
        case .caption:
            return CGPath(rect: rect, transform: nil)
        }
    }

    /// Where text is laid out inside the bubble.
    static func textRect(for bubble: SpeechBubble) -> CGRect {
        let rect = bubble.frame.standardized
        let inset: CGFloat = switch bubble.kind {
        case .speech: 0.15
        case .thought: 0.2
        case .shout: 0.24
        case .caption: 0
        }
        if bubble.kind == .caption { return rect.insetBy(dx: 8, dy: 6) }
        return rect.insetBy(dx: rect.width * inset, dy: rect.height * inset)
    }

    // MARK: - Ellipse helpers

    static func ellipseContains(_ rect: CGRect, _ p: CGPoint) -> Bool {
        let rx = rect.width / 2, ry = rect.height / 2
        let dx = (p.x - rect.midX) / rx, dy = (p.y - rect.midY) / ry
        return dx * dx + dy * dy <= 1
    }

    /// Parametric angle on the ellipse facing point `p`.
    private static func angle(toward p: CGPoint, in rect: CGRect) -> CGFloat {
        atan2((p.y - rect.midY) / (rect.height / 2), (p.x - rect.midX) / (rect.width / 2))
    }

    private static func ellipsePoint(_ rect: CGRect, _ t: CGFloat, scale: CGFloat = 1) -> CGPoint {
        CGPoint(x: rect.midX + rect.width / 2 * scale * cos(t),
                y: rect.midY + rect.height / 2 * scale * sin(t))
    }

    private static func lerp(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    // MARK: - Speech

    private static func speechTail(rect: CGRect, tip: CGPoint) -> CGPath {
        let t = angle(toward: tip, in: rect)
        let spread: CGFloat = 0.26
        // Base points sit inside the ellipse so the union overlaps cleanly.
        let a = ellipsePoint(rect, t - spread, scale: 0.8)
        let b = ellipsePoint(rect, t + spread, scale: 0.8)
        // Gentle curve: bend both edges the same way for a hand-lettered look.
        let mid = lerp(lerp(a, b, 0.5), tip, 0.5)
        let dx = tip.x - mid.x, dy = tip.y - mid.y
        let length = max(hypot(dx, dy), 0.001)
        let bend = CGPoint(x: -dy / length * length * 0.12, y: dx / length * length * 0.12)
        let path = CGMutablePath()
        path.move(to: a)
        path.addQuadCurve(to: tip, control: CGPoint(x: lerp(a, tip, 0.5).x + bend.x, y: lerp(a, tip, 0.5).y + bend.y))
        path.addQuadCurve(to: b, control: CGPoint(x: lerp(b, tip, 0.5).x + bend.x, y: lerp(b, tip, 0.5).y + bend.y))
        path.closeSubpath()
        return path
    }

    // MARK: - Thought cloud

    private static func cloudPath(rect: CGRect) -> CGPath {
        let rx = rect.width / 2, ry = rect.height / 2
        let perimeter = CGFloat.pi * (3 * (rx + ry) - sqrt((3 * rx + ry) * (rx + 3 * ry)))
        let bumpCount = max(8, min(22, Int(perimeter / max(min(rx, ry) * 0.55, 12))))
        let bump = perimeter / CGFloat(bumpCount) * 0.62
        let inner = rect.insetBy(dx: bump * 0.9, dy: bump * 0.9)
        var cloud: CGPath = CGPath(ellipseIn: inner.insetBy(dx: -bump * 0.3, dy: -bump * 0.3), transform: nil)
        for i in 0..<bumpCount {
            let t = CGFloat(i) / CGFloat(bumpCount) * 2 * .pi
            let r = bump * (i.isMultiple(of: 2) ? 1.0 : 0.85)
            let c = CGPoint(x: inner.midX + inner.width / 2 * cos(t), y: inner.midY + inner.height / 2 * sin(t))
            cloud = cloud.union(CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2), transform: nil))
        }
        return cloud
    }

    private static func thoughtTrail(rect: CGRect, tip: CGPoint) -> CGPath {
        let edge = ellipsePoint(rect, angle(toward: tip, in: rect), scale: 1.05)
        let unit = min(rect.width, rect.height)
        let steps: [(CGFloat, CGFloat)] = [(0.22, 0.11), (0.58, 0.075), (0.92, 0.045)]
        let path = CGMutablePath()
        for (position, radiusFactor) in steps {
            let c = lerp(edge, tip, position)
            let r = max(unit * radiusFactor, 2.5)
            path.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        }
        return path
    }

    // MARK: - Shout burst

    private static func burstPath(rect: CGRect, seed: UUID) -> CGPath {
        let bytes = withUnsafeBytes(of: seed.uuid) { Array($0) }
        let spikes = max(12, min(26, Int((rect.width + rect.height) / 16)))
        let path = CGMutablePath()
        for i in 0..<(spikes * 2) {
            let t = CGFloat(i) / CGFloat(spikes * 2) * 2 * .pi
            let jitter = CGFloat(bytes[i % bytes.count]) / 255
            let scale: CGFloat = i.isMultiple(of: 2) ? 0.94 + 0.06 * jitter : 0.74 + 0.06 * jitter
            let p = ellipsePoint(rect, t, scale: scale)
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }

    private static func shoutTail(rect: CGRect, tip: CGPoint) -> CGPath {
        let t = angle(toward: tip, in: rect)
        let a = ellipsePoint(rect, t - 0.32, scale: 0.7)
        let b = ellipsePoint(rect, t + 0.32, scale: 0.7)
        let base = lerp(a, b, 0.5)
        // Unit vector across the tail (a → b) gives the lightning "jog".
        let w = max(hypot(b.x - a.x, b.y - a.y), 0.001)
        let n = CGPoint(x: (b.x - a.x) / w, y: (b.y - a.y) / w)
        let outer = lerp(base, tip, 0.5).offsetBy(dx: n.x * w * 0.38, dy: n.y * w * 0.38)
        let inner = lerp(base, tip, 0.42).offsetBy(dx: n.x * w * 0.02, dy: n.y * w * 0.02)
        let path = CGMutablePath()
        path.move(to: a)
        path.addLine(to: inner)
        path.addLine(to: tip)
        path.addLine(to: outer)
        path.addLine(to: b)
        path.closeSubpath()
        return path
    }
}

private extension CGPoint {
    func offsetBy(dx: CGFloat, dy: CGFloat) -> CGPoint { CGPoint(x: x + dx, y: y + dy) }
}
