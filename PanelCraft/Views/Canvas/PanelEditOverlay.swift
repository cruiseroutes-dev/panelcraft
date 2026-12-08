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
