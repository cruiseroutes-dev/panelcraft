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

    var isLeaf: Bool { panelID != nil }

    static func leaf(_ panelID: UUID) -> LayoutNode {
        LayoutNode(panelID: panelID)
    }

    static func split(_ axis: Axis, _ children: [LayoutNode], fractions: [Double]? = nil) -> LayoutNode {
        precondition(!children.isEmpty)
        if children.count == 1 { return children[0] }
        let f = fractions ?? Array(repeating: 1.0 / Double(children.count), count: children.count)
        return LayoutNode(panelID: nil, axis: axis, fractions: LayoutNode.normalized(f), children: children)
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
                fractions[index] = half
                fractions.insert(half, at: index + 1)
                children.insert(.leaf(newPanelID), at: index + 1)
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
    /// The gutter itself, in page coordinates.
    let gutterRect: CGRect
    /// Container length minus gutters: the space the fractions divide.
    let availableLength: CGFloat
}

struct PageLayout: Sendable {
    var panelFrames: [UUID: CGRect] = [:]
    var dividers: [PanelDivider] = []
}

enum PanelLayoutEngine {
    /// Smallest size a panel can be dragged down to, in points.
    static let minimumPanelLength: CGFloat = 36

    static func compute(root: LayoutNode, contentRect: CGRect, gutter: CGFloat) -> PageLayout {
        var result = PageLayout()
        visit(root, rect: contentRect, gutter: max(0, gutter), into: &result)
        return result
    }

    private static func visit(_ node: LayoutNode, rect: CGRect, gutter: CGFloat, into result: inout PageLayout) {
        if let panelID = node.panelID {
            result.panelFrames[panelID] = rect.integralIfNeeded
            return
        }
        let count = node.children.count
        guard count > 0 else { return }
        let fractions = LayoutNode.normalized(node.fractions.count == count
            ? node.fractions
            : Array(repeating: 1, count: count))
        let length = node.axis == .columns ? rect.width : rect.height
        let available = max(0, length - gutter * CGFloat(count - 1))
        var cursor = node.axis == .columns ? rect.minX : rect.minY

        for (index, child) in node.children.enumerated() {
            let size = available * CGFloat(fractions[index])
            let childRect: CGRect
            switch node.axis {
            case .columns: childRect = CGRect(x: cursor, y: rect.minY, width: size, height: rect.height)
            case .rows: childRect = CGRect(x: rect.minX, y: cursor, width: rect.width, height: size)
            }
            visit(child, rect: childRect, gutter: gutter, into: &result)
            cursor += size
            if index < count - 1 {
                let gutterRect: CGRect = switch node.axis {
                case .columns: CGRect(x: cursor, y: rect.minY, width: gutter, height: rect.height)
                case .rows: CGRect(x: rect.minX, y: cursor, width: rect.width, height: gutter)
                }
                result.dividers.append(PanelDivider(
                    nodeID: node.id, index: index, axis: node.axis,
                    gutterRect: gutterRect, availableLength: available))
                cursor += gutter
            }
        }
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
