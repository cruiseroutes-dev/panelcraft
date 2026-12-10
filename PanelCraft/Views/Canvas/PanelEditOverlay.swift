import SwiftUI

/// Panel Edit Mode: every shared gutter becomes a draggable handle. Dragging
/// it changes only the two neighbouring fractions in the layout tree, so both
/// adjacent panels resize together and the gutter stays uniform. A round tilt
/// handle near one end slants the gutter, turning the panels on either side
/// into angled shapes; double-tap it to straighten the gutter again.
struct PanelEditOverlay: View {
    let session: EditorSession
    let layout: PageLayout
    let pageSize: CGSize

    var body: some View {
        ForEach(layout.dividers) { divider in
            DividerHandle(session: session, divider: divider, pageSize: pageSize)
        }
    }
}

private struct DividerHandle: View {
    let session: EditorSession
    let divider: PanelDivider
    let pageSize: CGSize

    @State private var startFractions: [Double]?
    @State private var startSlant: CGFloat?

    /// Screen points; divided by the zoom so handles keep their size on screen.
    private static let hitThickness: CGFloat = 30
    /// Where the tilt handle sits along the gutter (0 = start, 0.5 = middle).
    private static let tiltPosition: CGFloat = 0.12

    var body: some View {
        let zoom = max(session.settledZoom, 0.05)
        let isVerticalLine = divider.axis == .columns
        let dragging = startFractions != nil || startSlant != nil
        let line = Path { p in
            p.move(to: divider.start)
            p.addLine(to: divider.end)
        }
        let angle = Angle(radians: atan2(divider.end.y - divider.start.y, divider.end.x - divider.start.x))
        let t = Self.tiltPosition
        let tiltPoint = CGPoint(x: divider.start.x + (divider.end.x - divider.start.x) * t,
                                y: divider.start.y + (divider.end.y - divider.start.y) * t)

        ZStack(alignment: .topLeading) {
            // The gutter, tinted, and a wide invisible strip along it to grab.
            AbsolutePathShape(cgPath: divider.gutterShape.path)
                .fill(Color.accentColor.opacity(dragging ? 0.28 : 0.12))
                .allowsHitTesting(false)
            Color.clear
                .contentShape(line.strokedPath(StrokeStyle(lineWidth: max(Self.hitThickness / zoom, 12))))
                .gesture(moveGesture(isVerticalLine: isVerticalLine))
                .accessibilityLabel(isVerticalLine ? "Vertical panel border" : "Horizontal panel border")

            // Move handle in the middle, lying along the gutter.
            Capsule()
                .fill(Color.accentColor)
                .overlay(Capsule().stroke(.white, lineWidth: 1.5))
                .frame(width: 44, height: 7)
                .shadow(radius: 1.5)
                .rotationEffect(angle)
                .scaleEffect(1 / zoom)
                .position(divider.center)
                .allowsHitTesting(false)

            // Tilt handle near the top / left end.
            Image(systemName: "arrow.left.and.right")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .rotationEffect(isVerticalLine ? .zero : .degrees(90))
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.orange))
                .overlay(Circle().stroke(.white, lineWidth: 1.5))
                .shadow(radius: 1.5)
                .scaleEffect(1 / zoom)
                .frame(width: 40 / zoom, height: 40 / zoom)
                .contentShape(Circle())
                .position(tiltPoint)
                .gesture(tiltGesture(isVerticalLine: isVerticalLine))
                .onTapGesture(count: 2) { session.setSlant(of: divider, to: 0) }
                .accessibilityLabel("Tilt panel border")
                .accessibilityHint("Drag to slant this border. Double-tap to straighten it.")
        }
        .frame(width: pageSize.width, height: pageSize.height, alignment: .topLeading)
    }

    private func moveGesture(isVerticalLine: Bool) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(PageSpace.name))
            .onChanged { value in
                let start = startFractions ?? session.fractions(of: divider.nodeID)
                if startFractions == nil { startFractions = start }
                let delta = isVerticalLine ? value.translation.width : value.translation.height
                session.dragDivider(divider, start: start, delta: delta)
            }
            .onEnded { _ in
                startFractions = nil
                session.scheduleSave()
            }
    }

    /// The tilt handle follows the finger across the gutter: the gutter turns
    /// about its middle.
    private func tiltGesture(isVerticalLine: Bool) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(PageSpace.name))
            .onChanged { value in
                let start = startSlant ?? divider.slant
                if startSlant == nil { startSlant = start }
                // The handle sits (0.5 - t) of the gutter's length from its middle,
                // and moves by (0.5 - t) × slant for a change in slant.
                let factor = 0.5 - Self.tiltPosition
                let slant = isVerticalLine
                    ? start + value.translation.width / factor
                    : start - value.translation.height / factor
                session.setSlant(of: divider, to: slant, save: false)
            }
            .onEnded { _ in
                startSlant = nil
                session.scheduleSave()
            }
    }
}

/// Panels mode: one small button just inside each edge of the selected panel.
/// Tap it to remove that single border line, tap again to bring it back.
/// Removed lines show as faint dashed guides (drawn by `PageVectorView`).
struct PanelBorderLineControls: View {
    let session: EditorSession
    let panel: ComicPanel
    let shape: PanelShape

    /// Sizes in screen points; divided by the zoom so they stay the same on screen.
    private static let buttonDiameter: CGFloat = 26
    private static let hitDiameter: CGFloat = 40

    var body: some View {
        let zoom = max(session.settledZoom, 0.05)
        let hit = Self.hitDiameter / zoom
        // Clear of the border line and of the gutter's drag handle.
        let inset = session.project.borderWidth + 10 / zoom + hit / 2
        let bounds = shape.bounds
        ForEach(PanelEdge.allCases) { edge in
            if let position = position(of: edge, inset: min(inset, bounds.width / 2, bounds.height / 2)) {
                let isHidden = panel.hiddenBorders.contains(edge)
                Button {
                    session.toggleBorder(edge, panelID: panel.id)
                } label: {
                    Image(systemName: isHidden ? "plus" : "minus")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: Self.buttonDiameter, height: Self.buttonDiameter)
                        .background(Circle().fill(isHidden ? Color.accentColor : Color.red))
                        .overlay(Circle().stroke(.white, lineWidth: 1.5))
                        .shadow(radius: 1.5)
                        .scaleEffect(1 / zoom)
                        .frame(width: hit, height: hit)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .position(position)
                .accessibilityLabel(isHidden ? "Restore \(edge.displayName.lowercased()) border line"
                                             : "Remove \(edge.displayName.lowercased()) border line")
            }
        }
    }

    /// Just inside the middle of the (longest) edge facing `edge`'s side.
    private func position(of edge: PanelEdge, inset: CGFloat) -> CGPoint? {
        guard let side = shape.edges.filter({ $0.side == edge })
            .max(by: { hypot($0.end.x - $0.start.x, $0.end.y - $0.start.y)
                     < hypot($1.end.x - $1.start.x, $1.end.y - $1.start.y) }) else { return nil }
        let m = side.midpoint, n = side.inward
        return CGPoint(x: m.x + n.x * inset, y: m.y + n.y * inset)
    }
}
