import CoreGraphics
import Foundation

/// Paint-bucket region finding on a rasterised panel ("smart" fill).
///
/// 1. **Gap closing**: line art is thickened by the gap radius, so small
///    breaks in a contour don't let the fill leak out. If that would block
///    the tapped spot (a very narrow area), smaller radii are tried.
/// 2. **Flood fill** from the tapped pixel.
/// 3. **Grow back** by the gap radius plus a little, up to and just under the
///    lines (but never across them), so no white halo is left between colour
///    and line art.
/// 4. **Outline**: the region is traced into vector outlines (`FillOutline`)
///    and saved as a solid `PanelFill` shape.
///
/// Pure value-type code: safe to run off the main thread.
enum SmartFill {
    struct Mask: Sendable {
        let width: Int
        let height: Int
        /// 1 = set.
        var bits: [UInt8]
    }

    /// `lines`: 1 where there is line art. Returns the region to fill, or nil
    /// when the tapped pixel is on a line.
    static func region(lines: Mask, seedX: Int, seedY: Int, gapRadius: Int) -> Mask? {
        let w = lines.width, h = lines.height
        guard w > 0, h > 0, seedX >= 0, seedY >= 0, seedX < w, seedY < h else { return nil }
        guard lines.bits[seedY * w + seedX] == 0 else { return nil }

        let distance = gapRadius > 0 ? chamferDistance(from: lines) : []
        var radius = gapRadius
        while true {
            // 3-4 chamfer: orthogonal steps cost 3.
            let limit = radius * 3
            let blocked: (Int) -> Bool = { i in
                lines.bits[i] != 0 || (radius > 0 && distance[i] <= limit)
            }
            if !blocked(seedY * w + seedX) {
                var filled = flood(width: w, height: h, seed: seedY * w + seedX, blocked: blocked)
                growUnderLines(&filled, lines: lines, steps: radius + 2)
                return filled
            }
            if radius == 0 { return nil }
            radius /= 2
        }
    }

    /// Marks every pixel whose centre lies outside `shape` as a wall.
    static func addWalls(outside shape: PanelShape, to mask: inout Mask, origin: CGPoint, scale: CGFloat) {
        guard !shape.isRectangle else { return }  // the mask already is the panel
        let w = mask.width, h = mask.height
        for y in 0..<h {
            let py = origin.y + (CGFloat(y) + 0.5) / scale
            for x in 0..<w where mask.bits[y * w + x] == 0 {
                let p = CGPoint(x: origin.x + (CGFloat(x) + 0.5) / scale, y: py)
                if !shape.contains(p) { mask.bits[y * w + x] = 1 }
            }
        }
    }

    // MARK: Steps

    private static func flood(width w: Int, height h: Int, seed: Int, blocked: (Int) -> Bool) -> Mask {
        var bits = [UInt8](repeating: 0, count: w * h)
        var stack = [seed]
        bits[seed] = 1
        while let i = stack.popLast() {
            let x = i % w, y = i / w
            if x > 0, bits[i - 1] == 0, !blocked(i - 1) { bits[i - 1] = 1; stack.append(i - 1) }
            if x < w - 1, bits[i + 1] == 0, !blocked(i + 1) { bits[i + 1] = 1; stack.append(i + 1) }
            if y > 0, bits[i - w] == 0, !blocked(i - w) { bits[i - w] = 1; stack.append(i - w) }
            if y < h - 1, bits[i + w] == 0, !blocked(i + w) { bits[i + w] = 1; stack.append(i + w) }
        }
        return Mask(width: w, height: h, bits: bits)
    }

    /// Breadth-first growth of `steps` pixels. Growth may enter line pixels
    /// (so colour tucks under the lines) but never continues out of them, so
    /// it can't cross a line into the neighbouring area.
    private static func growUnderLines(_ region: inout Mask, lines: Mask, steps: Int) {
        let w = region.width, h = region.height
        var frontier: [Int] = []
        for i in 0..<(w * h) where region.bits[i] != 0 && lines.bits[i] == 0 { frontier.append(i) }
        for _ in 0..<steps {
            var next: [Int] = []
            func visit(_ j: Int) {
                guard region.bits[j] == 0 else { return }
                region.bits[j] = 1
                if lines.bits[j] == 0 { next.append(j) }
            }
            for i in frontier {
                let x = i % w, y = i / w
                if x > 0 { visit(i - 1) }
                if x < w - 1 { visit(i + 1) }
                if y > 0 { visit(i - w) }
                if y < h - 1 { visit(i + w) }
            }
            if next.isEmpty { break }
            frontier = next
        }
    }

    /// Approximate Euclidean distance (×3) to the nearest line pixel, two-pass 3-4 chamfer.
    private static func chamferDistance(from lines: Mask) -> [Int32] {
        let w = lines.width, h = lines.height
        let far = Int32.max / 4
        var d = lines.bits.map { $0 != 0 ? Int32(0) : far }
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                var v = d[i]
                if x > 0 { v = min(v, d[i - 1] + 3) }
                if y > 0 {
                    v = min(v, d[i - w] + 3)
                    if x > 0 { v = min(v, d[i - w - 1] + 4) }
                    if x < w - 1 { v = min(v, d[i - w + 1] + 4) }
                }
                d[i] = v
            }
        }
        for y in stride(from: h - 1, through: 0, by: -1) {
            for x in stride(from: w - 1, through: 0, by: -1) {
                let i = y * w + x
                var v = d[i]
                if x < w - 1 { v = min(v, d[i + 1] + 3) }
                if y < h - 1 {
                    v = min(v, d[i + w] + 3)
                    if x < w - 1 { v = min(v, d[i + w + 1] + 4) }
                    if x > 0 { v = min(v, d[i + w - 1] + 4) }
                }
                d[i] = v
            }
        }
        return d
    }
}

