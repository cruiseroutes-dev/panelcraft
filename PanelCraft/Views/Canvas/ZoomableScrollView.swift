import PencilKit
import SwiftUI
import UIKit

/// Hosts the page's SwiftUI content inside a `UIScrollView` so the whole
/// page (canvases, borders, bubbles) zooms and pans as one.
///
/// Panning needs **two fingers** and pinch zooms, so single touches are left
/// for drawing, selecting panels and dragging handles.
struct ZoomableScrollView: UIViewRepresentable {
    let contentSize: CGSize
    /// Changing this re-fits the page (e.g. when switching pages).
    let fitToken: AnyHashable
    let content: AnyView

    func makeCoordinator() -> Coordinator { Coordinator(rootView: content) }

    func makeUIView(context: Context) -> CenteringScrollView {
        let scrollView = CenteringScrollView()
        scrollView.delegate = context.coordinator
        scrollView.maximumZoomScale = 8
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
            // Re-rasterise PencilKit at the new zoom so strokes stay crisp.
            let displayScale = scrollView.traitCollection.displayScale
            Self.applyRenderScale(scale * displayScale, in: host.view)
        }

        private static func applyRenderScale(_ scale: CGFloat, in view: UIView) {
            for sub in view.subviews {
                if sub is PKCanvasView {
                    setScaleRecursively(scale, sub)
                } else {
                    applyRenderScale(scale, in: sub)
                }
            }
        }

        private static func setScaleRecursively(_ scale: CGFloat, _ view: UIView) {
            view.contentScaleFactor = scale
            view.subviews.forEach { setScaleRecursively(scale, $0) }
        }
    }
}

final class CenteringScrollView: UIScrollView {
    weak var zoomView: UIView?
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
        }
        centerContent()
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
