import Foundation
import Observation
import PencilKit
import UIKit

enum EditorMode: String, CaseIterable, Identifiable, Sendable {
    case draw, panels, bubbles
    var id: String { rawValue }
    var title: String {
        switch self {
        case .draw: "Draw"
        case .panels: "Panels"
        case .bubbles: "Bubbles"
        }
    }
    var systemImage: String {
        switch self {
        case .draw: "pencil.tip.crop.circle"
        case .panels: "rectangle.split.2x2"
        case .bubbles: "bubble.left.and.bubble.right"
        }
    }
}

/// All editing state for one open comic. Every model mutation goes through
/// this type so autosave and thumbnail invalidation happen in one place.
@MainActor
@Observable
final class EditorSession {
    var project: ComicProject
    @ObservationIgnored let drawings: DrawingStore
    @ObservationIgnored let toolPicker = PKToolPicker()
    /// Live zoom / visible area of the page scroll view (not observed: it changes every frame).
    @ObservationIgnored let viewport = CanvasViewport()
    /// The page zoom once a pinch has finished. Editor chrome uses it to keep
    /// handles a constant size on screen.
    private(set) var settledZoom: CGFloat = 1

    var selectedPageID: UUID
    var activePanelID: UUID?
    var activeLayerKind: LayerKind = .ink
    var mode: EditorMode = .draw {
        didSet {
            if mode != .bubbles { editingBubbleID = nil }
        }
    }
    var selectedBubbleID: UUID?
    var editingBubbleID: UUID?
    var newBubbleKind: BubbleKind = .speech
    /// When true only Apple Pencil draws; fingers pan/zoom/select.
    var pencilOnly: Bool = true
    /// Draw mode: taps fill the enclosed area instead of drawing.
    var isFillMode = false {
        didSet {
            // Start from the colour picked in the tool picker.
            if isFillMode, !oldValue, let ink = toolPicker.selectedTool as? PKInkingTool {
                fillColor = ink.color
            }
        }
    }
    var fillColor: UIColor = .systemYellow
    var fillGap: FillGap = .small
    var fillMode: FillMode = .smart
    private(set) var isFilling = false
    /// Canvases on screen, by layer id, so a fill can go through the canvas (and its undo).
    @ObservationIgnored private var liveCanvases: [UUID: WeakCanvas] = [:]
    /// Bumped per page when its drawings change, to refresh thumbnails.
    private(set) var drawingRevisions: [UUID: Int] = [:]
    private(set) var lastSaveError: String?

    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var revisionTasks: [UUID: Task<Void, Never>] = [:]

    init(project: ComicProject, drawings: DrawingStore) {
        self.project = project
        self.drawings = drawings
        self.selectedPageID = project.pages[0].id
        self.activePanelID = project.pages[0].orderedPanels.first?.id
        // Finger drawing is allowed when no Pencil has ever been paired.
        self.pencilOnly = UIPencilInteraction.prefersPencilOnlyDrawing
        // The page is always white paper (canvases and exports render in light
        // mode). In Dark Mode the tool picker swaps its colours, so the swatch
        // that looks white actually draws black, and vice versa. The newer
        // tool picker ignores `colorUserInterfaceStyle` alone, so the whole
        // picker is shown in its light appearance, matching the page.
        toolPicker.colorUserInterfaceStyle = .light
        toolPicker.overrideUserInterfaceStyle = .light
        viewport.onSettledZoomChange = { [weak self] zoom in
            guard let self else { return }
            // Deferred: this fires from inside the scroll view's layout pass.
            Task { @MainActor in self.settledZoom = zoom }
        }
    }

    static func open(id: UUID) throws -> EditorSession {
        let project = try ProjectArchive.loadProject(id: id)
        return EditorSession(project: project, drawings: DrawingStore(drawings: ProjectArchive.loadDrawings(for: project)))
    }

    // MARK: Derived state

    var currentPageIndex: Int {
        project.pages.firstIndex { $0.id == selectedPageID } ?? 0
    }

    var currentPage: ComicPage { project.pages[currentPageIndex] }

    var currentLayout: PageLayout { project.layout(for: currentPage) }