/// Turns a filled pixel region into vector outlines.
enum FillOutline {
    /// Closed outlines of `region` in page coordinates: the outer edge and the
    /// edge of every hole. Fill them with the even-odd rule.
    /// - Parameters:
    ///   - origin: page position of the mask's top-left pixel corner.
    ///   - scale: mask pixels per point.
    static func rings(of region: SmartFill.Mask, origin: CGPoint, scale: CGFloat) -> [[CGPoint]] {
        let w = region.width, h = region.height
        guard w > 0, h > 0 else { return [] }
        let columns = w + 1  // corner grid is (w + 1) × (h + 1)
        func inside(_ x: Int, _ y: Int) -> Bool {
            x >= 0 && y >= 0 && x < w && y < h && region.bits[y * w + x] != 0
        }

        // Every pixel edge between inside and outside, oriented clockwise
        // around the inside. Each corner then has as many edges in as out,
        // so the edges link up into closed loops.
        var outgoing: [Int: [Int]] = [:]
        var starts: [Int] = []
        func add(_ ax: Int, _ ay: Int, _ bx: Int, _ by: Int) {
            let a = ay * columns + ax
            if outgoing[a] == nil { starts.append(a) }
            outgoing[a, default: []].append(by * columns + bx)
        }
        for y in 0..<h {
            for x in 0..<w where region.bits[y * w + x] != 0 {
                if !inside(x, y - 1) { add(x, y, x + 1, y) }
                if !inside(x + 1, y) { add(x + 1, y, x + 1, y + 1) }
                if !inside(x, y + 1) { add(x + 1, y + 1, x, y + 1) }
                if !inside(x - 1, y) { add(x, y + 1, x, y) }
            }
        }

        var rings: [[CGPoint]] = []
        let tolerance = 0.75 / scale  // smooths pixel stairs into straight or diagonal lines
        for start in starts {
            while let first = outgoing[start]?.popLast() {
                var corners = [start, first]
                var current = first
                var guardCount = 0
                while current != start, let next = outgoing[current]?.popLast() {
                    corners.append(next)
                    current = next
                    guardCount += 1
                    if guardCount > 50_000_000 { break }
                }
                let points = corners.map { corner -> CGPoint in
                    CGPoint(x: origin.x + CGFloat(corner % columns) / scale,
                            y: origin.y + CGFloat(corner / columns) / scale)
                }
                var ring = simplify(points, tolerance: tolerance)
                if ring.count > 1, ring.first == ring.last { ring.removeLast() }
                if ring.count >= 3 { rings.append(ring.map { Self.rounded($0) }) }
            }
        }
        return rings
    }

    /// Keeps saved files small: 1/100 pt is far below anything visible.
    private static func rounded(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x * 100).rounded() / 100, y: (p.y * 100).rounded() / 100)
    }

    /// Douglas–Peucker line simplification (iterative).
    private static func simplify(_ points: [CGPoint], tolerance: CGFloat) -> [CGPoint] {
        guard points.count > 3 else { return points }
        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true
        // A closed loop starts and ends at the same point; split it at the
        // farthest point so both halves have a real baseline.
        var stack: [(Int, Int)] = []
        if points.first == points.last {
            let far = points.indices.max { distance(points[$0], points[0]) < distance(points[$1], points[0]) } ?? 0
            keep[far] = true
            stack = [(0, far), (far, points.count - 1)]
        } else {
            stack = [(0, points.count - 1)]
        }
        while let span = stack.popLast() {
            let (a, b) = span
            guard b > a + 1 else { continue }
            var maxDistance: CGFloat = 0
            var index = a
            for i in (a + 1)..<b {
                let d = distance(points[i], toSegment: points[a], points[b])
                if d > maxDistance { maxDistance = d; index = i }
            }
            if maxDistance > tolerance {
                keep[index] = true
                stack.append((a, index))
                stack.append((index, b))
            }
        }
        return points.indices.filter { keep[$0] }.map { points[$0] }
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    private static func distance(_ p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return distance(p, a) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared))
        return distance(p, CGPoint(x: a.x + t * dx, y: a.y + t * dy))
    }
}

/// Draws panel fills; shared by the editor and every exporter.
enum PanelFillRenderer {
    /// Draws one panel's fills, clipped to the panel, at the Color layer's opacity.
    static func draw(_ panel: ComicPanel, shape: PanelShape, in ctx: CGContext) {
        guard !panel.fills.isEmpty else { return }
        let colorLayer = panel.layer(.color)
        guard colorLayer?.isVisible ?? true else { return }
        ctx.saveGState()
        ctx.addPath(shape.path)
        ctx.clip()
        ctx.setAlpha(CGFloat(colorLayer?.opacity ?? 1))
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        for fill in panel.fills {
            ctx.addPath(fill.path)
            ctx.setFillColor(fill.color.cgColor)
            ctx.fillPath(using: .evenOdd)
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    /// The topmost fill of `panel` covering `point`, if any.
    static func fill(at point: CGPoint, in panel: ComicPanel) -> PanelFill? {
        panel.fills.last { $0.path.contains(point, using: .evenOdd) }
    }
}
