import CoreGraphics
import Foundation

// MARK: - Layers

/// Per-panel drawing layers, listed bottom → top.
enum LayerKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case sketch
    case color
    case ink

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .sketch: "Sketch"
        case .color: "Color"
        case .ink: "Ink"
        }
    }

    var systemImage: String {
        switch self {
        case .sketch: "pencil.and.scribble"
        case .color: "paintpalette"
        case .ink: "pencil.tip"
        }
    }

    var defaultOpacity: Double { self == .sketch ? 0.45 : 1.0 }

    /// Stacking order (higher draws on top).
    var zOrder: Int { LayerKind.allCases.firstIndex(of: self) ?? 0 }
}

struct PanelLayer: Codable, Hashable, Identifiable, Sendable {
    var id: UUID = UUID()
    var kind: LayerKind
    var isVisible: Bool = true
    var opacity: Double

    init(kind: LayerKind) {
        self.kind = kind
        self.opacity = kind.defaultOpacity
    }
}

// MARK: - Panels

/// One side of a panel's border.
enum PanelEdge: String, Codable, CaseIterable, Identifiable, Sendable {
    case top, left, bottom, right

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .top: "Top"
        case .left: "Left"
        case .bottom: "Bottom"
        case .right: "Right"
        }
    }
}

/// An sRGB colour that can be saved in the project file.
struct RGBAColor: Codable, Hashable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    var cgColor: CGColor {
        CGColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }
}

/// A paint-bucket fill: a solid vector shape (filled with the even-odd rule,
/// so holes such as eyes inside a face stay unfilled), in page coordinates.
/// Fills belong to the panel's Color layer and are drawn underneath all of
/// the panel's PencilKit layers.
struct PanelFill: Codable, Hashable, Identifiable, Sendable {
    var id: UUID = UUID()
    var color: RGBAColor
    /// Closed outlines (first point not repeated at the end).
    var rings: [[CGPoint]]

    var path: CGPath {
        let path = CGMutablePath()
        for ring in rings where ring.count >= 3 {
            path.addLines(between: ring)
            path.closeSubpath()
        }
        return path
    }
}

struct ComicPanel: Codable, Hashable, Identifiable, Sendable {
    var id: UUID = UUID()
    var layers: [PanelLayer] = LayerKind.allCases.map(PanelLayer.init(kind:))
    /// Border lines the artist removed from this panel (e.g. for an open, borderless edge).
    var hiddenBorders: Set<PanelEdge> = []
    /// Paint-bucket fills, bottom to top.
    var fills: [PanelFill] = []

    func layer(_ kind: LayerKind) -> PanelLayer? { layers.first { $0.kind == kind } }

    var orderedLayers: [PanelLayer] { layers.sorted { $0.kind.zOrder < $1.kind.zOrder } }

    private enum CodingKeys: String, CodingKey { case id, layers, hiddenBorders, fills }
}

extension ComicPanel {
    /// Projects saved before per-edge borders existed have no `hiddenBorders` key.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        layers = try container.decode([PanelLayer].self, forKey: .layers)
        hiddenBorders = try container.decodeIfPresent(Set<PanelEdge>.self, forKey: .hiddenBorders) ?? []
        fills = try container.decodeIfPresent([PanelFill].self, forKey: .fills) ?? []
    }
}

// MARK: - Speech bubbles

enum BubbleKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case speech
    case thought
    case shout
    case caption

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .speech: "Speech"
        case .thought: "Thought"
        case .shout: "Shout"
        case .caption: "Caption"
        }
    }

    var systemImage: String {
        switch self {
        case .speech: "bubble.left"
        case .thought: "cloud"
        case .shout: "burst"
        case .caption: "text.below.photo"
        }
    }

    var supportsTail: Bool { self != .caption }
}

enum BubbleTextAlignment: String, Codable, CaseIterable, Identifiable, Sendable {
    case leading, center, trailing
    var id: String { rawValue }
    var systemImage: String {
        switch self {
        case .leading: "text.alignleft"
        case .center: "text.aligncenter"
        case .trailing: "text.alignright"
        }
    }
}

/// Comic-friendly fonts that ship with iPadOS.
enum ComicFont: String, CaseIterable, Identifiable, Sendable {
    case chalkboard = "ChalkboardSE-Bold"
    case markerFelt = "MarkerFelt-Wide"
    case noteworthy = "Noteworthy-Bold"
    case avenirCondensed = "AvenirNextCondensed-DemiBold"
    case americanTypewriter = "AmericanTypewriter-Semibold"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .chalkboard: "Chalkboard"
        case .markerFelt: "Marker Felt"
        case .noteworthy: "Noteworthy"
        case .avenirCondensed: "Avenir Condensed"
        case .americanTypewriter: "Typewriter"
        }
    }
}

