import CoreGraphics

/// A panel's outline: a convex polygon in page coordinates, clockwise on
/// screen (y down), so the inside is on the right of each edge's direction.
/// Rectangles are the common case; slanted gutters cut panels into other
/// convex shapes (see `PanelLayoutEngine`).
struct PanelShape: Hashable, Sendable {
    var points: [CGPoint]

    init(points: [CGPoint]) { self.points = points }

    init(rect: CGRect) {
        points = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                  CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
    }

    var isEmpty: Bool { points.count < 3 }

    var bounds: CGRect {
        guard let first = points.first else { return .null }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    var path: CGPath {
        let path = CGMutablePath()
        if !isEmpty {
            path.addLines(between: points)
            path.closeSubpath()
        }
        return path
    }

    func contains(_ p: CGPoint) -> Bool {
        guard !isEmpty else { return false }
        let n = points.count
        for i in 0..<n {
            let a = points[i], b = points[i + 1 == n ? 0 : i + 1]
            if (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x) < 0 { return false }
        }
        return true
    }

    /// An upright rectangle (no tilted sides).
    var isRectangle: Bool {
        points.count == 4 && edgePairs.allSatisfy { a, b in abs(a.x - b.x) < 0.001 || abs(a.y - b.y) < 0.001 }
    }

    func offsetBy(dx: CGFloat, dy: CGFloat) -> PanelShape {
        PanelShape(points: points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) })
    }

    /// Consecutive point pairs, closing back to the start.
    var edgePairs: [(CGPoint, CGPoint)] {
        points.indices.map { (points[$0], points[($0 + 1) % points.count]) }
    }

    struct Edge {
        var start: CGPoint
        var end: CGPoint
        /// Which side of the panel this edge faces (by its outward direction).
        var side: PanelEdge
        var midpoint: CGPoint { CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2) }
        /// Unit normal pointing into the panel.
        var inward: CGPoint {
            let d = end - start
            let length = max(hypot(d.x, d.y), 0.0001)
            return CGPoint(x: -d.y / length, y: d.x / length)
        }
    }

    var edges: [Edge] {
        edgePairs.map { a, b in Edge(start: a, end: b, side: Self.side(facing: b - a)) }
    }

    /// Outward normal of an edge running along `d` → the side it faces.
    static func side(facing d: CGPoint) -> PanelEdge {
        let outward = CGPoint(x: d.y, y: -d.x)
        if abs(outward.y) >= abs(outward.x) {
            return outward.y < 0 ? .top : .bottom
        }
        return outward.x < 0 ? .left : .right
    }

    /// Moves each edge inward by its own distance (0 keeps an edge in place)
    /// and returns the smaller polygon. Corners stay sharp (mitred).
    func inset(by distance: (Edge) -> CGFloat) -> PanelShape {
        let edges = self.edges
        guard edges.count >= 3 else { return self }
        let lines = edges.map { edge -> (CGPoint, CGPoint) in
            let t = distance(edge), n = edge.inward
            let shift = CGPoint(x: n.x * t, y: n.y * t)
            return (edge.start + shift, edge.end + shift)
        }
        var result: [CGPoint] = []
        for i in lines.indices {
            let previous = lines[(i + lines.count - 1) % lines.count]
            result.append(Self.intersection(previous, lines[i]) ?? lines[i].0)
        }
        return PanelShape(points: result)
    }

    /// Keeps the part of the shape on the inner side of the infinite line
    /// a → b: the side a clockwise shape's inside lies on for its own edges
    /// (`cross(b - a, p - a) >= 0`, the side `Edge.inward` points to).
    /// Sutherland–Hodgman; convexity and orientation are preserved.
    func clipped(insideOf a: CGPoint, _ b: CGPoint) -> PanelShape {
        guard !isEmpty else { return self }
        let d = b - a
        func inside(_ p: CGPoint) -> Bool { Self.cross(d, p - a) >= -0.0001 }
        var output: [CGPoint] = []
        for (p, q) in edgePairs {
            let pIn = inside(p), qIn = inside(q)
            if pIn { output.append(p) }
            if pIn != qIn, let x = Self.intersection((a, b), (p, q)) { output.append(x) }
        }
        return PanelShape(points: output).cleaned()
    }

    /// Drops repeated and collinear points left behind by clipping.
    func cleaned() -> PanelShape {
        var pts: [CGPoint] = []
        for p in points where pts.last.map({ hypot($0.x - p.x, $0.y - p.y) > 0.01 }) ?? true { pts.append(p) }
        if pts.count > 1, let first = pts.first, let last = pts.last, hypot(first.x - last.x, first.y - last.y) <= 0.01 {
            pts.removeLast()
        }
        var changed = true
        while changed, pts.count > 3 {
            changed = false
            for i in pts.indices {
                let a = pts[(i + pts.count - 1) % pts.count], b = pts[i], c = pts[(i + 1) % pts.count]
                let ab = b - a, bc = c - b
                if abs(Self.cross(ab, bc)) <= 0.0001 * max(hypot(ab.x, ab.y) * hypot(bc.x, bc.y), 1) {
                    pts.remove(at: i)
                    changed = true
                    break
                }
            }
        }
        return PanelShape(points: pts)
    }

    static func cross(_ u: CGPoint, _ v: CGPoint) -> CGFloat { u.x * v.y - u.y * v.x }

    /// Where the infinite lines through two segments meet (nil if parallel).
    static func intersection(_ l1: (CGPoint, CGPoint), _ l2: (CGPoint, CGPoint)) -> CGPoint? {
        let r = l1.1 - l1.0, s = l2.1 - l2.0
        let denominator = cross(r, s)
        guard abs(denominator) > 1e-9 else { return nil }
        let t = cross(l2.0 - l1.0, s) / denominator
        return CGPoint(x: l1.0.x + t * r.x, y: l1.0.y + t * r.y)
    }
}

extension CGPoint {
    static func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
}
