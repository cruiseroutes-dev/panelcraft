import SwiftUI
import UIKit

/// Everything vector on the page that has to stay sharp when zoomed: panel
/// borders, speech bubbles with their lettering, the active-panel ring and,
/// in Panels mode, faint guides where border lines were removed.
///
/// Drawn with the same CoreGraphics code as the exporters, into a view that
/// covers only the visible part of the page at screen resolution (see
/// `CanvasViewport`). Not interactive: the SwiftUI layers above handle touches.
struct PageVectorView: UIViewRepresentable {
    let viewport: CanvasViewport
    let content: PageVectorContent

    func makeUIView(context: Context) -> PageVectorContainerView {
        PageVectorContainerView()
    }

    func updateUIView(_ view: PageVectorContainerView, context: Context) {
        view.viewport = viewport
        view.content = content
    }

    static func dismantleUIView(_ view: PageVectorContainerView, coordinator: Void) {
        view.viewport = nil
    }
}

struct PageVectorContent: Equatable {
    enum Part: Equatable {
        /// Paint-bucket fills, placed under the PencilKit canvases.
        case fills
        /// Borders, bubbles and editor guides, placed above the canvases.
        case overlay
    }

    var part: Part = .overlay
    var page: ComicPage
    var panelShapes: [UUID: PanelShape]
    var pageSize: CGSize
    var borderWidth: CGFloat
    var highlightedPanelID: UUID?
    /// Solid ring in Panels mode, dashed otherwise.
    var dashedHighlight: Bool
    /// Show dashed guides for removed border lines (Panels mode).
    var showsRemovedBorders: Bool
    /// That bubble's text is drawn by its live text field instead.
    var editingBubbleID: UUID?
}

final class PageVectorContainerView: UIView, CanvasViewportObserver {
    private let renderView = PageVectorRenderView()
    private var region: ScreenResolutionRegion?

    weak var viewport: CanvasViewport? {
        didSet {
            guard viewport !== oldValue else { return }
            oldValue?.removeObserver(self)
            viewport?.addObserver(self)
            region = nil
            layoutRenderView()
        }
    }

    var content: PageVectorContent? {
        didSet {
            guard content != oldValue else { return }
            renderView.content = content
            if content?.pageSize != oldValue?.pageSize { region = nil }
            layoutRenderView()
            renderView.setNeedsDisplay()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        clipsToBounds = false
        addSubview(renderView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func viewportDidChange(_ viewport: CanvasViewport) { layoutRenderView() }

    private func layoutRenderView() {
        guard let content, content.pageSize.width > 0 else { return }
        let next: ScreenResolutionRegion
        if let viewport, viewport.pageSize == content.pageSize {
            if viewport.needsNewRegion(region) { region = viewport.makeRegion() }
            next = region ?? ScreenResolutionRegion(rect: CGRect(origin: .zero, size: content.pageSize), zoom: 1)
        } else {
            next = ScreenResolutionRegion(rect: CGRect(origin: .zero, size: content.pageSize), zoom: 1)
        }
        guard next != renderView.region else { return }
        renderView.region = next
        renderView.place(covering: next.rect, parentOrigin: .zero, zoom: next.zoom)
        renderView.setNeedsDisplay()
    }
}

final class PageVectorRenderView: UIView {
    var content: PageVectorContent?
    var region: ScreenResolutionRegion?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
        overrideUserInterfaceStyle = .light
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ rect: CGRect) {
        guard let content, let region, region.zoom > 0, let ctx = UIGraphicsGetCurrentContext() else { return }
        // This view's coordinates are page coordinates scaled by the zoom.
        ctx.scaleBy(x: region.zoom, y: region.zoom)
        ctx.translateBy(x: -region.rect.minX, y: -region.rect.minY)
        let layout = PageLayout(panelShapes: content.panelShapes)

        if content.part == .fills {
            for panel in content.page.panels {
                guard let shape = content.panelShapes[panel.id] else { continue }
                PanelFillRenderer.draw(panel, shape: shape, in: ctx)
            }
            return
        }

        PanelBorderGeometry.drawBorders(page: content.page, layout: layout, width: content.borderWidth, in: ctx)

        if content.showsRemovedBorders {
            ctx.saveGState()
            ctx.setStrokeColor(UIColor.systemGray.withAlphaComponent(0.8).cgColor)
            let width = max(1, content.borderWidth * 0.5)
            ctx.setLineWidth(width)
            ctx.setLineDash(phase: 0, lengths: [width * 3, width * 2.5])
            for panel in content.page.panels {
                guard let shape = content.panelShapes[panel.id] else { continue }
                for (a, b) in PanelBorderGeometry.removedLines(of: shape, width: content.borderWidth,
                                                              hidden: panel.hiddenBorders) {
                    ctx.move(to: a)
                    ctx.addLine(to: b)
                }
            }
            ctx.strokePath()
            ctx.restoreGState()
        }

        if let id = content.highlightedPanelID, let shape = content.panelShapes[id] {
            ctx.saveGState()
            ctx.setStrokeColor(tintColor.cgColor)
            ctx.setLineWidth(2)
            if content.dashedHighlight { ctx.setLineDash(phase: 0, lengths: [6, 4]) }
            ctx.addPath(shape.inset { _ in -3 }.path)
            ctx.strokePath()
            ctx.restoreGState()
        }

        for bubble in content.page.bubbles {
            ComicRenderer.drawBubble(bubble, in: ctx, includingText: bubble.id != content.editingBubbleID)
        }
    }
}