    var selectedBubble: SpeechBubble? {
        guard let selectedBubbleID else { return nil }
        return currentPage.bubbles.first { $0.id == selectedBubbleID }
    }

    var activePanel: ComicPanel? { currentPage.panel(activePanelID) }

    func revision(of pageID: UUID) -> Int { drawingRevisions[pageID, default: 0] }

    // MARK: Pages

    func selectPage(_ id: UUID) {
        guard id != selectedPageID, let page = project.pages.first(where: { $0.id == id }) else { return }
        selectedPageID = id
        activePanelID = page.orderedPanels.first?.id
        selectedBubbleID = nil
        editingBubbleID = nil
    }

    func addPage(template: LayoutTemplate, after pageID: UUID? = nil) {
        let page = ComicPage(template: template)
        let index = pageID.flatMap { id in project.pages.firstIndex { $0.id == id } }.map { $0 + 1 } ?? project.pages.count
        project.pages.insert(page, at: index)
        changed()
        selectPage(page.id)
    }

    /// Inserts a blank cover page at the front (if the comic doesn't have one).
    func addCover() {
        guard !project.hasCover else { return }
        let cover = ComicPage.cover()
        project.pages.insert(cover, at: 0)
        changed()
        selectPage(cover.id)
    }

    func duplicatePage(_ pageID: UUID) {
        guard let index = project.pages.firstIndex(where: { $0.id == pageID }) else { return }
        let source = project.pages[index]
        var copy = source
        copy.id = UUID()
        var panelMap: [UUID: UUID] = [:]
        copy.panels = source.panels.map { panel in
            var newPanel = panel
            newPanel.id = UUID()
            panelMap[panel.id] = newPanel.id
            newPanel.layers = panel.layers.map { layer in
                var newLayer = layer
                newLayer.id = UUID()
                if let drawing = drawings.drawings[layer.id] { drawings.set(drawing, for: newLayer.id) }
                return newLayer
            }
            return newPanel
        }
        copy.layout = source.layout.remappingPanels(panelMap)
        copy.bubbles = source.bubbles.map { var b = $0; b.id = UUID(); return b }
        project.pages.insert(copy, at: index + 1)
        changed()
        selectPage(copy.id)
    }

    func deletePage(_ pageID: UUID) {
        guard project.pages.count > 1, let index = project.pages.firstIndex(where: { $0.id == pageID }) else { return }
        let removed = project.pages.remove(at: index)
        for id in removed.allLayerIDs { drawings.remove(id) }
        if selectedPageID == pageID {
            selectedPageID = project.pages[min(index, project.pages.count - 1)].id
            activePanelID = currentPage.orderedPanels.first?.id
            selectedBubbleID = nil
        }
        changed()
    }

    func movePages(from source: IndexSet, to destination: Int) {
        project.pages.move(fromOffsets: source, toOffset: destination)
        changed()
    }

    // MARK: Panels

    /// Replaces the current page's layout. Existing panels are reused in
    /// reading order so art survives; surplus panels (and their art) are dropped.
    func applyTemplate(_ template: LayoutTemplate) {
        let made = template.make()
        let index = currentPageIndex
        var page = project.pages[index]
        let old = page.orderedPanels
        var panels: [ComicPanel] = []
        var map: [UUID: UUID] = [:]
        for (i, newID) in made.panelIDs.enumerated() {
            if i < old.count {
                map[newID] = old[i].id
                panels.append(old[i])
            } else {
                panels.append(ComicPanel(id: newID))
            }
        }
        for dropped in old.dropFirst(made.panelIDs.count) {
            for layer in dropped.layers { drawings.remove(layer.id) }
        }
        page.layout = made.root.remappingPanels(map)
        page.panels = panels
        // A layout with panels gets the normal margins, even on the cover.
        page.isCover = false
        project.pages[index] = page
        activePanelID = page.orderedPanels.first?.id
        changed(page: page.id)
    }

