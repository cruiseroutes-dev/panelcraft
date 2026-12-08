import Foundation
import PencilKit

/// Holds every panel-layer `PKDrawing` of an open project, keyed by layer id.
///
/// Deliberately *not* observable: PencilKit canvases own the live drawing and
/// push changes here, so stroke updates never trigger SwiftUI re-renders.
@MainActor
final class DrawingStore {
    private(set) var drawings: [UUID: PKDrawing]
    private var dirty: Set<UUID> = []

    init(drawings: [UUID: PKDrawing] = [:]) {
        self.drawings = drawings
    }

    func drawing(for layerID: UUID) -> PKDrawing {
        drawings[layerID] ?? PKDrawing()
    }

    func set(_ drawing: PKDrawing, for layerID: UUID) {
        drawings[layerID] = drawing
        dirty.insert(layerID)
    }

    func remove(_ layerID: UUID) {
        drawings[layerID] = nil
        dirty.insert(layerID)
    }

    /// Returns drawings changed since the last call (empty drawings mean "delete").
    func takeDirty() -> [UUID: PKDrawing] {
        defer { dirty.removeAll() }
        return Dictionary(uniqueKeysWithValues: dirty.map { ($0, drawings[$0] ?? PKDrawing()) })
    }

    var hasUnsavedChanges: Bool { !dirty.isEmpty }
}
