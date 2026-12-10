#if DEBUG
import Foundation
import PencilKit
import UIKit

/// Debug-only sample content used by CI to screenshot the app and exercise the
/// export pipeline. Enabled with launch arguments, e.g.
///
///     -PanelCraftDemo YES -PanelCraftDemoMode panels -PanelCraftDemoOpen YES
///
/// Launch arguments in that form land in `UserDefaults`' argument domain.
@MainActor
enum DemoContent {
    static let projectID = UUID(uuidString: "D3A0D3A0-0000-4000-8000-00000000C0DE")!

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: "PanelCraftDemo") }
    static var opensEditor: Bool { UserDefaults.standard.object(forKey: "PanelCraftDemoOpen") == nil
        || UserDefaults.standard.bool(forKey: "PanelCraftDemoOpen") }
    static var mode: EditorMode {
        EditorMode(rawValue: UserDefaults.standard.string(forKey: "PanelCraftDemoMode") ?? "") ?? .draw
    }
    /// `-PanelCraftDemoFill YES`: smart-fill the first panel's face on open.
    static var fillsOnOpen: Bool { isEnabled && UserDefaults.standard.bool(forKey: "PanelCraftDemoFill") }

    /// Inside the head drawn by `inkDrawing(in:variant:)` for the first panel.
    static func fillPoint(in session: EditorSession) -> CGPoint? {
        guard let panel = session.currentPage.orderedPanels.first,
              let frame = session.currentLayout.panelFrames[panel.id] else { return nil }
        let r = min(frame.width, frame.height) * 0.18
        return CGPoint(x: frame.midX - frame.width * 0.15, y: frame.midY + r * 0.85)
    }

    /// Optional zoom (relative to fit-to-screen) to open the page at, e.g. `-PanelCraftDemoZoom 6`.
    static var zoom: CGFloat? {
        let value = UserDefaults.standard.double(forKey: "PanelCraftDemoZoom")
        return isEnabled && value > 0 ? CGFloat(value) : nil
    }

    /// Writes (or rewrites) the sample comic and its exports. Returns its id.
    static func install() -> UUID {
        var project = ComicProject(title: "Demo Comic", preset: .usComic, firstPageTemplate: .classicSix, pageCount: 1)
        project.id = projectID
        project.pages.append(ComicPage(template: .splash))
        project.pages.append(ComicPage(template: .dynamic))
        // Tilted gutters on page 1, so CI screenshots show non-rectangular panels.
        project.pages[0].layout.slants = [-24, 18]
        if !project.pages[0].layout.children.isEmpty {
            project.pages[0].layout.children[0].slants = [30]
        }

        let store = DrawingStore()
        for page in project.pages {
            let layout = project.layout(for: page)
            for (index, panel) in page.orderedPanels.enumerated() {
                guard let frame = layout.panelFrames[panel.id] else { continue }
                if let ink = panel.layer(.ink) { store.set(inkDrawing(in: frame, variant: index), for: ink.id) }
                if let sketch = panel.layer(.sketch) { store.set(sketchDrawing(in: frame), for: sketch.id) }
                if let color = panel.layer(.color), index.isMultiple(of: 2) {
                    store.set(colorDrawing(in: frame), for: color.id)
                }
            }
        }

        // Page 1, first panel: its bottom border line removed (open-edge panel).
        if let firstID = project.pages[0].orderedPanels.first?.id,
           let index = project.pages[0].panels.firstIndex(where: { $0.id == firstID }) {
            project.pages[0].panels[index].hiddenBorders = [.bottom]
        }

        // Bubbles on page 1: one of each kind, one crossing a panel border.
        let first = project.layout(for: project.pages[0])
        let frames = project.pages[0].orderedPanels.compactMap { first.panelFrames[$0.id] }
        if frames.count >= 6 {
            project.pages[0].bubbles = [
                SpeechBubble(kind: .speech, frame: CGRect(x: frames[0].minX + 16, y: frames[0].minY + 12, width: 130, height: 74),
                             tailTip: CGPoint(x: frames[0].midX + 10, y: frames[0].maxY - 30), text: "Is this thing on?"),
                SpeechBubble(kind: .thought, frame: CGRect(x: frames[1].minX + 20, y: frames[1].minY + 10, width: 140, height: 84),
                             tailTip: CGPoint(x: frames[1].midX + 20, y: frames[1].maxY - 34), text: "Hmm… pencil only?"),
                SpeechBubble(kind: .shout, frame: CGRect(x: frames[2].maxX - 90, y: frames[2].maxY - 60, width: 170, height: 110),
                             tailTip: CGPoint(x: frames[2].midX - 10, y: frames[2].midY), text: "KABOOM!",
                             fontName: ComicFont.markerFelt.rawValue, fontSize: 18),
                SpeechBubble(kind: .caption, frame: CGRect(x: frames[4].minX + 6, y: frames[4].minY + 6, width: 150, height: 40),
                             tailTip: .zero, showsTail: false, text: "Meanwhile, across town…", alignment: .leading),
            ]
        }

        do {
            try? FileManager.default.removeItem(at: ProjectArchive.bundleURL(for: projectID))
            let thumbnail = ComicRenderer.thumbnailPNG(project: project, drawings: store, maxDimension: 360)
            try ProjectArchive.save(project, changedDrawings: store.takeDirty(), thumbnailPNG: thumbnail)
            try writeExports(project: project)
        } catch {
            print("DemoContent failed: \(error)")
        }
        return projectID
    }

    /// Round-trips through disk (like a real open), then exports PNG, JPEG and PDF.
    private static func writeExports(project: ComicProject) throws {
        let session = try EditorSession.open(id: project.id)
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DemoExports", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for format in ExportFormat.allCases {
            let url = try ExportService.export(session: session, format: format, dpi: 300, jpegQuality: 0.85)
            try FileManager.default.copyItem(at: url, to: dir.appendingPathComponent(url.lastPathComponent))
        }
        print("DemoContent exports written to \(dir.path)")
    }

    // MARK: Synthetic strokes (page coordinates)

    private static func stroke(_ points: [CGPoint], ink: PKInk, width: CGFloat) -> PKStroke {
        let controlPoints = points.enumerated().map { index, point in
            PKStrokePoint(location: point, timeOffset: TimeInterval(index) * 0.01,
                          size: CGSize(width: width, height: width), opacity: 1, force: 1,
                          azimuth: 0, altitude: .pi / 2)
        }
        let path = PKStrokePath(controlPoints: controlPoints, creationDate: Date())
        return PKStroke(ink: ink, path: path, transform: .identity, mask: nil)
    }

    private static func ellipse(center: CGPoint, rx: CGFloat, ry: CGFloat, steps: Int = 40) -> [CGPoint] {
        (0...steps).map { i in
            let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
            return CGPoint(x: center.x + rx * cos(t), y: center.y + ry * sin(t))
        }
    }

    private static func inkDrawing(in frame: CGRect, variant: Int) -> PKDrawing {
        let ink = PKInk(.pen, color: .black)
        let head = CGPoint(x: frame.midX + CGFloat(variant % 3 - 1) * frame.width * 0.15, y: frame.midY)
        let r = min(frame.width, frame.height) * 0.18
        var strokes = [
            // Ground line deliberately overshoots the panel on both sides:
            // the clipping should hide everything past the border.
            stroke([CGPoint(x: frame.minX - 40, y: frame.maxY - 18), CGPoint(x: frame.maxX + 40, y: frame.maxY - 22)], ink: ink, width: 3),
            stroke(ellipse(center: head, rx: r, ry: r * 1.1), ink: ink, width: 3.5),
            stroke(ellipse(center: CGPoint(x: head.x - r * 0.35, y: head.y - r * 0.2), rx: r * 0.1, ry: r * 0.1, steps: 12), ink: ink, width: 4),
            stroke(ellipse(center: CGPoint(x: head.x + r * 0.35, y: head.y - r * 0.2), rx: r * 0.1, ry: r * 0.1, steps: 12), ink: ink, width: 4),
        ]
        let smile = (0...16).map { i -> CGPoint in
            let t = CGFloat.pi * (0.15 + 0.7 * CGFloat(i) / 16)
            return CGPoint(x: head.x + r * 0.55 * cos(t), y: head.y + r * 0.15 + r * 0.4 * sin(t))
        }
        strokes.append(stroke(smile, ink: ink, width: 3))
        strokes.append(stroke([CGPoint(x: head.x, y: head.y + r * 1.1), CGPoint(x: head.x, y: frame.maxY - 20)], ink: ink, width: 3))
        return PKDrawing(strokes: strokes)
    }

    private static func sketchDrawing(in frame: CGRect) -> PKDrawing {
        let ink = PKInk(.pencil, color: .systemBlue)
        let strokes = (0..<3).map { i -> PKStroke in
            let y = frame.minY + frame.height * (0.25 + 0.2 * CGFloat(i))
            return stroke([CGPoint(x: frame.minX + 10, y: y), CGPoint(x: frame.maxX - 10, y: y + 6)], ink: ink, width: 2)
        }
        return PKDrawing(strokes: strokes)
    }

    private static func colorDrawing(in frame: CGRect) -> PKDrawing {
        let ink = PKInk(.marker, color: UIColor.systemYellow.withAlphaComponent(0.6))
        let strokes = stride(from: frame.minY, through: frame.maxY, by: 14).map { y in
            stroke([CGPoint(x: frame.minX - 20, y: y), CGPoint(x: frame.maxX + 20, y: y + 10)], ink: ink, width: 14)
        }
        return PKDrawing(strokes: strokes)
    }
}
#endif
