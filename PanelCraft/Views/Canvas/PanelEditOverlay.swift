import SwiftUI

/// Panel Edit Mode: every shared gutter becomes a draggable handle. Dragging
/// changes only the two neighbouring fractions in the layout tree, so both
/// adjacent panels resize together and the gutter stays uniform.
struct PanelEditOverlay: View {
    let session: EditorSession
    let layout: PageLayout

    var body: some View {
        ForEach(layout.dividers) { divider in
            DividerHandle(session: session, divider: divider)
        }
    }
}

private struct DividerHandle: View {
    let session: EditorSession
    let divider: PanelDivider

    @State private var startFractions: [Double]?

    private static let minimumHitThickness: CGFloat = 28

    var body: some View {
        let isVerticalLine = divider.axis == .columns
        let g = divider.gutterRect
        let hit = isVerticalLine
            ? g.insetBy(dx: min(0, (g.width - Self.minimumHitThickness) / 2), dy: 0)
            : g.insetBy(dx: 0, dy: min(0, (g.height - Self.minimumHitThickness) / 2))
        let dragging = startFractions != nil

        ZStack {
            Rectangle()
                .fill(Color.accentColor.opacity(dragging ? 0.28 : 0.12))
                .frame(width: g.width, height: g.height)
            Capsule()
                .fill(Color.accentColor)
                .overlay(Capsule().stroke(.white, lineWidth: 1.5))
                .frame(width: isVerticalLine ? 7 : 44, height: isVerticalLine ? 44 : 7)
                .shadow(radius: 1.5)
        }
        .frame(width: hit.width, height: hit.height)
        .contentShape(Rectangle())
        .position(x: hit.midX, y: hit.midY)
        .hoverEffect(.highlight)
        .gesture(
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
        )
        .accessibilityLabel(isVerticalLine ? "Vertical panel border" : "Horizontal panel border")
    }
}

/// Panels mode: one small button just inside each edge of the selected panel.
/// Tap it to remove that single border line, tap again to bring it back.
/// Removed lines show as faint dashed guides (drawn by `PageVectorView`).
struct PanelBorderLineControls: View {
    let session: EditorSession
    let panel: ComicPanel
    let frame: CGRect

    /// Sizes in screen points; divided by the zoom so they stay the same on screen.
    private static let buttonDiameter: CGFloat = 26
    private static let hitDiameter: CGFloat = 40

    var body: some View {
        let zoom = max(session.settledZoom, 0.05)
        let hit = Self.hitDiameter / zoom
        // Clear of the border line and of the gutter's drag handle.
        let inset = session.project.borderWidth + 10 / zoom + hit / 2
        ForEach(PanelEdge.allCases) { edge in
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
            .position(position(of: edge, inset: inset))
            .accessibilityLabel(isHidden ? "Restore \(edge.displayName.lowercased()) border line"
                                         : "Remove \(edge.displayName.lowercased()) border line")
        }
    }

    private func position(of edge: PanelEdge, inset: CGFloat) -> CGPoint {
        // Never cross the panel's centre, even on very small panels.
        let dx = min(inset, frame.width / 2)
        let dy = min(inset, frame.height / 2)
        return switch edge {
        case .top: CGPoint(x: frame.midX, y: frame.minY + dy)
        case .bottom: CGPoint(x: frame.midX, y: frame.maxY - dy)
        case .left: CGPoint(x: frame.minX + dx, y: frame.midY)
        case .right: CGPoint(x: frame.maxX - dx, y: frame.midY)
        }
    }
}
