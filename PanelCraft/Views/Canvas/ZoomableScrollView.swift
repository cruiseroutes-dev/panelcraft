import SwiftUI
import UIKit

/// Hosts the page's SwiftUI content inside a `UIScrollView` so the whole
/// page (canvases, borders, bubbles) zooms and pans as one.
///
/// Panning needs **two fingers** and pinch zooms, so single touches are left
/// for drawing, selecting panels and dragging handles.
///
/// The zoom itself is a plain transform, which would magnify pixels. Every
/// change is published to a `CanvasViewport` so the canvases, borders and
/// bubbles re-render what is on screen at full screen resolution.
struct ZoomableScrollView: UIViewRepresentable {
    let contentSize: CGSize
    /// Changing this re-fits the page (e.g. when switching pages).
    let fitToken: AnyHashable
    /// Receives the zoom and visible page area so content can re-render sharply.
    let viewport: CanvasViewport
    let content: AnyView

    func makeCoordinator() -> Coordinator { Coordinator(rootView: content) }

    func makeUIView(context: Context) -> CenteringScrollView {
        let scrollView = CenteringScrollView()
        scrollView.delegate = context.coordinator
        scrollView.maximumZoomScale = 16
        scrollView.minimumZoomScale = 0.1
        scrollView.bouncesZoom = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.delaysContentTouches = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.panGestureRecognizer.minimumNumberOfTouches = 2
        scrollView.backgroundColor = .clear

        let host = context.coordinator.host
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.frame = CGRect(origin: .zero, size: contentSize)
        scrollView.addSubview(host.view)
        scrollView.zoomView = host.view
        scrollView.pageSize = contentSize
        scrollView.contentSize = contentSize
        scrollView.viewport = viewport
        context.coordinator.fitToken = fitToken
        return scrollView
    }

    func updateUIView(_ scrollView: CenteringScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.host.rootView = content
        if scrollView.pageSize != contentSize {
            scrollView.pageSize = contentSize
            scrollView.zoomScale = 1
            coordinator.host.view.frame = CGRect(origin: .zero, size: contentSize)
            scrollView.contentSize = contentSize
            scrollView.fitToScreen(animated: false)
        }
        if coordinator.fitToken != fitToken {
            coordinator.fitToken = fitToken
            scrollView.fitToScreen(animated: true)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate {
        let host: UIHostingController<AnyView>
        var fitToken: AnyHashable?

        init(rootView: AnyView) {
            host = UIHostingController(rootView: rootView)
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { host.view }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            (scrollView as? CenteringScrollView)?.centerContent()
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            (scrollView as? CenteringScrollView)?.publishViewport(settled: true)
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { (scrollView as? CenteringScrollView)?.publishViewport(settled: true) }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            (scrollView as? CenteringScrollView)?.publishViewport(settled: true)
        }

        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
            (scrollView as? CenteringScrollView)?.publishViewport(settled: true)
        }
    }
}

final class CenteringScrollView: UIScrollView {
    weak var zoomView: UIView?
    weak var viewport: CanvasViewport?
    var pageSize: CGSize = .zero
    private var didInitialFit = false

    var fitScale: CGFloat {
        guard pageSize.width > 0, pageSize.height > 0, bounds.width > 0, bounds.height > 0 else { return 1 }
        let padding: CGFloat = 48
        return min((bounds.width - padding) / pageSize.width, (bounds.height - padding) / pageSize.height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        minimumZoomScale = fitScale * 0.5
        if !didInitialFit {
            didInitialFit = true
            zoomScale = fitScale
            #if DEBUG
            if let demoZoom = DemoContent.zoom {
                // CI: look closely at the first panel to check rendering sharpness.
                zoomScale = fitScale * demoZoom
                contentOffset = CGPoint(x: 70 * zoomScale, y: 70 * zoomScale)
            }
            #endif
        }
        centerContent()
        publishViewport(settled: !(isZooming || isZoomBouncing || isDragging || isDecelerating
                                   || pinchGestureRecognizer?.state == .changed))
    }

    /// Reports the zoom and the visible page area (in page coordinates).
    func publishViewport(settled: Bool) {
        guard let viewport, let zoomView, bounds.width > 0 else { return }
        let visible = convert(bounds, to: zoomView)
        viewport.update(zoom: zoomScale, visibleRect: visible, pageSize: pageSize, settled: settled)
    }

    func fitToScreen(animated: Bool) {
        setZoomScale(fitScale, animated: animated)
        centerContent()
    }

    func centerContent() {
        let horizontal = max((bounds.width - contentSize.width) / 2, 0)
        let vertical = max((bounds.height - contentSize.height) / 2, 0)
        let insets = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
        if contentInset != insets { contentInset = insets }
    }
}
