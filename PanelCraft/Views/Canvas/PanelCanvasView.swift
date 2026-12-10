import PencilKit
import SwiftUI
import UIKit

/// One `PKCanvasView` per panel layer. Strokes are stored in page
/// coordinates and the canvases are clipped by this container's bounds
/// (= the panel rectangle), so strokes can never show up in the gutters and
/// resizing a panel reveals/hides art rather than distorting it.
///
/// Sharp zooming: each canvas covers only the on-screen part of its panel and
/// uses PencilKit's own zoom (`zoomScale` + `contentOffset`) to show that part
/// of the page, while a `1 / zoom` transform cancels the page scroll view's
/// magnification. PencilKit therefore renders strokes natively at screen
/// resolution at every zoom level, both finished and in-progress strokes.
final class LayerCanvasView: PKCanvasView {
    var layerID = UUID()
    var layerKind: LayerKind = .ink

    private var shownRect: CGRect = .null
    private var shownZoom: CGFloat = 0
    private var shownPageSize: CGSize = .zero

    /// Shows `pageRect` (page coordinates) of the drawing, at screen resolution
    /// for a page scroll view zoom of `zoom`. `panelOrigin` is where the
    /// container's origin sits on the page.
    func show(pageRect: CGRect, panelOrigin: CGPoint, zoom: CGFloat, pageSize: CGSize) {
        let rect = pageRect.isNull ? CGRect(origin: panelOrigin, size: .zero) : pageRect
        guard zoom > 0, rect != shownRect || zoom != shownZoom || pageSize != shownPageSize else { return }
        shownRect = rect
        shownZoom = zoom
        shownPageSize = pageSize

        if abs(zoomScale - zoom) > 0.00001 {
            minimumZoomScale = min(minimumZoomScale, zoom)
            maximumZoomScale = max(maximumZoomScale, zoom)
            zoomScale = zoom
        }
        // A fixed zoom also keeps PencilKit's own pinch gesture out of the way.
        minimumZoomScale = zoom
        maximumZoomScale = zoom
        pinchGestureRecognizer?.isEnabled = false

        contentSize = CGSize(width: pageSize.width * zoom, height: pageSize.height * zoom)
        place(covering: rect, parentOrigin: panelOrigin, zoom: zoom)
        let offset = CGPoint(x: rect.minX * zoom, y: rect.minY * zoom)
        if contentOffset != offset { contentOffset = offset }
    }
}

final class PanelCanvasContainerView: UIView, CanvasViewportObserver {
    private(set) var canvases: [UUID: LayerCanvasView] = [:]
    private let maskLayer = CAShapeLayer()

    /// Panel rectangle and page size, in page coordinates.
    var panelFrame: CGRect = .zero
    var pageSize: CGSize = .zero
    weak var viewport: CanvasViewport? {
        didSet {
            guard viewport !== oldValue else { return }
            oldValue?.removeObserver(self)
            viewport?.addObserver(self)
            region = nil
        }
    }
    private var region: ScreenResolutionRegion?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = true
        layer.mask = maskLayer
        overrideUserInterfaceStyle = .light
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Panel outline in local coordinates. Rectangular today; any polygon works.
    var clipPath: UIBezierPath = UIBezierPath() {
        didSet {
            // Standalone layers animate implicitly; clipping must track drags exactly.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            maskLayer.path = clipPath.cgPath
            CATransaction.commit()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        maskLayer.frame = bounds
        if maskLayer.path == nil { maskLayer.path = UIBezierPath(rect: bounds).cgPath }
        CATransaction.commit()
    }

    func canvas(for layerID: UUID) -> LayerCanvasView? { canvases[layerID] }

    /// Only touches inside the panel's outline count: tilted panels' bounding
    /// boxes overlap their neighbours.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard super.point(inside: point, with: event) else { return false }
        return clipPath.contains(point)
    }

    func addCanvas(_ canvas: LayerCanvasView) {
        canvases[canvas.layerID] = canvas
        addSubview(canvas)
        layoutCanvases()
    }

    func viewportDidChange(_ viewport: CanvasViewport) { layoutCanvases() }

    /// Points every canvas at the visible part of this panel.
    func layoutCanvases() {
        guard pageSize.width > 0, pageSize.height > 0 else { return }
        let zoom: CGFloat
        let pageRect: CGRect
        if let viewport, viewport.pageSize == pageSize {
            if viewport.needsNewRegion(region) { region = viewport.makeRegion() }
            zoom = region?.zoom ?? 1
            pageRect = (region?.rect ?? CGRect(origin: .zero, size: pageSize)).intersection(panelFrame)
        } else {
            zoom = 1
            pageRect = panelFrame
        }
        for canvas in canvases.values {
            canvas.show(pageRect: pageRect, panelOrigin: panelFrame.origin, zoom: zoom, pageSize: pageSize)
        }
    }

    func removeCanvas(_ layerID: UUID) {
        canvases.removeValue(forKey: layerID)?.removeFromSuperview()
    }