struct SpeechBubble: Codable, Hashable, Identifiable, Sendable {
    var id: UUID = UUID()
    var kind: BubbleKind = .speech
    /// Body bounds in page coordinates.
    var frame: CGRect
    /// Where the tail points, in page coordinates. Independent of the body.
    var tailTip: CGPoint
    var showsTail: Bool = true
    var text: String = ""
    var fontName: String = ComicFont.chalkboard.rawValue
    var fontSize: CGFloat = 13
    var alignment: BubbleTextAlignment = .center
    var isUppercase: Bool = true

    var displayText: String { isUppercase ? text.uppercased() : text }

    static let minimumSize = CGSize(width: 48, height: 32)
}

// MARK: - Pages & project

struct ComicPage: Codable, Hashable, Identifiable, Sendable {
    var id: UUID = UUID()
    var layout: LayoutNode
    var panels: [ComicPanel]
    var bubbles: [SpeechBubble] = []
    /// A cover: its panels use the whole page (no margin), and it is listed
    /// as "Cover" instead of getting a page number.
    var isCover: Bool = false

    init(template: LayoutTemplate) {
        let made = template.make()
        layout = made.root
        panels = made.panelIDs.map { ComicPanel(id: $0) }
    }

    /// A blank cover: one borderless panel covering the entire page, to draw on edge to edge.
    static func cover() -> ComicPage {
        var page = ComicPage(template: .blank)
        page.isCover = true
        for index in page.panels.indices { page.panels[index].hiddenBorders = Set(PanelEdge.allCases) }
        return page
    }

    private enum CodingKeys: String, CodingKey { case id, layout, panels, bubbles, isCover }

    func panel(_ id: UUID?) -> ComicPanel? {
        guard let id else { return nil }
        return panels.first { $0.id == id }
    }

    /// Panels in reading order (as laid out by the tree).
    var orderedPanels: [ComicPanel] {
        let byID = Dictionary(uniqueKeysWithValues: panels.map { ($0.id, $0) })
        return layout.panelIDs.compactMap { byID[$0] }
    }

    var allLayerIDs: [UUID] { panels.flatMap { $0.layers.map(\.id) } }
}

extension ComicPage {
    /// Projects saved before covers existed have no `isCover` key.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        layout = try container.decode(LayoutNode.self, forKey: .layout)
        panels = try container.decode([ComicPanel].self, forKey: .panels)
        bubbles = try container.decodeIfPresent([SpeechBubble].self, forKey: .bubbles) ?? []
        isCover = try container.decodeIfPresent(Bool.self, forKey: .isCover) ?? false
    }
}

struct ComicProject: Codable, Hashable, Identifiable, Sendable {
    static let currentFormatVersion = 1

    var formatVersion: Int = ComicProject.currentFormatVersion
    var id: UUID = UUID()
    var title: String
    var preset: PagePreset
    var pageSize: CGSize
    /// Uniform white space between panels, in points.
    var gutterWidth: CGFloat = 16
    /// Black panel border stroke width, in points.
    var borderWidth: CGFloat = 2.5
    /// Distance from the trim edge to the outer panel edges, in points.
    var margin: CGFloat
    var createdAt: Date = Date()
    var modifiedAt: Date = Date()
    var pages: [ComicPage]

    /// `includesCover` puts a blank cover page in front of the `pageCount` pages.
    init(title: String, preset: PagePreset, firstPageTemplate: LayoutTemplate = .classicSix, pageCount: Int = 1,
         includesCover: Bool = false) {
        self.title = title
        self.preset = preset
        self.pageSize = preset.pointSize
        self.margin = preset.defaultMargin
        self.pages = (includesCover ? [ComicPage.cover()] : [])
            + (0..<max(1, pageCount)).map { _ in ComicPage(template: firstPageTemplate) }
    }

    var pageBounds: CGRect { CGRect(origin: .zero, size: pageSize) }
    var contentRect: CGRect { pageBounds.insetBy(dx: margin, dy: margin) }

    func layout(for page: ComicPage) -> PageLayout {
        PanelLayoutEngine.compute(root: page.layout, contentRect: page.isCover ? pageBounds : contentRect,
                                  gutter: gutterWidth)
    }

    var hasCover: Bool { pages.contains(where: \.isCover) }

    /// "Cover", or the page's number counting from the first non-cover page.
    func label(for page: ComicPage) -> String {
        if page.isCover { return "Cover" }
        let number = pages.prefix { $0.id != page.id }.filter { !$0.isCover }.count + 1
        return "\(number)"
    }

    var allLayerIDs: Set<UUID> { Set(pages.flatMap(\.allLayerIDs)) }
}
