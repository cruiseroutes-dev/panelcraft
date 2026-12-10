import PDFKit
import PencilKit
import UIKit

/// High-resolution CoreGraphics renderer shared by thumbnails, PNG/JPEG and PDF.
///
/// Draw order per page: white paper → each panel's fills and visible layers clipped to
/// the panel → crisp vector panel borders → vector speech bubbles + text.
/// Pencil strokes are rasterised at `rasterScale` (e.g. 300/72 for 300 DPI);
/// borders, bubbles and lettering stay vector in the PDF.
@MainActor
enum ComicRenderer {

    static func drawPage(_ page: ComicPage, project: ComicProject, drawings: DrawingStore,
                         in ctx: CGContext, rasterScale: CGFloat) {
        let bounds = project.pageBounds
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(bounds)

        let layout = project.layout(for: page)

        // PencilKit adapts ink colours to dark mode; always render as light paper.
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            for panel in page.panels {
                guard let frame = layout.panelFrames[panel.id], frame.width > 0, frame.height > 0,
                      let shape = layout.shape(of: panel.id) else { continue }
                // Fills (vector) sit under all of the panel's drawing layers.
                PanelFillRenderer.draw(panel, shape: shape, in: ctx)
                ctx.saveGState()
                ctx.addPath(shape.path)
                ctx.clip()
                for layer in panel.orderedLayers where layer.isVisible {
                    guard let drawing = drawings.drawings[layer.id], !drawing.strokes.isEmpty else { continue }
                    let image = drawing.image(from: frame, scale: rasterScale)
                    image.draw(in: frame, blendMode: .normal, alpha: CGFloat(layer.opacity))
                }
                ctx.restoreGState()
            }
        }

        // Panel borders (just inside the panel edge; removed edges are skipped).
        PanelBorderGeometry.drawBorders(page: page, layout: layout, width: project.borderWidth, in: ctx)

        for bubble in page.bubbles {
            drawBubble(bubble, in: ctx)
        }
    }

    static func drawBubble(_ bubble: SpeechBubble, in ctx: CGContext, includingText: Bool = true) {
        let path = BubbleGeometry.outlinePath(for: bubble)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fillPath()
        ctx.addPath(path)
        ctx.setStrokeColor(UIColor.black.cgColor)
        ctx.setLineWidth(BubbleGeometry.strokeWidth)
        ctx.setLineJoin(.round)
        ctx.strokePath()
        ctx.restoreGState()

        let text = bubble.displayText
        guard includingText, !text.isEmpty else { return }
        let rect = BubbleGeometry.textRect(for: bubble)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = switch bubble.alignment {
        case .leading: .left
        case .center: .center
        case .trailing: .right
        }
        paragraph.lineBreakMode = .byWordWrapping
        let font = UIFont(name: bubble.fontName, size: bubble.fontSize) ?? .boldSystemFont(ofSize: bubble.fontSize)
        let attributed = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: UIColor.black, .paragraphStyle: paragraph,
        ])
        let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let measured = attributed.boundingRect(with: CGSize(width: rect.width, height: .greatestFiniteMagnitude),
                                               options: options, context: nil)
        let height = ceil(measured.height)
        let drawRect = CGRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width, height: height)
        UIGraphicsPushContext(ctx)
        attributed.draw(with: drawRect, options: options, context: nil)
        UIGraphicsPopContext()
    }

    // MARK: Raster

    /// Renders a page at `dpi` dots per inch.
    static func image(page: ComicPage, project: ComicProject, drawings: DrawingStore,
                      dpi: CGFloat) -> UIImage {
        image(page: page, project: project, drawings: drawings, scale: dpi / 72)
    }

    /// Renders a page at `scale` pixels per point.
    static func image(page: ComicPage, project: ComicProject, drawings: DrawingStore,
                      scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let pixelSize = CGSize(width: (project.pageSize.width * scale).rounded(),
                               height: (project.pageSize.height * scale).rounded())
        let renderer = UIGraphicsImageRenderer(size: pixelSize, format: format)
        return renderer.image { context in
            context.cgContext.scaleBy(x: scale, y: scale)
            drawPage(page, project: project, drawings: drawings, in: context.cgContext, rasterScale: scale)
        }
    }

    static func thumbnail(page: ComicPage, project: ComicProject, drawings: DrawingStore,
                          maxDimension: CGFloat) -> UIImage {
        let scale = maxDimension / max(project.pageSize.width, project.pageSize.height)
        return image(page: page, project: project, drawings: drawings, scale: scale)
    }

    static func thumbnailPNG(project: ComicProject, drawings: DrawingStore, maxDimension: CGFloat) -> Data? {
        guard let first = project.pages.first else { return nil }
        return thumbnail(page: first, project: project, drawings: drawings, maxDimension: maxDimension).pngData()
    }

    // MARK: PDF

    /// Multi-page print PDF. Page boxes are the trim size in points; pencil art
    /// is embedded at `dpi`.
    static func pdfDocument(project: ComicProject, drawings: DrawingStore, dpi: CGFloat) -> PDFDocument? {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: project.title,
            kCGPDFContextCreator as String: "PanelCraft",
        ]
        let renderer = UIGraphicsPDFRenderer(bounds: project.pageBounds, format: format)
        let data = renderer.pdfData { context in
            for page in project.pages {
                context.beginPage()
                drawPage(page, project: project, drawings: drawings, in: context.cgContext, rasterScale: dpi / 72)
            }
        }
        guard let document = PDFDocument(data: data) else { return nil }
        document.documentAttributes = [
            PDFDocumentAttribute.titleAttribute: project.title,
            PDFDocumentAttribute.creatorAttribute: "PanelCraft",
            PDFDocumentAttribute.creationDateAttribute: Date(),
        ]
        return document
    }
}
