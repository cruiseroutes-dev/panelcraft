import CoreGraphics

/// Panel borders as one filled strip per edge, lying just inside the panel
/// rectangle. Filling the four strips looks exactly like stroking the inset
/// rectangle with mitred corners, but any single edge can be left out.
/// The editor and every exporter share this geometry.
enum PanelBorderGeometry {
    static func strip(_ edge: PanelEdge, of frame: CGRect, width: CGFloat) -> CGRect {
        let w = min(width, frame.width / 2, frame.height / 2)
        return switch edge {
        case .top: CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: w)
        case .bottom: CGRect(x: frame.minX, y: frame.maxY - w, width: frame.width, height: w)
        case .left: CGRect(x: frame.minX, y: frame.minY, width: w, height: frame.height)
        case .right: CGRect(x: frame.maxX - w, y: frame.minY, width: w, height: frame.height)
        }
    }

    /// The visible border strips of a panel.
    static func strips(of frame: CGRect, width: CGFloat, hidden: Set<PanelEdge>) -> [CGRect] {
        guard width > 0, frame.width > 0, frame.height > 0 else { return [] }
        return PanelEdge.allCases.filter { !hidden.contains($0) }.map { strip($0, of: frame, width: width) }
    }

    /// Centre line of an edge's strip, for editor previews of removed lines.
    static func centerLine(_ edge: PanelEdge, of frame: CGRect, width: CGFloat) -> (CGPoint, CGPoint) {
        let r = strip(edge, of: frame, width: max(width, 0))
        return switch edge {
        case .top, .bottom: (CGPoint(x: r.minX, y: r.midY), CGPoint(x: r.maxX, y: r.midY))
        case .left, .right: (CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.midX, y: r.maxY))
        }
    }

    /// Draws the page's panel borders (black, vector).
    static func drawBorders(page: ComicPage, layout: PageLayout, width: CGFloat, in ctx: CGContext) {
        guard width > 0 else { return }
        let rects = page.panels.flatMap { panel -> [CGRect] in
            guard let frame = layout.panelFrames[panel.id] else { return [] }
            return strips(of: frame, width: width, hidden: panel.hiddenBorders)
        }
        guard !rects.isEmpty else { return }
        ctx.saveGState()
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(rects)
        ctx.restoreGState()
    }
}
