import PencilKit
import SwiftUI
import UIKit

/// One `PKCanvasView` per panel layer, each sized to the *whole page* and
/// offset so strokes are stored in page coordinates, then clipped by this
/// container's bounds (= the panel rectangle). Strokes therefore can never
/// show up in the gutters, and resizing a panel reveals/hides art rather
/// than distorting it.
final class LayerCanvasView: PKCanvasView {
    var layerID = UUID()
    var layerKind: LayerKind = .ink
}

final class PanelCanvasContainerView: UIView {
    private(set) var canvases: [UUID: LayerCanvasView] = [:]
    private let maskLayer = CAShapeLayer()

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

    func addCanvas(_ canvas: LayerCanvasView) {
        canvases[canvas.layerID] = canvas
        addSubview(canvas)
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
        container.clipPath = UIBezierPath(rect: CGRect(origin: .zero, size: panelFrame.size))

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
            // Page-sized canvas, shifted so page coordinates line up.
            let canvasFrame = CGRect(x: -panelFrame.minX, y: -panelFrame.minY, width: pageSize.width, height: pageSize.height)
            if canvas.frame != canvasFrame { canvas.frame = canvasFrame }
            canvas.alpha = CGFloat(layer.opacity)
            canvas.isHidden = !layer.isVisible
            canvas.drawingPolicy = pencilOnly ? .pencilOnly : .anyInput
            canvas.isUserInteractionEnabled = drawingEnabled && isActive && layer.kind == activeLayerKind && layer.isVisible
        }
        container.sortCanvases()
        container.isUserInteractionEnabled = drawingEnabled && isActive

        let target = (drawingEnabled && isActive)
            ? panel.layer(activeLayerKind).flatMap { container.canvas(for: $0.id) }
            : nil
        coordinator.focus(target)
    }

    static func dismantleUIView(_ container: PanelCanvasContainerView, coordinator: Coordinator) {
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
