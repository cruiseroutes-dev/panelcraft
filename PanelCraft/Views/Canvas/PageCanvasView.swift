import SwiftUI

/// The zoomable page workspace.
struct PageWorkspaceView: View {
    let session: EditorSession

    var body: some View {
        ZoomableScrollView(
            contentSize: session.project.pageSize,
            fitToken: session.selectedPageID,
            content: AnyView(PageContentView(session: session))
        )
        .background(Color(uiColor: .systemGray5))
        .ignoresSafeArea(edges: .bottom)
    }
}

/// One page at 1 pt = 1 page point. Everything inside uses the "page"
/// coordinate space, which is exactly the model's coordinate system.
struct PageContentView: View {
    let session: EditorSession

    var body: some View {
        let project = session.project
        let page = session.currentPage
        let layout = project.layout(for: page)
        let mode = session.mode

        ZStack(alignment: .topLeading) {
            Color.white
                .shadow(color: .black.opacity(0.25), radius: 8, y: 2)

            // Drawing canvases, one clipped container per panel.
            ForEach(page.panels) { panel in
                if let frame = layout.panelFrames[panel.id] {
                    PanelCanvasView(
                        session: session,
                        pageID: page.id,
                        panel: panel,
                        panelFrame: frame,
                        pageSize: project.pageSize,
                        isActive: panel.id == session.activePanelID,
                        drawingEnabled: mode == .draw,
                        activeLayerKind: session.activeLayerKind,
                        pencilOnly: session.pencilOnly,
                        reloadToken: session.clearedLayerToken
                    )
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
                }
            }

            PanelBordersView(layout: layout,
                             borderWidth: project.borderWidth,
                             highlightedPanelID: mode == .bubbles ? nil : session.activePanelID,
                             mode: mode)
                .allowsHitTesting(false)

            if mode != .bubbles {
                PanelSelectionLayer(session: session, layout: layout, page: page, mode: mode)
            }

            if mode == .panels {
                PanelEditOverlay(session: session, layout: layout)
            }

            SpeechBubbleLayer(session: session, page: page, isInteractive: mode == .bubbles)
        }
        .frame(width: project.pageSize.width, height: project.pageSize.height)
        .coordinateSpace(.named(PageSpace.name))
        .environment(\.colorScheme, .light)
    }
}

enum PageSpace {
    static let name = "page"
}

/// Crisp black panel borders plus the active-panel highlight.
struct PanelBordersView: View {
    let layout: PageLayout
    let borderWidth: CGFloat
    let highlightedPanelID: UUID?
    let mode: EditorMode

    var body: some View {
        Canvas { context, _ in
            if borderWidth > 0 {
                for frame in layout.panelFrames.values {
                    context.stroke(Path(frame.insetBy(dx: borderWidth / 2, dy: borderWidth / 2)),
                                   with: .color(.black),
                                   style: StrokeStyle(lineWidth: borderWidth, lineJoin: .miter))
                }
            }
            if let id = highlightedPanelID, let frame = layout.panelFrames[id] {
                let ring = frame.insetBy(dx: -3, dy: -3)
                context.stroke(Path(ring), with: .color(.accentColor),
                               style: StrokeStyle(lineWidth: 2, dash: mode == .panels ? [] : [6, 4]))
            }
        }
    }
}

/// Tap targets that make a panel the active one. In draw mode the active
/// panel gets no target so its canvas receives Pencil input directly.
struct PanelSelectionLayer: View {
    let session: EditorSession
    let layout: PageLayout
    let page: ComicPage
    let mode: EditorMode

    var body: some View {
        ForEach(page.panels) { panel in
            if let frame = layout.panelFrames[panel.id],
               mode == .panels || panel.id != session.activePanelID {
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
                    .onTapGesture { session.activePanelID = panel.id }
                    .accessibilityLabel("Panel")
                    .accessibilityAddTraits(.isButton)
            }
        }
    }
}
