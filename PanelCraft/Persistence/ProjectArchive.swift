import Foundation
import PencilKit

/// Lightweight metadata used by the project browser.
struct ProjectSummary: Identifiable, Hashable, Sendable {
    let id: UUID
    let title: String
    let preset: PagePreset
    let pageCount: Int
    let modifiedAt: Date
    let thumbnailURL: URL
}

/// On-disk format — one bundle directory per comic in Documents/Comics:
///
///     <uuid>.panelcraft/
///         project.json          Codable `ComicProject` (layout trees, bubbles…)
///         thumbnail.png         cover thumbnail for the browser
///         Drawings/<layer>.pkdrawing   one PencilKit drawing per panel layer
///
/// Drawings live in page coordinates, so resizing a panel reveals or hides
/// art instead of distorting it.
enum ProjectArchive {
    static let bundleExtension = "panelcraft"

    static var rootDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Comics", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func bundleURL(for id: UUID) -> URL {
        rootDirectory.appendingPathComponent("\(id.uuidString).\(bundleExtension)", isDirectory: true)
    }

    static func thumbnailURL(for id: UUID) -> URL {
        bundleURL(for: id).appendingPathComponent("thumbnail.png")
    }

    private static func drawingsURL(for id: UUID) -> URL {
        bundleURL(for: id).appendingPathComponent("Drawings", isDirectory: true)
    }

    private static func drawingURL(project: UUID, layer: UUID) -> URL {
        drawingsURL(for: project).appendingPathComponent("\(layer.uuidString).pkdrawing")
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    // MARK: Save

    /// Writes the project JSON, every changed drawing, and prunes drawings
    /// whose layers no longer exist.
    static func save(_ project: ComicProject,
                     changedDrawings: [UUID: PKDrawing],
                     thumbnailPNG: Data?) throws {
        let fm = FileManager.default
        let bundle = bundleURL(for: project.id)
        let drawingsDir = drawingsURL(for: project.id)
        try fm.createDirectory(at: drawingsDir, withIntermediateDirectories: true)

        for (layerID, drawing) in changedDrawings {
            let url = drawingURL(project: project.id, layer: layerID)
            if drawing.strokes.isEmpty {
                try? fm.removeItem(at: url)
            } else {
                try drawing.dataRepresentation().write(to: url, options: .atomic)
            }
        }

        let live = project.allLayerIDs
        if let files = try? fm.contentsOfDirectory(at: drawingsDir, includingPropertiesForKeys: nil) {
            for file in files where file.pathExtension == "pkdrawing" {
                let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent)
                if id.map({ !live.contains($0) }) ?? true { try? fm.removeItem(at: file) }
            }
        }

        let json = try encoder.encode(project)
        try json.write(to: bundle.appendingPathComponent("project.json"), options: .atomic)
        if let thumbnailPNG {
            try? thumbnailPNG.write(to: thumbnailURL(for: project.id), options: .atomic)
        }
    }

    // MARK: Load

    static func loadProject(id: UUID) throws -> ComicProject {
        let data = try Data(contentsOf: bundleURL(for: id).appendingPathComponent("project.json"))
        return try decoder.decode(ComicProject.self, from: data)
    }

    static func loadDrawings(for project: ComicProject) -> [UUID: PKDrawing] {
        var result: [UUID: PKDrawing] = [:]
        for layerID in project.allLayerIDs {
            let url = drawingURL(project: project.id, layer: layerID)
            guard let data = try? Data(contentsOf: url),
                  let drawing = try? PKDrawing(data: data) else { continue }
            result[layerID] = drawing
        }
        return result
    }

    static func loadSummaries() -> [ProjectSummary] {
        let fm = FileManager.default
        guard let bundles = try? fm.contentsOfDirectory(at: rootDirectory, includingPropertiesForKeys: nil) else { return [] }
        return bundles
            .filter { $0.pathExtension == bundleExtension }
            .compactMap { url -> ProjectSummary? in
                guard let data = try? Data(contentsOf: url.appendingPathComponent("project.json")),
                      let project = try? decoder.decode(ComicProject.self, from: data) else { return nil }
                return ProjectSummary(id: project.id, title: project.title, preset: project.preset,
                                      pageCount: project.pages.count, modifiedAt: project.modifiedAt,
                                      thumbnailURL: thumbnailURL(for: project.id))
            }
            .sorted { $0.modifiedAt > $1.modifiedAt }
    }

    static func delete(id: UUID) throws {
        try FileManager.default.removeItem(at: bundleURL(for: id))
    }

    /// Copies a whole bundle under a fresh id (drawings keep their layer ids).
    static func duplicate(id: UUID, newTitle: String) throws -> ComicProject {
        var project = try loadProject(id: id)
        let source = bundleURL(for: id)
        project.id = UUID()
        project.title = newTitle
        project.createdAt = Date()
        project.modifiedAt = Date()
        try FileManager.default.copyItem(at: source, to: bundleURL(for: project.id))
        try save(project, changedDrawings: [:], thumbnailPNG: nil)
        return project
    }
}