    func splitActivePanel(axis: LayoutNode.Axis) {
        guard let target = activePanelID else { return }
        let newPanel = ComicPanel()
        mutateCurrentPage { page in
            if page.layout.split(panelID: target, newPanelID: newPanel.id, axis: axis) {
                page.panels.append(newPanel)
            }
        }
        activePanelID = newPanel.id
    }

    var canDeleteActivePanel: Bool { activePanelID != nil && currentPage.panels.count > 1 }

    func deleteActivePanel() {
        guard canDeleteActivePanel, let target = activePanelID else { return }
        mutateCurrentPage { page in
            guard page.layout.remove(panelID: target) else { return }
            if let panel = page.panel(target) { for layer in panel.layers { drawings.remove(layer.id) } }
            page.panels.removeAll { $0.id == target }
        }
        activePanelID = currentPage.orderedPanels.first?.id
    }

    func fractions(of nodeID: UUID) -> [Double] {
        currentPage.layout.node(withID: nodeID)?.fractions ?? []
    }

    func dragDivider(_ divider: PanelDivider, start: [Double], delta: CGFloat) {
        let newFractions = PanelLayoutEngine.fractions(afterDragging: divider, start: start, delta: delta)
        mutateCurrentPage(save: false) { page in
            page.layout.modifyNode(withID: divider.nodeID) { $0.fractions = newFractions }
        }
    }

    /// Tilts a gutter (see `LayoutNode.slants`), within what the layout allows.
    func setSlant(of divider: PanelDivider, to value: CGFloat, save: Bool = true) {
        let clamped = min(max(value, -divider.maxSlant), divider.maxSlant)
        mutateCurrentPage(save: save) { page in
            page.layout.modifyNode(withID: divider.nodeID) { node in
                let count = max(node.children.count - 1, 0)
                if node.slants.count < count { node.slants += Array(repeating: 0, count: count - node.slants.count) }
                guard node.slants.indices.contains(divider.index) else { return }
                // Snap to straight near zero.
                node.slants[divider.index] = abs(clamped) < 2 ? 0 : Double(clamped)
            }
        }
    }

    // MARK: Border lines

    func isBorderHidden(_ edge: PanelEdge, panelID: UUID) -> Bool {
        currentPage.panel(panelID)?.hiddenBorders.contains(edge) ?? false
    }

    /// Removes one border line of a panel, or brings it back.
    func setBorder(_ edge: PanelEdge, hidden: Bool, panelID: UUID) {
        mutateCurrentPage { page in
            guard let i = page.panels.firstIndex(where: { $0.id == panelID }) else { return }
            if hidden {
                page.panels[i].hiddenBorders.insert(edge)
            } else {
                page.panels[i].hiddenBorders.remove(edge)
            }
        }
    }

    func toggleBorder(_ edge: PanelEdge, panelID: UUID) {
        setBorder(edge, hidden: !isBorderHidden(edge, panelID: panelID), panelID: panelID)
    }

    /// Shows or removes all four border lines of a panel.
    func setAllBorders(hidden: Bool, panelID: UUID) {
        mutateCurrentPage { page in
            guard let i = page.panels.firstIndex(where: { $0.id == panelID }) else { return }
            page.panels[i].hiddenBorders = hidden ? Set(PanelEdge.allCases) : []
        }
    }

    func setGutter(_ value: CGFloat) { project.gutterWidth = value; changedAllPages() }
    func setBorderWidth(_ value: CGFloat) { project.borderWidth = value; changedAllPages() }
    func setMargin(_ value: CGFloat) { project.margin = value; changedAllPages() }

    // MARK: Layers

    func setLayerVisible(_ kind: LayerKind, visible: Bool, allPanels: Bool) {
        mutateCurrentPage { page in
            for p in page.panels.indices where allPanels || page.panels[p].id == activePanelID {
                for l in page.panels[p].layers.indices where page.panels[p].layers[l].kind == kind {
                    page.panels[p].layers[l].isVisible = visible
                }
            }
        }
    }

    func clearActiveLayer() {
        guard let layer = activePanel?.layer(activeLayerKind) else { return }
        // Fills are part of the Color layer.
        if activeLayerKind == .color { clearFillsOfActivePanel() }
        drawings.set(PKDrawing(), for: layer.id)
        // Bump the panel so its canvases reload from the store.
        clearedLayerToken &+= 1
        drawingDidChange(pageID: selectedPageID)
    }

