import CoreGraphics
import Foundation

/// A guillotine (recursive split) tree describing a page's panel layout.
///
/// Leaves reference a `ComicPanel` by id. Containers lay their children out
/// either side by side (`.columns`) or stacked (`.rows`) using `fractions`
/// of the space left after subtracting the uniform gutters. Because panel
/// rectangles are *derived* from this tree, dragging a shared border only
/// changes two neighbouring fractions: both adjacent panels resize together
/// and the gutter between them stays exactly `gutterWidth` wide.
struct LayoutNode: Codable, Hashable, Identifiable, Sendable {
    enum Axis: String, Codable, Sendable {
        /// Children placed left → right (dividers are vertical lines).
        case columns
        /// Children placed top → bottom (dividers are horizontal lines).
        case rows

        var perpendicular: Axis { self == .columns ? .rows : .columns }
    }

    var id: UUID = UUID()
    var panelID: UUID?
    var axis: Axis = .rows
    var fractions: [Double] = []
    var children: [LayoutNode] = []
    /// Tilt of each gutter (between child `i` and `i + 1`), in points: how far
    /// the gutter's far end is shifted relative to its near end. For a vertical
    /// gutter, the top moves right by half of it and the bottom left by half;
    /// for a horizontal gutter, the left end moves up and the right end down.
    /// 0 = straight. May be shorter than the gutter count (missing = 0).
    var slants: [Double] = []

    func slant(at index: Int) -> Double { slants.indices.contains(index) ? slants[index] : 0 }

    /// Pads `slants` so it has an entry for every gutter.
    private mutating func padSlants() {
        let count = max(children.count - 1, 0)
        if slants.count < count { slants += Array(repeating: 0, count: count - slants.count) }
        if slants.count > count { slants.removeLast(slants.count - count) }
    }

    private enum CodingKeys: String, CodingKey { case id, panelID, axis, fractions, children, slants }

    init(id: UUID = UUID(), panelID: UUID? = nil, axis: Axis = .rows, fractions: [Double] = [],
         children: [LayoutNode] = [], slants: [Double] = []) {
        self.id = id
        self.panelID = panelID
        self.axis = axis
        self.fractions = fractions
        self.children = children
        self.slants = slants
    }