    func sortCanvases() {
        for canvas in canvases.values.sorted(by: { $0.layerKind.zOrder < $1.layerKind.zOrder }) {
            bringSubviewToFront(canvas)
        }
    }
}

struct PanelCanvasView: UIViewRepresentable {
    let session: EditorSession
    let pageID: UUID
    let panel: ComicPanel
    let panelFrame: CGRect
    /// The panel's outline (page coordinates); the canvases are clipped to it.
    let panelShape: PanelShape
    let pageSize: CGSize
    /// This panel is the selected drawing target.
    let isActive: Bool
    /// Draw mode is on (otherwise every canvas is locked).
    let drawingEnabled: Bool
    let activeLayerKind: LayerKind
    let pencilOnly: Bool
    let reloadToken: Int

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeUIView(context: Context) -> PanelCanvasContainerView {
        let container = PanelCanvasContainerView()
        context.coordinator.container = container
        return container
    }

    func updateUIView(_ container: PanelCanvasContainerView, context: Context) {
        let coordinator = context.coordinator
        coordinator.pageID = pageID
        container.clipPath = UIBezierPath(cgPath: panelShape.offsetBy(dx: -panelFrame.minX, dy: -panelFrame.minY).path)
        container.panelFrame = panelFrame
        container.pageSize = pageSize
        container.viewport = session.viewport

        // Create / remove canvases to mirror the panel's layers.
        let liveIDs = Set(panel.layers.map(\.id))
        for id in container.canvases.keys where !liveIDs.contains(id) {
            container.removeCanvas(id)
        }
        let reload = coordinator.reloadToken != reloadToken
        coordinator.reloadToken = reloadToken
        for layer in panel.layers {
            let canvas = container.canvas(for: layer.id) ?? coordinator.makeCanvas(for: layer, in: container)
            if reload {
                coordinator.isApplyingDrawing = true
                canvas.drawing = session.drawings.drawing(for: layer.id)
                coordinator.isApplyingDrawing = false
            }
            canvas.alpha = CGFloat(layer.opacity)
            canvas.isHidden = !layer.isVisible
            canvas.drawingPolicy = pencilOnly ? .pencilOnly : .anyInput
            canvas.isUserInteractionEnabled = drawingEnabled && isActive && layer.kind == activeLayerKind && layer.isVisible
        }
        container.sortCanvases()
        container.layoutCanvases()
        container.isUserInteractionEnabled = drawingEnabled && isActive

        let target = (drawingEnabled && isActive)
            ? panel.layer(activeLayerKind).flatMap { container.canvas(for: $0.id) }
            : nil
        coordinator.focus(target)
    }

    static func dismantleUIView(_ container: PanelCanvasContainerView, coordinator: Coordinator) {
        container.viewport = nil
        coordinator.focus(nil)
    }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency PKCanvasViewDelegate {
        let session: EditorSession
        weak var container: PanelCanvasContainerView?
        var pageID = UUID()
        var reloadToken = 0
        var isApplyingDrawing = false
        private weak var focused: LayerCanvasView?

        init(session: EditorSession) { self.session = session }

        func makeCanvas(for layer: PanelLayer, in container: PanelCanvasContainerView) -> LayerCanvasView {
            let canvas = LayerCanvasView()
            canvas.layerID = layer.id
            canvas.layerKind = layer.kind
            canvas.backgroundColor = .clear
            canvas.isOpaque = false
            canvas.isScrollEnabled = false
            canvas.showsVerticalScrollIndicator = false
            canvas.showsHorizontalScrollIndicator = false
            canvas.contentInsetAdjustmentBehavior = .never
            canvas.overrideUserInterfaceStyle = .light
            canvas.isUserInteractionEnabled = false
            isApplyingDrawing = true
            canvas.drawing = session.drawings.drawing(for: layer.id)
            isApplyingDrawing = false
            canvas.delegate = self
            container.addCanvas(canvas)
            session.registerCanvas(canvas)
            return canvas
        }

        /// Hands the shared `PKToolPicker` to the active canvas (or hides it).
        func focus(_ canvas: LayerCanvasView?) {
            guard focused !== canvas else { return }
            let picker = session.toolPicker
            if let previous = focused {
                picker.removeObserver(previous)
                if canvas == nil { picker.setVisible(false, forFirstResponder: previous) }
                if previous.isFirstResponder { previous.resignFirstResponder() }
            }
            focused = canvas
            guard let canvas else { return }
            picker.addObserver(canvas)
            canvas.tool = picker.selectedTool
            picker.setVisible(true, forFirstResponder: canvas)
            Task { @MainActor [weak canvas] in
                // Needs to be in a window before it can become first responder.
                canvas?.becomeFirstResponder()
            }
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !isApplyingDrawing, let canvas = canvasView as? LayerCanvasView else { return }
            session.drawingChanged(canvas.drawing, layerID: canvas.layerID, pageID: pageID)
        }
    }
}