    /// Changes whenever a layer is cleared programmatically, so canvases resync.
    private(set) var clearedLayerToken = 0

    // MARK: Bubbles

    func addBubble(at point: CGPoint) {
        let kind = newBubbleKind
        let size = kind == .caption ? CGSize(width: 170, height: 48) : CGSize(width: 150, height: 92)
        var origin = CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
        origin.x = min(max(origin.x, 4), project.pageSize.width - size.width - 4)
        origin.y = min(max(origin.y, 4), project.pageSize.height - size.height - 4)
        let frame = CGRect(origin: origin, size: size)
        var bubble = SpeechBubble(kind: kind, frame: frame,
                                  tailTip: CGPoint(x: frame.midX - 24, y: frame.maxY + 56))
        if kind == .caption {
            bubble.showsTail = false
            bubble.alignment = .leading
        }
        if kind == .shout { bubble.fontName = ComicFont.markerFelt.rawValue; bubble.fontSize = 16 }
        mutateCurrentPage { $0.bubbles.append(bubble) }
        selectedBubbleID = bubble.id
        editingBubbleID = bubble.id
    }

    func updateBubble(_ id: UUID, save: Bool = true, _ body: (inout SpeechBubble) -> Void) {
        mutateCurrentPage(save: save) { page in
            guard let i = page.bubbles.firstIndex(where: { $0.id == id }) else { return }
            body(&page.bubbles[i])
        }
    }

    func deleteBubble(_ id: UUID) {
        mutateCurrentPage { $0.bubbles.removeAll { $0.id == id } }
        if selectedBubbleID == id { selectedBubbleID = nil }
        if editingBubbleID == id { editingBubbleID = nil }
    }

    func bringBubbleToFront(_ id: UUID) {
        mutateCurrentPage { page in
            guard let i = page.bubbles.firstIndex(where: { $0.id == id }) else { return }
            page.bubbles.append(page.bubbles.remove(at: i))
        }
    }

    func endBubbleEditing() {
        if let id = editingBubbleID, let bubble = currentPage.bubbles.first(where: { $0.id == id }),
           bubble.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, bubble.kind == .caption {
            // Keep empty speech bubbles (artists often letter later) but drop empty captions.
            deleteBubble(id)
        }
        editingBubbleID = nil
    }

    // MARK: Smart fill

    func registerCanvas(_ canvas: LayerCanvasView) {
        liveCanvases = liveCanvases.filter { $0.value.canvas != nil }
        liveCanvases[canvas.layerID] = WeakCanvas(canvas: canvas)
    }