    /// Layouts saved before slanted gutters existed have no `slants` key.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        panelID = try c.decodeIfPresent(UUID.self, forKey: .panelID)
        axis = try c.decodeIfPresent(Axis.self, forKey: .axis) ?? .rows
        fractions = try c.decodeIfPresent([Double].self, forKey: .fractions) ?? []
        children = try c.decodeIfPresent([LayoutNode].self, forKey: .children) ?? []
        slants = try c.decodeIfPresent([Double].self, forKey: .slants) ?? []
    }

    var isLeaf: Bool { panelID != nil }

    static func leaf(_ panelID: UUID) -> LayoutNode {
        LayoutNode(panelID: panelID)
    }

    static func split(_ axis: Axis, _ children: [LayoutNode], fractions: [Double]? = nil,
                      slants: [Double] = []) -> LayoutNode {
        precondition(!children.isEmpty)
        if children.count == 1 { return children[0] }
        let f = fractions ?? Array(repeating: 1.0 / Double(children.count), count: children.count)
        return LayoutNode(panelID: nil, axis: axis, fractions: LayoutNode.normalized(f), children: children,
                          slants: slants)
    }

    /// Panel ids in reading order (left→right, top→bottom).
    var panelIDs: [UUID] {
        if let panelID { return [panelID] }
        return children.flatMap(\.panelIDs)
    }

    static func normalized(_ values: [Double]) -> [Double] {
        let clean = values.map { $0.isFinite && $0 > 0 ? $0 : 0.0001 }
        let sum = clean.reduce(0, +)
        guard sum > 0 else { return Array(repeating: 1.0 / Double(max(values.count, 1)), count: values.count) }
        return clean.map { $0 / sum }
    }

    // MARK: Lookup / mutation

    func node(withID id: UUID) -> LayoutNode? {
        if self.id == id { return self }
        for child in children {
            if let found = child.node(withID: id) { return found }
        }
        return nil
    }

    @discardableResult
    mutating func modifyNode(withID id: UUID, _ body: (inout LayoutNode) -> Void) -> Bool {
        if self.id == id {
            body(&self)
            return true
        }
        for index in children.indices where children[index].modifyNode(withID: id, body) {
            return true
        }
        return false
    }

    /// Re-maps every leaf's panel id (used when duplicating pages).
    func remappingPanels(_ map: [UUID: UUID]) -> LayoutNode {
        var copy = self
        copy.id = UUID()
        if let panelID { copy.panelID = map[panelID] ?? panelID }
        copy.children = children.map { $0.remappingPanels(map) }
        return copy
    }

    /// Splits the leaf holding `panelID` in two along `axis`. When the parent
    /// already flows along that axis, the new panel becomes a sibling so the
    /// tree stays flat (and every border remains individually draggable).
    @discardableResult
    mutating func split(panelID target: UUID, newPanelID: UUID, axis splitAxis: Axis) -> Bool {
        if let panelID {
            guard panelID == target else { return false }
            self = .split(splitAxis, [.leaf(panelID), .leaf(newPanelID)])
            return true
        }
        if let index = children.firstIndex(where: { $0.panelID == target }) {
            if axis == splitAxis {
                let half = fractions[index] / 2
                padSlants()
                fractions[index] = half
                fractions.insert(half, at: index + 1)
                children.insert(.leaf(newPanelID), at: index + 1)
                // New straight gutter between the halves.
                slants.insert(0, at: index)
            } else {
                children[index] = .split(splitAxis, [.leaf(target), .leaf(newPanelID)])
            }
            return true
        }
        for index in children.indices where children[index].split(panelID: target, newPanelID: newPanelID, axis: splitAxis) {
            return true
        }
        return false
    }

    /// Removes a panel; its space goes to the neighbouring panel. Returns false
    /// if the panel is the only one left (the root leaf can't be removed).
    @discardableResult
    mutating func remove(panelID target: UUID) -> Bool {
        guard !isLeaf else { return false }
        if let index = children.firstIndex(where: { $0.panelID == target }) {
            let freed = fractions[index]
            padSlants()
            // The gutter between this panel and the neighbour that grows goes away.
            if !slants.isEmpty { slants.remove(at: index > 0 ? index - 1 : 0) }
            children.remove(at: index)
            fractions.remove(at: index)
            let neighbour = index > 0 ? index - 1 : 0
            fractions[neighbour] += freed
            fractions = LayoutNode.normalized(fractions)
            if children.count == 1 { self = children[0] }
            return true
        }
        for index in children.indices where children[index].remove(panelID: target) {
            flattenChild(at: index)
            return true
        }
        return false
    }

    /// If a child collapsed into a container that flows along our own axis,
    /// splice its children into ours (scaled by its fraction).
    private mutating func flattenChild(at index: Int) {
        let child = children[index]
        guard !child.isLeaf, child.axis == axis else { return }
        let scale = fractions[index]
        padSlants()
        var inner = child
        inner.padSlants()
        slants.insert(contentsOf: inner.slants, at: index)
        children.replaceSubrange(index...index, with: child.children)
        fractions.replaceSubrange(index...index, with: child.fractions.map { $0 * scale })
        fractions = LayoutNode.normalized(fractions)
    }
}

/// A draggable gutter between child `index` and `index + 1` of a container.
struct PanelDivider: Identifiable, Hashable, Sendable {
    var id: String { "\(nodeID.uuidString)-\(index)" }
    let nodeID: UUID
    let index: Int
    let axis: LayoutNode.Axis
    /// The gutter as if it were straight, in page coordinates.
    let gutterRect: CGRect
    /// The gutter as drawn (tilted when `slant` isn't 0).
    let gutterShape: PanelShape
    /// Ends of the gutter's centre line: top → bottom for a vertical gutter,
    /// left → right for a horizontal one.
    let start: CGPoint
    let end: CGPoint
    /// Tilt in effect (the stored one, limited to ±`maxSlant`).
    let slant: CGFloat
    /// Largest tilt that keeps both neighbouring panels a sensible size.
    let maxSlant: CGFloat
    /// Container length minus gutters: the space the fractions divide.
    let availableLength: CGFloat

