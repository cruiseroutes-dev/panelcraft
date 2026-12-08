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
| Zoom / pan | `Views/Canvas/ZoomableScrollView.swift`: the SwiftUI page is hosted in a `UIScrollView`. Pinch zooms and two-finger drag pans. PencilKit is re-rasterised at the new zoom so strokes stay sharp. |
| Export | `Export/ComicRenderer.swift`: PNG, JPEG (adjustable quality) and multi-page `PDFDocument`. Pencil art is rendered at 150, 300 or 600 DPI. Borders, bubbles and lettering stay vector in the PDF. Files go out through `UIActivityViewController`. |

## Using it

- **Draw mode**: tap a panel to make it active, then draw with Apple Pencil. The toolbar toggle switches between Pencil-only and finger drawing. Pick the Sketch, Color or Ink layer from the layer menu.
- **Panels mode**: drag any gutter to resize the panels next to it. Use the bottom bar to split or delete the selected panel, apply a layout template, and set gutter (6–36 pt), border and margin.
- **Bubbles mode**: tap empty space to place a bubble (Speech, Thought, Shout or Caption). Double-tap a bubble to edit its text. Drag the body to move it, a corner to resize it, and the orange dot to aim the tail.
- **Pages sidebar**: add pages from a template; duplicate, insert or delete from the context menu; tap **Reorder** to drag pages into a new order.