    /// Fill tool tap at `point` (page coordinates) on the active panel.
    ///
    /// - Smart: fills the enclosed area around the point, bounded by the Ink
    ///   layer's lines (or the Sketch layer's when there is no ink yet) and the
    ///   panel edges.
    /// - Whole Panel: fills the entire panel, ignoring the lines.
    /// - Remove: deletes the topmost fill under the point.
    ///
    /// Fills are solid vector shapes on the panel (see `PanelFill`), drawn
    /// under its drawing layers, and undoable with the tool picker's undo.
    func fill(at point: CGPoint) {
        let layout = currentLayout
        guard !isFilling, let panel = activePanel, let frame = layout.panelFrames[panel.id],
              let shape = layout.shape(of: panel.id), shape.contains(point) else { return }
        let pageID = selectedPageID
        let color = RGBAColor(fillColor)

        switch fillMode {
        case .remove:
            if let fill = PanelFillRenderer.fill(at: point, in: panel) {
                removeFill(fill.id, panelID: panel.id, pageID: pageID)
            }
        case .wholePanel:
            insertFill(PanelFill(color: color, rings: [shape.points]),
                       panelID: panel.id, pageID: pageID, at: nil)
        case .smart:
            // Rasterise the boundary lines at roughly screen resolution, so tiny
            // areas drawn while zoomed in can be filled precisely.
            let maxPixels: CGFloat = 6_000_000
            var scale = min(max(2, settledZoom * 2), 8)
            scale = min(scale, sqrt(maxPixels / max(frame.width * frame.height, 1)))
            let ink = panel.layer(.ink).map { drawings.drawing(for: $0.id) } ?? PKDrawing()
            let sketch = panel.layer(.sketch).map { drawings.drawing(for: $0.id) } ?? PKDrawing()
            let boundary = ink.strokes.isEmpty ? sketch : ink
            guard let lines = Self.lineMask(boundary, frame: frame, scale: scale) else { return }

            let seedX = Int((point.x - frame.minX) * scale), seedY = Int((point.y - frame.minY) * scale)
            let gapRadius = Int((fillGap.points * scale).rounded())
            let origin = frame.origin
            let panelID = panel.id
            isFilling = true
            Task.detached(priority: .userInitiated) {
                // Outside a tilted panel's outline counts as a wall too.
                var walls = lines
                SmartFill.addWalls(outside: shape, to: &walls, origin: origin, scale: scale)
                let rings = SmartFill.region(lines: walls, seedX: seedX, seedY: seedY, gapRadius: gapRadius)
                    .map { FillOutline.rings(of: $0, origin: origin, scale: scale) } ?? []
                await MainActor.run {
                    self.isFilling = false
                    guard !rings.isEmpty else { return }
                    self.insertFill(PanelFill(color: color, rings: rings), panelID: panelID, pageID: pageID, at: nil)
                }
            }
        }
    }

    /// Removes every fill of the active panel.
    func clearFillsOfActivePanel() {
        guard let panel = activePanel else { return }
        for fill in panel.fills.reversed() { removeFill(fill.id, panelID: panel.id, pageID: selectedPageID) }
    }

    private func insertFill(_ fill: PanelFill, panelID: UUID, pageID: UUID, at index: Int?) {
        mutatePage(pageID) { page in
            guard let p = page.panels.firstIndex(where: { $0.id == panelID }) else { return }
            let i = min(index ?? page.panels[p].fills.count, page.panels[p].fills.count)
            page.panels[p].fills.insert(fill, at: i)
            // Fills belong to the Color layer: make sure it's showing.
            for l in page.panels[p].layers.indices where page.panels[p].layers[l].kind == .color {
                page.panels[p].layers[l].isVisible = true
            }
        }
        registerUndo(fill.id, actionName: "Fill") { session in
            session.removeFill(fill.id, panelID: panelID, pageID: pageID)
        }
    }

    private func removeFill(_ id: UUID, panelID: UUID, pageID: UUID) {
        var removed: (fill: PanelFill, index: Int)?
        mutatePage(pageID) { page in
            guard let p = page.panels.firstIndex(where: { $0.id == panelID }),
                  let i = page.panels[p].fills.firstIndex(where: { $0.id == id }) else { return }
            removed = (page.panels[p].fills.remove(at: i), i)
        }
        guard let removed else { return }
        registerUndo(id, actionName: "Remove Fill") { session in
            session.insertFill(removed.fill, panelID: panelID, pageID: pageID, at: removed.index)
        }
    }

    /// Registers with the window's undo manager, which the tool picker's undo/redo buttons use.
    private func registerUndo(_ id: UUID, actionName: String, _ action: @escaping @MainActor (EditorSession) -> Void) {
        guard let undoManager = liveCanvases.values.lazy.compactMap({ $0.canvas }).first(where: { $0.window != nil })?
            .undoManager else { return }
        let box = UndoActionBox(action)
        undoManager.registerUndo(withTarget: self) { session in
            MainActor.assumeIsolated { box.action(session) }
        }
        undoManager.setActionName(actionName)
    }

    private func mutatePage(_ pageID: UUID, _ body: (inout ComicPage) -> Void) {
        guard let index = project.pages.firstIndex(where: { $0.id == pageID }) else { return }
        body(&project.pages[index])
        changed(page: pageID)
    }

