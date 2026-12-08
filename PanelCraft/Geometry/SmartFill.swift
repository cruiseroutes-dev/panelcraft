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
/// 4. **Strokes**: the region is turned into a few zig-zag PencilKit strokes
///    (`FillStrokePlan`) that cover it edge to edge.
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

/// A filled region as zig-zag stroke paths in page coordinates.
struct FillStrokePlan: Sendable {
    /// Each path is one stroke. Corner points are repeated three times so the
    /// B-spline PencilKit draws through them passes exactly through each corner.
    var paths: [[CGPoint]]
    /// Stroke width, in points.
    var width: CGFloat

    /// - Parameters:
    ///   - origin: page position of the mask's top-left pixel corner.
    ///   - scale: mask pixels per point.
    static func make(from region: SmartFill.Mask, origin: CGPoint, scale: CGFloat) -> FillStrokePlan {
        let w = region.width, h = region.height
        // Bands of rows, each covered by one horizontal pass; passes overlap.
        let bandPixels = max(2, Int((scale * 0.75).rounded()))
        let bandHeight = CGFloat(bandPixels) / scale
        let strokeWidth = bandHeight * 1.6
        let cap = strokeWidth / 2

        struct Run { var x0: Int; var x1: Int }
        struct Chain { var runs: [(run: Run, centerY: CGFloat)]; var last: Run; var band: Int }

        var open: [Chain] = []
        var finished: [Chain] = []
        var band = 0
        var y0 = 0
        while y0 < h {
            let y1 = min(h, y0 + bandPixels)
            // Union of the band's rows, so thin horizontal details aren't skipped.
            var row = [UInt8](repeating: 0, count: w)
            for y in y0..<y1 {
                let base = y * w
                for x in 0..<w where region.bits[base + x] != 0 { row[x] = 1 }
            }
            var runs: [Run] = []
            var x = 0
            while x < w {
                if row[x] != 0 {
                    let start = x
                    while x < w, row[x] != 0 { x += 1 }
                    runs.append(Run(x0: start, x1: x - 1))
                } else {
                    x += 1
                }
            }
            let centerY = origin.y + (CGFloat(y0) + CGFloat(y1 - y0) / 2) / scale
            var claimed = Set<Int>()
            var nextOpen: [Chain] = []
            for run in runs {
                if let index = open.indices.first(where: { !claimed.contains($0)
                        && open[$0].band == band - 1
                        && open[$0].last.x0 <= run.x1 && run.x0 <= open[$0].last.x1 }) {
                    claimed.insert(index)
                    var chain = open[index]
                    chain.runs.append((run, centerY))
                    chain.last = run
                    chain.band = band
                    nextOpen.append(chain)
                } else {
                    nextOpen.append(Chain(runs: [(run, centerY)], last: run, band: band))
                }
            }
            for index in open.indices where !claimed.contains(index) { finished.append(open[index]) }
            open = nextOpen
            band += 1
            y0 = y1
        }
        finished.append(contentsOf: open)

        let paths = finished.map { chain -> [CGPoint] in
            var points: [CGPoint] = []
            for (k, item) in chain.runs.enumerated() {
                var left = origin.x + CGFloat(item.run.x0) / scale + cap
                var right = origin.x + CGFloat(item.run.x1 + 1) / scale - cap
                if right < left { left = (left + right) / 2; right = left }
                let a = CGPoint(x: left, y: item.centerY), b = CGPoint(x: right, y: item.centerY)
                let (first, second) = k.isMultiple(of: 2) ? (a, b) : (b, a)
                points += [first, first, first, second, second, second]
            }
            return points
        }
        return FillStrokePlan(paths: paths, width: strokeWidth)
    }
}
