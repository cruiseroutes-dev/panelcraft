# PanelCraft

A native iPadOS comic creation app built with SwiftUI, PencilKit, PDFKit and CoreGraphics.
Swift 6, iPadOS 18 or later.

## Build

The Xcode project is generated from `project.yml`:

```sh
brew install xcodegen && xcodegen generate
open PanelCraft.xcodeproj   # pick an iPad simulator, Run
```

CI (`.github/workflows/build.yml`) builds on every push. It also launches the app in an iPad
simulator in demo mode (`App/DemoContent.swift`, debug builds only), takes screenshots, and
collects sample PNG/JPEG/PDF exports. Download them from the run's **panelcraft-results**
artifact.

Paths in the table below are relative to `PanelCraft/`.

## Architecture

| Area | Files |
|---|---|
| Models (`Codable`) | `Models/ComicModels.swift` (`ComicProject`, `ComicPage`, `ComicPanel`, `PanelLayer`, `SpeechBubble`), `PagePreset.swift`, `LayoutTemplate.swift` |
| Panel geometry engine | `Models/LayoutNode.swift`: a guillotine split tree. Panel rects are derived from it, so dragging a shared gutter changes two neighbouring fractions and the gutter stays exactly `gutterWidth` wide. |
| Bubble geometry | `Geometry/BubbleGeometry.swift`: CoreGraphics paths. Body and tail are merged with `CGPath.union`, so you get one continuous outline. The editor and every exporter share these paths. |
| Persistence | `Persistence/ProjectArchive.swift`: `Documents/Comics/<id>.panelcraft/{project.json, thumbnail.png, Drawings/<layer>.pkdrawing}`. Autosaves 1.5 s after edits and when the app goes to the background. |
| Editor state | `Editor/EditorSession.swift` (`@Observable`). All mutations go through it. |
| PencilKit | `Views/Canvas/PanelCanvasView.swift`: one page-sized `PKCanvasView` per layer (Sketch / Color / Ink). Each is offset inside a container clipped to its panel, so strokes are stored in page coordinates and can't show up in gutters. Only the active panel's active layer accepts input. A shared `PKToolPicker` follows the active canvas. |
| Zoom / pan | `Views/Canvas/ZoomableScrollView.swift`: the SwiftUI page is hosted in a `UIScrollView` (up to 16× zoom). Pinch zooms and two-finger drag pans. Each change is published to `Editor/CanvasViewport.swift`. PencilKit canvases then cover only the visible part of their panel and use PencilKit's own zoom, under a `1/zoom` transform, so strokes render at native screen resolution, including while you draw. Borders, bubbles and lettering are drawn the same way by `Views/Canvas/PageVectorView.swift`, which uses the exporters' CoreGraphics code. |
| Panel borders | `Geometry/PanelBorderGeometry.swift`: one filled strip per panel edge. `ComicPanel.hiddenBorders` lists the edges whose line was removed. |
| Export | `Export/ComicRenderer.swift`: PNG, JPEG (adjustable quality) and multi-page `PDFDocument`. Pencil art is rendered at 150, 300 or 600 DPI. Borders, bubbles and lettering stay vector in the PDF. Files go out through `UIActivityViewController`. |

## Using it

- **Draw mode**: tap a panel to make it active, then draw with Apple Pencil. The toolbar toggle switches between Pencil-only and finger drawing. Pick the Sketch, Color or Ink layer from the layer menu.
- **Fill tool**: in Draw mode, turn on **Fill** (drop icon) in the toolbar. In the bar at the bottom, pick a mode and a colour, then tap the active panel. **Smart** fills the area you tap, inside your lines: the Ink layer's lines, or the Sketch layer's if the panel has no ink yet, plus the panel edges. **Gaps** sets how big a break in your lines it jumps over without leaking. **Whole Panel** fills the entire panel and ignores the lines. **Remove** deletes the fill you tap, or all fills in the panel. Fills are solid vector shapes, sharp at any zoom and in exports. They belong to the panel's Color layer: they follow its visibility and opacity, and clearing the Color layer removes them. They sit under all drawing layers and run slightly under the lines, so no white edge is left. The tool picker's undo and redo buttons work for fills. Code: `Geometry/SmartFill.swift`, `EditorSession.fill(at:)`.
- **Dark Mode**: the page is always white paper, on screen and in exports. The tool picker always uses its light appearance, so its colours are true: black is black, even when the iPad is in Dark Mode.
- **Panels mode**: drag any gutter to resize the panels next to it. Use the bottom bar to split or delete the selected panel, apply a layout template, and set gutter (6–36 pt), border and margin.
- **Slanted gutters**: in Panels mode, each gutter has an orange **tilt handle** near its top or left end. Drag it to angle the gutter. The panels on both sides become slanted shapes, and the gutter keeps the same width. Double-tap the handle to straighten the gutter again. The blue handle in the middle still moves the gutter. Drawing, fills, borders, bubbles and exports all follow the slanted shapes. The **Action (Slanted)** layout template starts with angled gutters. Code: `Geometry/PanelShape.swift`, `PanelLayoutEngine` in `Models/LayoutNode.swift`.
- **Removing single border lines**: in Panels mode, the selected panel shows a red **–** button just inside each edge. Tap it to remove that one line. Removed lines show as a faint dashed guide (in Panels mode only, never in exports), and the button turns into a blue **+** that brings the line back. The **Border Lines** menu in the bottom bar has the same toggles plus Show All / Remove All.
- **Bubbles mode**: tap empty space to place a bubble (Speech, Thought, Shout or Caption). Double-tap a bubble to edit its text. Drag the body to move it, a corner to resize it, and the orange dot to aim the tail.
- **Cover page**: when creating a comic, turn on **Add a Cover Page** to get a completely blank page in front: one edge-to-edge panel with no border lines or margins. It is listed as **Cover**, and the pages after it are numbered from 1. To add a cover to an existing comic, use **Add Cover Page** in the sidebar's **+** menu.
- **Pages sidebar**: add pages from a template; duplicate, insert or delete from the context menu; tap **Reorder** to drag pages into a new order.

## License

MIT. See [LICENSE](LICENSE).