    /// 1 where the drawing has visible ink, over `frame` at `scale` pixels per point.
    private static func lineMask(_ drawing: PKDrawing, frame: CGRect, scale: CGFloat) -> SmartFill.Mask? {
        let width = Int((frame.width * scale).rounded(.up)), height = Int((frame.height * scale).rounded(.up))
        guard width > 0, height > 0 else { return nil }
        var bits = [UInt8](repeating: 0, count: width * height)
        if !drawing.strokes.isEmpty {
            var image: CGImage?
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                image = drawing.image(from: frame, scale: scale).cgImage
            }
            guard let image else { return nil }
            var rgba = [UInt8](repeating: 0, count: width * height * 4)
            let drawn = rgba.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                              bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard drawn else { return nil }
            // Faint, anti-aliased edges don't count as walls.
            for i in 0..<(width * height) where rgba[i * 4 + 3] > 90 { bits[i] = 1 }
        }
        return SmartFill.Mask(width: width, height: height, bits: bits)
    }

    // MARK: Drawing changes (called by PencilKit canvases)

    func drawingChanged(_ drawing: PKDrawing, layerID: UUID, pageID: UUID) {
        drawings.set(drawing, for: layerID)
        drawingDidChange(pageID: pageID)
    }

    private func drawingDidChange(pageID: UUID) {
        scheduleSave()
        revisionTasks[pageID]?.cancel()
        revisionTasks[pageID] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            self?.drawingRevisions[pageID, default: 0] += 1
        }
    }

    // MARK: Mutation plumbing & saving

    private func mutateCurrentPage(save: Bool = true, _ body: (inout ComicPage) -> Void) {
        let index = currentPageIndex
        body(&project.pages[index])
        if save { changed(page: project.pages[index].id) }
    }

    private func changed(page: UUID? = nil) {
        project.modifiedAt = Date()
        scheduleSave()
    }

    private func changedAllPages() { changed() }

    func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        project.modifiedAt = Date()
        let thumbnail = ComicRenderer.thumbnailPNG(project: project, drawings: drawings, maxDimension: 360)
        do {
            try ProjectArchive.save(project, changedDrawings: drawings.takeDirty(), thumbnailPNG: thumbnail)
            lastSaveError = nil
        } catch {
            lastSaveError = error.localizedDescription
        }
    }
}

/// How large a break in the line art a fill should jump over.
enum FillGap: String, CaseIterable, Identifiable, Sendable {
    case none, small, medium, large
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: "No Gap Closing"
        case .small: "Close Small Gaps"
        case .medium: "Close Medium Gaps"
        case .large: "Close Large Gaps"
        }
    }
    /// Gap radius in points (a gap up to about twice this wide is closed).
    var points: CGFloat {
        switch self {
        case .none: 0
        case .small: 1.5
        case .medium: 3
        case .large: 6
        }
    }
}

private struct WeakCanvas {
    weak var canvas: LayerCanvasView?
}

/// What a fill-tool tap does.
enum FillMode: String, CaseIterable, Identifiable, Sendable {
    case smart, wholePanel, remove
    var id: String { rawValue }
    var title: String {
        switch self {
        case .smart: "Smart"
        case .wholePanel: "Whole Panel"
        case .remove: "Remove"
        }
    }
    var hint: String {
        switch self {
        case .smart: "Tap an area to fill it"
        case .wholePanel: "Tap a panel to fill all of it"
        case .remove: "Tap a fill to remove it"
        }
    }
}

extension RGBAColor {
    /// Resolved in light mode (the page is always white paper), converted to sRGB.
    init(_ color: UIColor) {
        let resolved = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        if !resolved.getRed(&r, green: &g, blue: &b, alpha: &a) {
            var white: CGFloat = 0
            if resolved.getWhite(&white, alpha: &a) { r = white; g = white; b = white }
        }
        self.init(red: Double(min(max(r, 0), 1)), green: Double(min(max(g, 0), 1)),
                  blue: Double(min(max(b, 0), 1)), alpha: Double(min(max(a, 0), 1)))
    }
}

private final class UndoActionBox: @unchecked Sendable {
    let action: @MainActor (EditorSession) -> Void
    init(_ action: @escaping @MainActor (EditorSession) -> Void) { self.action = action }
}
