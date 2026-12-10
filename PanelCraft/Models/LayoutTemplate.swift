import Foundation

/// Starting panel layouts. Every template is just a `LayoutNode` tree, so all
/// of their borders remain draggable afterwards.
enum LayoutTemplate: String, CaseIterable, Identifiable, Sendable {
    case blank
    case twoRow
    case threeRow
    case fourGrid
    case classicSix
    case nineGrid
    case splash
    case widescreen
    case dynamic
    case action

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .blank: "Blank (Single Panel)"
        case .twoRow: "2-Row"
        case .threeRow: "3-Row"
        case .fourGrid: "4-Panel Grid"
        case .classicSix: "Classic 6-Panel"
        case .nineGrid: "9-Panel Grid"
        case .splash: "Splash + Strip"
        case .widescreen: "Widescreen (4 Tiers)"
        case .dynamic: "Dynamic Tiers"
        case .action: "Action (Slanted)"
        }
    }

    var systemImage: String {
        switch self {
        case .blank: "rectangle.portrait"
        case .twoRow: "rectangle.split.1x2"
        case .threeRow: "rectangle.split.3x1"
        case .fourGrid: "rectangle.split.2x2"
        case .classicSix: "square.grid.2x2"
        case .nineGrid: "square.grid.3x3"
        case .splash: "rectangle.tophalf.inset.filled"
        case .widescreen: "line.3.horizontal"
        case .dynamic: "rectangle.3.group"
        case .action: "bolt"
        }
    }

    func make() -> (root: LayoutNode, panelIDs: [UUID]) {
        let root = build()
        return (root, root.panelIDs)
    }

    private func build() -> LayoutNode {
        func leaf() -> LayoutNode { .leaf(UUID()) }
        func row(_ n: Int, _ f: [Double]? = nil, slants: [Double] = []) -> LayoutNode {
            .split(.columns, (0..<n).map { _ in leaf() }, fractions: f, slants: slants)
        }

        switch self {
        case .blank:
            return leaf()
        case .twoRow:
            return .split(.rows, [leaf(), leaf()])
        case .threeRow:
            return .split(.rows, [leaf(), leaf(), leaf()])
        case .fourGrid:
            return .split(.rows, [row(2), row(2)])
        case .classicSix:
            return .split(.rows, [row(2), row(2), row(2)])
        case .nineGrid:
            return .split(.rows, [row(3), row(3), row(3)])
        case .splash:
            return .split(.rows, [leaf(), row(3)], fractions: [0.62, 0.38])
        case .widescreen:
            return .split(.rows, [leaf(), leaf(), leaf(), leaf()])
        case .dynamic:
            return .split(.rows, [row(2, [0.62, 0.38]), leaf(), row(3, [0.3, 0.3, 0.4])], fractions: [0.36, 0.28, 0.36])
        case .action:
            // Angled gutters for a fast, dynamic page; all of them stay adjustable.
            return .split(.rows, [row(2, [0.55, 0.45], slants: [40]), leaf(), row(3, slants: [-30, 30])],
                          fractions: [0.36, 0.28, 0.36], slants: [-36, 28])
        }
    }
}