    var center: CGPoint { CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2) }
}

struct PageLayout: Sendable {
    /// Bounding box of each panel's shape.
    var panelFrames: [UUID: CGRect] = [:]
    /// Each panel's outline (rectangular unless a gutter is tilted).
    var panelShapes: [UUID: PanelShape] = [:]
    var dividers: [PanelDivider] = []

    func shape(of panelID: UUID) -> PanelShape? {
        panelShapes[panelID] ?? panelFrames[panelID].map { PanelShape(rect: $0) }
    }
}

enum PanelLayoutEngine {
    /// Smallest size a panel can be dragged down to, in points.
    static let minimumPanelLength: CGFloat = 36

    static func compute(root: LayoutNode, contentRect: CGRect, gutter: CGFloat) -> PageLayout {
        var result = PageLayout()
        visit(root, rect: contentRect, shape: PanelShape(rect: contentRect), gutter: max(0, gutter), into: &result)
        return result
    }

    /// `rect` is the node's straight-gutter rectangle (the fractions divide
    /// it); `shape` is its actual outline once tilted gutters above it cut it.
    private static func visit(_ node: LayoutNode, rect: CGRect, shape: PanelShape, gutter: CGFloat,
                              into result: inout PageLayout) {
        if let panelID = node.panelID {
            let rounded = PanelShape(points: shape.points.map(quarter)).cleaned()
            result.panelShapes[panelID] = rounded
            result.panelFrames[panelID] = rounded.isEmpty ? rect.integralIfNeeded : rounded.bounds
            return
        }
        let count = node.children.count
        guard count > 0 else { return }
        let fractions = LayoutNode.normalized(node.fractions.count == count
            ? node.fractions
            : Array(repeating: 1, count: count))
        let length = node.axis == .columns ? rect.width : rect.height
        let available = max(0, length - gutter * CGFloat(count - 1))
        let sizes = fractions.map { available * CGFloat($0) }
        let half = gutter / 2

        // Each gutter's two boundary lines (as "inside of" lines for clipping).
        var beforeCuts: [(CGPoint, CGPoint)] = []  // keeps child i (left / top)
        var afterCuts: [(CGPoint, CGPoint)] = []   // keeps child i + 1 (right / bottom)
        var cursor = node.axis == .columns ? rect.minX : rect.minY
        for index in 0..<(count - 1) {
            cursor += sizes[index]
            let centre = cursor + half
            let maxSlant = 0.9 * min(sizes[index], sizes[index + 1])
            let slant = min(max(CGFloat(node.slant(at: index)), -maxSlant), maxSlant)
            // Centre line A → B, and n = the unit normal on its inner side
            // (left for a vertical gutter, down for a horizontal one).
            let a: CGPoint, b: CGPoint
            switch node.axis {
            case .columns:
                a = CGPoint(x: centre + slant / 2, y: rect.minY)
                b = CGPoint(x: centre - slant / 2, y: rect.maxY)
            case .rows:
                a = CGPoint(x: rect.minX, y: centre - slant / 2)
                b = CGPoint(x: rect.maxX, y: centre + slant / 2)
            }
            let d = b - a
            let len = max(hypot(d.x, d.y), 0.0001)
            let n = CGPoint(x: -d.y / len * half, y: d.x / len * half)
            let plus = (a + n, b + n), minus = (b - n, a - n)
            switch node.axis {
            case .columns:  // n points left
                beforeCuts.append(plus)
                afterCuts.append(minus)
            case .rows:     // n points down
                beforeCuts.append(minus)
                afterCuts.append(plus)
            }

            let gutterRect: CGRect = switch node.axis {
            case .columns: CGRect(x: cursor, y: rect.minY, width: gutter, height: rect.height)
            case .rows: CGRect(x: rect.minX, y: cursor, width: rect.width, height: gutter)
            }
            // The gutter strip, and its centre line, within this container.
            var strip = shape
            if node.axis == .columns {
                strip = strip.clipped(insideOf: minus.1, minus.0).clipped(insideOf: plus.1, plus.0)
            } else {
                strip = strip.clipped(insideOf: plus.1, plus.0).clipped(insideOf: minus.1, minus.0)
            }
            let ends = clip(segment: (a, b), to: shape) ?? (a, b)
            result.dividers.append(PanelDivider(
                nodeID: node.id, index: index, axis: node.axis,
                gutterRect: gutterRect, gutterShape: strip,
                start: ends.0, end: ends.1, slant: slant, maxSlant: maxSlant,
                availableLength: available))
            cursor += gutter
        }

        cursor = node.axis == .columns ? rect.minX : rect.minY
        for (index, child) in node.children.enumerated() {
            let size = sizes[index]
            let childRect: CGRect = switch node.axis {
            case .columns: CGRect(x: cursor, y: rect.minY, width: size, height: rect.height)
            case .rows: CGRect(x: rect.minX, y: cursor, width: rect.width, height: size)
            }
            var childShape = shape
            if index > 0 { childShape = childShape.clipped(insideOf: afterCuts[index - 1].0, afterCuts[index - 1].1) }
            if index < count - 1 { childShape = childShape.clipped(insideOf: beforeCuts[index].0, beforeCuts[index].1) }
            visit(child, rect: childRect, shape: childShape, gutter: gutter, into: &result)
            cursor += size + gutter
        }
    }

