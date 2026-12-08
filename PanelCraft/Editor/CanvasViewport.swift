import CoreGraphics
import Foundation
import UIKit

@MainActor
protocol CanvasViewportObserver: AnyObject {
    func viewportDidChange(_ viewport: CanvasViewport)
}

/// What the page scroll view currently shows: its zoom and the visible part of
/// the page, in page coordinates.
///
/// The page is zoomed by a `UIScrollView` transform, and a transform alone just
/// stretches pixels. Views that must stay sharp (PencilKit canvases, borders,
/// bubbles) watch this and re-render the visible area at screen resolution:
/// see `ScreenResolutionRegion` and `UIView.place(covering:parentOrigin:zoom:)`.
@MainActor
final class CanvasViewport {
    private(set) var zoom: CGFloat = 1
    /// Visible page area, or `.null` before the scroll view has laid out.
    private(set) var visibleRect: CGRect = .null
    private(set) var pageSize: CGSize = .zero
    /// False while a pinch or pan is in progress.
    private(set) var isSettled = true

    /// Called when the zoom settles at a new value.
    var onSettledZoomChange: (@MainActor (CGFloat) -> Void)?

    private let observers = NSHashTable<AnyObject>.weakObjects()
    private var lastSettledZoom: CGFloat = 0

    func addObserver(_ observer: CanvasViewportObserver) { observers.add(observer) }
    func removeObserver(_ observer: CanvasViewportObserver) { observers.remove(observer) }

    func update(zoom: CGFloat, visibleRect: CGRect, pageSize: CGSize, settled: Bool) {
        guard zoom > 0, zoom.isFinite else { return }
        let changed = zoom != self.zoom || visibleRect != self.visibleRect
            || pageSize != self.pageSize || settled != isSettled
        self.zoom = zoom
        self.visibleRect = visibleRect
        self.pageSize = pageSize
        isSettled = settled
        guard changed else { return }
        for case let observer as CanvasViewportObserver in observers.allObjects {
            observer.viewportDidChange(self)
        }
        if settled, abs(zoom - lastSettledZoom) > 0.0001 {
            lastSettledZoom = zoom
            onSettledZoomChange?(zoom)
        }
    }

    /// The visible part of the page (the whole page until the scroll view lays out).
    var visiblePageRect: CGRect {
        let page = CGRect(origin: .zero, size: pageSize)
        return visibleRect.isNull ? page : visibleRect.intersection(page)
    }

    /// A region to render: the visible area plus a margin, so short pans don't
    /// reveal unrendered space.
    func makeRegion() -> ScreenResolutionRegion {
        let page = CGRect(origin: .zero, size: pageSize)
        let visible = visiblePageRect
        guard !visible.isNull, !visible.isEmpty else { return ScreenResolutionRegion(rect: page, zoom: zoom) }
        let margin = ScreenResolutionRegion.marginFraction
        let expanded = visible.insetBy(dx: -visible.width * margin, dy: -visible.height * margin)
        return ScreenResolutionRegion(rect: expanded.intersection(page), zoom: zoom)
    }

    /// Whether `region` should be replaced: the visible area left it, or the
    /// zoom settled at a different scale.
    func needsNewRegion(_ region: ScreenResolutionRegion?) -> Bool {
        guard let region else { return true }
        let visible = visiblePageRect
        if !visible.isNull, !visible.isEmpty, !region.rect.insetBy(dx: -0.5, dy: -0.5).contains(visible) {
            return true
        }
        return isSettled && abs(region.zoom - zoom) > 0.0001
    }
}

/// A part of the page rendered 1:1 with screen points at `zoom`.
struct ScreenResolutionRegion: Equatable {
    static let marginFraction: CGFloat = 0.25

    var rect: CGRect
    var zoom: CGFloat
}

extension UIView {
    /// Positions this view so it covers `pageRect` (page coordinates) inside a
    /// superview whose origin sits at `parentOrigin` in page coordinates, while
    /// its own coordinate space is scaled up by `zoom`. The scroll view's zoom
    /// and this view's `1 / zoom` transform cancel out, so it renders at native
    /// screen resolution instead of being magnified.
    ///
    /// Only `bounds.size` is changed, so a scroll view keeps its content offset.
    func place(covering pageRect: CGRect, parentOrigin: CGPoint, zoom: CGFloat) {
        let size = CGSize(width: max(pageRect.width, 0) * zoom, height: max(pageRect.height, 0) * zoom)
        if bounds.size != size { bounds.size = size }
        let center = CGPoint(x: pageRect.midX - parentOrigin.x, y: pageRect.midY - parentOrigin.y)
        if self.center != center { self.center = center }
        let transform = CGAffineTransform(scaleX: 1 / zoom, y: 1 / zoom)
        if self.transform != transform { self.transform = transform }
    }
}
