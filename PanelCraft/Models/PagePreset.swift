import CoreGraphics
import Foundation

/// Print trim-size presets. All page geometry inside PanelCraft is expressed in
/// PostScript points (72 pt = 1 inch); exports scale that up to the chosen DPI.
enum PagePreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case usComic
    case mangaB5
    case a4
    case usLetter

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .usComic: "Standard US Comic"
        case .mangaB5: "Manga (B5)"
        case .a4: "A4"
        case .usLetter: "US Letter"
        }
    }

    var dimensionsLabel: String {
        switch self {
        case .usComic: "6.625 × 10.25 in"
        case .mangaB5: "182 × 257 mm"
        case .a4: "210 × 297 mm"
        case .usLetter: "8.5 × 11 in"
        }
    }

    var sizeInInches: CGSize {
        switch self {
        case .usComic: CGSize(width: 6.625, height: 10.25)
        case .mangaB5: CGSize(width: 182 / 25.4, height: 257 / 25.4)
        case .a4: CGSize(width: 210 / 25.4, height: 297 / 25.4)
        case .usLetter: CGSize(width: 8.5, height: 11)
        }
    }

    /// Page size in points (72 per inch).
    var pointSize: CGSize {
        CGSize(width: (sizeInInches.width * 72).rounded(), height: (sizeInInches.height * 72).rounded())
    }

    /// Default live-area margin in points (~0.4").
    var defaultMargin: CGFloat { 28 }

    /// Pixel dimensions at a given DPI.
    func pixelSize(dpi: CGFloat) -> CGSize {
        CGSize(width: (sizeInInches.width * dpi).rounded(), height: (sizeInInches.height * dpi).rounded())
    }
}