    /// The part of segment a → b inside a convex shape.
    private static func clip(segment: (CGPoint, CGPoint), to shape: PanelShape) -> (CGPoint, CGPoint)? {
        let (a, b) = segment
        let d = b - a
        var t0: CGFloat = 0, t1: CGFloat = 1
        for (p, q) in shape.edgePairs {
            let e = q - p
            // Inside when cross(e, a + t d - p) >= 0: c0 + t c1 >= 0.
            let c0 = PanelShape.cross(e, a - p), c1 = PanelShape.cross(e, d)
            if abs(c1) < 1e-9 {
                if c0 < 0 { return nil }
            } else if c1 > 0 {
                t0 = max(t0, -c0 / c1)
            } else {
                t1 = min(t1, -c0 / c1)
            }
        }
        guard t1 > t0 else { return nil }
        return (CGPoint(x: a.x + t0 * d.x, y: a.y + t0 * d.y), CGPoint(x: a.x + t1 * d.x, y: a.y + t1 * d.y))
    }

    private static func quarter(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x * 4).rounded() / 4, y: (p.y * 4).rounded() / 4)
    }

    /// New fractions after dragging `divider` by `delta` points from the
    /// fractions captured at drag start. Only the two adjacent children change.
    static func fractions(afterDragging divider: PanelDivider, start: [Double], delta: CGFloat) -> [Double] {
        let i = divider.index
        guard divider.availableLength > 0, start.indices.contains(i + 1) else { return start }
        let total = start[i] + start[i + 1]
        let minFraction = Double(minimumPanelLength / divider.availableLength)
        guard total > minFraction * 2 else { return start }
        var result = start
        let proposed = start[i] + Double(delta / divider.availableLength)
        result[i] = min(max(proposed, minFraction), total - minFraction)
        result[i + 1] = total - result[i]
        return result
    }
}

private extension CGRect {
    /// Round to quarter points so borders stay crisp without visibly snapping.
    var integralIfNeeded: CGRect {
        func q(_ v: CGFloat) -> CGFloat { (v * 4).rounded() / 4 }
        return CGRect(x: q(minX), y: q(minY), width: q(width), height: q(height))
    }
}
