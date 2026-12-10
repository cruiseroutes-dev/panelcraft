import SwiftUI

/// The zoomable page workspace.
struct PageWorkspaceView: View {
    let session: EditorSession

    var body: some View {
        ZoomableScrollView(
            contentSize: session.project.pageSize,
            fitToken: session.selectedPageID,
            viewport: session.viewport,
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

            // Paint-bucket fills, under every drawing layer, sharp at any zoom.
            PageVectorView(viewport: session.viewport, content: PageVectorContent(
                part: .fills,
                page: page,
                panelFrames: layout.panelFrames,
                pageSize: project.pageSize,
                borderWidth: project.borderWidth,
                highlightedPanelID: nil,
                dashedHighlight: false,
                showsRemovedBorders: false,
                editingBubbleID: nil
            ))
            .allowsHitTesting(false)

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

            // Borders, bubble art and lettering, rendered sharply at any zoom.
            PageVectorView(viewport: session.viewport, content: PageVectorContent(
                page: page,
                panelFrames: layout.panelFrames,
                pageSize: project.pageSize,
                borderWidth: project.borderWidth,
                highlightedPanelID: mode == .bubbles ? nil : session.activePanelID,
                dashedHighlight: mode != .panels,
                showsRemovedBorders: mode == .panels,
                editingBubbleID: mode == .bubbles ? session.editingBubbleID : nil
            ))
            .allowsHitTesting(false)

            if mode != .bubbles {
                PanelSelectionLayer(session: session, layout: layout, page: page, mode: mode)
            }

            // Fill tool: taps on the active panel fill instead of drawing.
            if mode == .draw, session.isFillMode, let id = session.activePanelID, let frame = layout.panelFrames[id] {
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
                    .gesture(
                        SpatialTapGesture(coordinateSpace: .named(PageSpace.name))
                            .onEnded { session.fill(at: $0.location) }
                    )
                    .accessibilityLabel("Fill area")
            }

            if mode == .panels {
                PanelEditOverlay(session: session, layout: layout)
                if let id = session.activePanelID, let panel = page.panel(id), let frame = layout.panelFrames[id] {
                    PanelBorderLineControls(session: session, panel: panel, frame: frame)
                }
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
