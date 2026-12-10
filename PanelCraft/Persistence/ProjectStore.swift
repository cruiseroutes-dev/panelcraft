import Foundation
import Observation

/// Drives the project browser: lists, creates, renames, duplicates, deletes.
@MainActor
@Observable
final class ProjectStore {
    private(set) var summaries: [ProjectSummary] = []
    var lastError: String?

    init() { refresh() }

    func refresh() {
        summaries = ProjectArchive.loadSummaries()
    }

    @discardableResult
    func create(title: String, preset: PagePreset, template: LayoutTemplate, pageCount: Int,
                includesCover: Bool = false) -> UUID? {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let project = ComicProject(title: name.isEmpty ? "Untitled Comic" : name,
                                   preset: preset, firstPageTemplate: template, pageCount: pageCount,
                                   includesCover: includesCover)
        do {
            try ProjectArchive.save(project, changedDrawings: [:], thumbnailPNG: nil)
            refresh()
            return project.id
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    func rename(_ id: UUID, to title: String) {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            var project = try ProjectArchive.loadProject(id: id)
            project.title = name
            project.modifiedAt = Date()
            try ProjectArchive.save(project, changedDrawings: [:], thumbnailPNG: nil)
            refresh()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func duplicate(_ id: UUID) {
        guard let summary = summaries.first(where: { $0.id == id }) else { return }
        do {
            _ = try ProjectArchive.duplicate(id: id, newTitle: "\(summary.title) Copy")
            refresh()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func delete(_ id: UUID) {
        do {
            try ProjectArchive.delete(id: id)
            refresh()
        } catch {
            lastError = error.localizedDescription
        }
    }
}
