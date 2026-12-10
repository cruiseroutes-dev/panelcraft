import CoreGraphics

/// Panel borders lie just inside each panel's outline. The border of a panel
/// is its shape minus the shape moved in by the border width along every
/// visible edge, so corners are mitred exactly, any single side can be left
/// out, and tilted gutters work like straight ones. The editor and every
/// exporter share this geometry.
enum PanelBorderGeometry {
    /// The filled border region of one panel (fill with the even-odd rule).
    static func borderPath(of shape: PanelShape, width: CGFloat, hidden: Set<PanelEdge>) -> CGPath? {
        guard width > 0, !shape.isEmpty else { return nil }
        let edges = shape.edges
        guard edges.contains(where: { !hidden.contains($0.side) }) else { return nil }
        let bounds = shape.bounds
        let w = min(width, bounds.width / 2, bounds.height / 2)
        let inner = shape.inset { hidden.contains($0.side) ? 0 : w }
        let path = CGMutablePath()
        path.addPath(shape.path)
        path.addPath(inner.path)
        return path
    }

    /// Draws the page's panel borders (black, vector).
    static func drawBorders(page: ComicPage, layout: PageLayout, width: CGFloat, in ctx: CGContext) {
        guard width > 0 else { return }
        ctx.saveGState()
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        for panel in page.panels {
            guard let shape = layout.shape(of: panel.id),
                  let path = borderPath(of: shape, width: width, hidden: panel.hiddenBorders) else { continue }
            ctx.addPath(path)
            ctx.fillPath(using: .evenOdd)
        }
        ctx.restoreGState()
    }

    /// Centre lines of a panel's removed border lines, for editor guides.
    static func removedLines(of shape: PanelShape, width: CGFloat, hidden: Set<PanelEdge>) -> [(CGPoint, CGPoint)] {
        shape.edges.filter { hidden.contains($0.side) }.map { edge in
            let n = edge.inward, t = width / 2
            return (CGPoint(x: edge.start.x + n.x * t, y: edge.start.y + n.y * t),
                    CGPoint(x: edge.end.x + n.x * t, y: edge.end.y + n.y * t))
        }
    }
}
