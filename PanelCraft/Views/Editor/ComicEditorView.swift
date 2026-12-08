import SwiftUI

/// Loads a project from disk and hosts the editor.
struct EditorContainerView: View {
    let projectID: UUID
    @Environment(ProjectStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var session: EditorSession?
    @State private var loadError: String?

    var body: some View {
        Group {
            if let session {
                ComicEditorView(session: session)
            } else if let loadError {
                ContentUnavailableView("Couldn’t Open Comic", systemImage: "exclamationmark.triangle",
                                       description: Text(loadError))
            } else {
                ProgressView()
            }
        }
        .task(id: projectID) {
            do {
                let opened = try EditorSession.open(id: projectID)
                #if DEBUG
                if DemoContent.isEnabled {
                    opened.mode = DemoContent.mode
                    if opened.mode == .bubbles { opened.selectedBubbleID = opened.currentPage.bubbles.first?.id }
                    if DemoContent.fillsOnOpen {
                        opened.isFillMode = true
                        opened.fillColor = .systemRed
                        if let point = DemoContent.fillPoint(in: opened) { opened.smartFill(at: point) }
                    }
                }
                #endif
                session = opened
            } catch {
                loadError = error.localizedDescription
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { session?.saveNow() }
        }
        .onDisappear {
            session?.saveNow()
            store.refresh()
        }
    }
}

struct ComicEditorView: View {
    @Bindable var session: EditorSession
    @State private var showsSidebar = true
    @State private var showsExport = false

    var body: some View {
        HStack(spacing: 0) {
            if showsSidebar {
                PageNavigatorSidebar(session: session)
                    .frame(width: 196)
                    .transition(.move(edge: .leading))
                Divider()
            }
            ZStack(alignment: .bottom) {
                PageWorkspaceView(session: session)
                switch session.mode {
                case .draw:
                    if session.isFillMode { FillInspectorBar(session: session).padding(.bottom, 16) }
                case .panels: PanelInspectorBar(session: session).padding(.bottom, 16)
                case .bubbles: BubbleInspectorBar(session: session).padding(.bottom, 16)
                }
            }
        }
        .animation(.snappy(duration: 0.25), value: showsSidebar)
        .navigationTitle(session.project.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarRole(.editor)
        .toolbar { toolbarContent }
        .sheet(isPresented: $showsExport) { ExportSheet(session: session) }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            Button {
                showsSidebar.toggle()
            } label: {
                Label("Pages", systemImage: "sidebar.left")
            }
        }

        ToolbarItem(placement: .principal) {
            Picker("Mode", selection: $session.mode) {
                ForEach(EditorMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.systemImage).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 330)
        }

        ToolbarItemGroup(placement: .topBarTrailing) {
            if session.mode == .draw {
                Toggle(isOn: $session.isFillMode) {
                    Label("Fill", systemImage: "drop.fill")
                }
                .toggleStyle(.button)
                .help("Smart fill: tap an area of the active panel to fill it with colour.")
                layerMenu
            }
            Toggle(isOn: $session.pencilOnly) {
                Label("Pencil Only", systemImage: session.pencilOnly ? "applepencil" : "hand.draw")
            }
            .toggleStyle(.button)
            .help("When on, only Apple Pencil draws; fingers pan, zoom and select.")

            Button {
                session.saveNow()
                showsExport = true
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
        }
    }

    private var layerMenu: some View {
        Menu {
            Picker("Active Layer", selection: $session.activeLayerKind) {
                ForEach(LayerKind.allCases.reversed()) { kind in
                    Label(kind.displayName, systemImage: kind.systemImage).tag(kind)
                }
            }
            Section("Visibility (Active Panel)") {
                ForEach(LayerKind.allCases.reversed()) { kind in
                    let visible = session.activePanel?.layer(kind)?.isVisible ?? true
                    Button {
                        session.setLayerVisible(kind, visible: !visible, allPanels: false)
                    } label: {
                        Label(kind.displayName, systemImage: visible ? "eye" : "eye.slash")
                    }
                }
            }
            Section("Visibility (Whole Page)") {
                Button("Hide Sketch on Page", systemImage: "eye.slash") {
                    session.setLayerVisible(.sketch, visible: false, allPanels: true)
                }
                Button("Show All Layers on Page", systemImage: "eye") {
                    LayerKind.allCases.forEach { session.setLayerVisible($0, visible: true, allPanels: true) }
                }
            }
            Button("Clear \(session.activeLayerKind.displayName) Layer", systemImage: "trash", role: .destructive) {
                session.clearActiveLayer()
            }
        } label: {
            Label(session.activeLayerKind.displayName, systemImage: "square.3.layers.3d")
                .labelStyle(.titleAndIcon)
        }
    }
}
