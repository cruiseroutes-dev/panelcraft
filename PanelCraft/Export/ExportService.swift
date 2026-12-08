import Foundation
import UIKit

enum ExportFormat: String, CaseIterable, Identifiable, Sendable {
    case png, jpeg, pdf
    var id: String { rawValue }
    var title: String {
        switch self {
        case .png: "PNG (Current Page)"
        case .jpeg: "JPEG (Current Page)"
        case .pdf: "PDF (Whole Comic)"
        }
    }
    var fileExtension: String { self == .jpeg ? "jpg" : rawValue }
}

enum ExportError: LocalizedError {
    case encodingFailed
    var errorDescription: String? { "The file could not be encoded." }
}

/// Writes export files into a temporary folder for the share sheet.
@MainActor
enum ExportService {
    static func export(session: EditorSession, format: ExportFormat, dpi: CGFloat, jpegQuality: Double) throws -> URL {
        let project = session.project
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Export", isDirectory: true)
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let base = sanitized(project.title)
        let data: Data
        let name: String
        switch format {
        case .png, .jpeg:
            let page = session.currentPage
            let image = ComicRenderer.image(page: page, project: project, drawings: session.drawings, dpi: dpi)
            let encoded = format == .png ? image.pngData() : image.jpegData(compressionQuality: jpegQuality)
            guard let encoded else { throw ExportError.encodingFailed }
            data = encoded
            name = "\(base) - Page \(session.currentPageIndex + 1).\(format.fileExtension)"
        case .pdf:
            guard let document = ComicRenderer.pdfDocument(project: project, drawings: session.drawings, dpi: dpi),
                  let encoded = document.dataRepresentation() else { throw ExportError.encodingFailed }
            data = encoded
            name = "\(base).pdf"
        }
        let url = directory.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }

    private static func sanitized(_ title: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let cleaned = title.components(separatedBy: invalid).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Comic" : cleaned
    }
}
