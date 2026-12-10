import SwiftUI
import UIKit

/// Floating controls for Panel Edit Mode.
struct PanelInspectorBar: View {
    let session: EditorSession
    @State private var pendingTemplate: LayoutTemplate?

    var body: some View {
        HStack(spacing: 14) {
            Menu {
                ForEach(LayoutTemplate.allCases) { template in
                    Button(template.displayName, systemImage: template.systemImage) { pendingTemplate = template }
                }
            } label: {
                Label("Layout", systemImage: "rectangle.3.group")
            }

            Divider().frame(height: 24)

            Button { session.splitActivePanel(axis: .columns) } label: {
                Label("Split Left/Right", systemImage: "rectangle.split.2x1")
            }
            .disabled(session.activePanelID == nil)
            Button { session.splitActivePanel(axis: .rows) } label: {
                Label("Split Top/Bottom", systemImage: "rectangle.split.1x2")
            }
            .disabled(session.activePanelID == nil)
            Button(role: .destructive) { session.deleteActivePanel() } label: {
                Label("Delete Panel", systemImage: "rectangle.badge.minus")
            }
            .disabled(!session.canDeleteActivePanel)

            borderLinesMenu

            Divider().frame(height: 24)

            sliderControl("Gutter", value: session.project.gutterWidth, range: 6...36, set: { session.setGutter($0) })
            sliderControl("Border", value: session.project.borderWidth, range: 0...8, set: { session.setBorderWidth($0) })
            sliderControl("Margin", value: session.project.margin, range: 8...72, set: { session.setMargin($0) })
        }
        .labelStyle(.iconOnly)
        .font(.title3)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
        .confirmationDialog(
            "Apply the \(pendingTemplate?.displayName ?? "") layout? Existing art is kept in reading order; extra panels are removed.",
            isPresented: Binding(get: { pendingTemplate != nil }, set: { if !$0 { pendingTemplate = nil } }),
            titleVisibility: .visible
        ) {
            Button("Apply Layout") {
                if let pendingTemplate { session.applyTemplate(pendingTemplate) }
                pendingTemplate = nil
            }
        }
    }

    /// Remove or restore single border lines of the selected panel.
    /// (The same toggles appear as buttons on the panel's edges.)
    private var borderLinesMenu: some View {
        Menu {
            if let id = session.activePanelID, let panel = session.activePanel {
                Section("Border lines of this panel") {
                    ForEach(PanelEdge.allCases) { edge in
                        Toggle(edge.displayName, isOn: Binding(
                            get: { !panel.hiddenBorders.contains(edge) },
                            set: { session.setBorder(edge, hidden: !$0, panelID: id) }
                        ))
                    }
                }
                Button("Show All Lines", systemImage: "square") { session.setAllBorders(hidden: false, panelID: id) }
                    .disabled(panel.hiddenBorders.isEmpty)
                Button("Remove All Lines", systemImage: "square.dashed") { session.setAllBorders(hidden: true, panelID: id) }
                    .disabled(panel.hiddenBorders.count == PanelEdge.allCases.count)
            }
        } label: {
            Label("Border Lines", systemImage: "square.dashed")
        }
        .disabled(session.activePanelID == nil)
    }

    private func sliderControl(_ title: String, value: CGFloat, range: ClosedRange<CGFloat>,
                               set: @escaping @MainActor (CGFloat) -> Void) -> some View {
        VStack(spacing: 0) {
            Text("\(title) \(Int(value.rounded())) pt").font(.caption2).foregroundStyle(.secondary)
            Slider(value: Binding(get: { value }, set: { set($0.rounded()) }), in: range)
                .frame(width: 96)
        }
    }
}

/// Floating controls for Bubbles mode: new-bubble type, then styling of the selection.
struct BubbleInspectorBar: View {
    let session: EditorSession

    var body: some View {
        HStack(spacing: 14) {
            Picker("New Bubble", selection: Binding(get: { session.newBubbleKind }, set: { session.newBubbleKind = $0 })) {
                ForEach(BubbleKind.allCases) { Label($0.displayName, systemImage: $0.systemImage).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 200)
            .labelStyle(.iconOnly)

            if let bubble = session.selectedBubble {
                Divider().frame(height: 24)
                selectionControls(bubble)
            } else {
                Text("Tap the page to place a bubble").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
    }

    @ViewBuilder
    private func selectionControls(_ bubble: SpeechBubble) -> some View {
        let id = bubble.id
        Menu {
            Picker("Type", selection: Binding(get: { bubble.kind }, set: { kind in
                session.updateBubble(id) { $0.kind = kind; if kind == .caption { $0.showsTail = false } }
            })) {
                ForEach(BubbleKind.allCases) { Label($0.displayName, systemImage: $0.systemImage).tag($0) }
            }
        } label: { Image(systemName: bubble.kind.systemImage) }

        Menu {
            Picker("Font", selection: Binding(get: { bubble.fontName }, set: { name in session.updateBubble(id) { $0.fontName = name } })) {
                ForEach(ComicFont.allCases) { font in
                    Text(font.displayName).font(.custom(font.rawValue, size: 17)).tag(font.rawValue)
                }
            }
        } label: { Image(systemName: "textformat") }

        Stepper(value: Binding(get: { bubble.fontSize }, set: { size in session.updateBubble(id) { $0.fontSize = size } }),
                in: 7...48, step: 1) {
            Text("\(Int(bubble.fontSize)) pt").font(.callout.monospacedDigit())
        }
        .fixedSize()

        Picker("Alignment", selection: Binding(get: { bubble.alignment }, set: { a in session.updateBubble(id) { $0.alignment = a } })) {
            ForEach(BubbleTextAlignment.allCases) { Image(systemName: $0.systemImage).tag($0) }
        }
        .pickerStyle(.segmented)
        .frame(width: 110)

        Toggle(isOn: Binding(get: { bubble.isUppercase }, set: { v in session.updateBubble(id) { $0.isUppercase = v } })) {
            Image(systemName: "textformat.size.larger")
        }
        .toggleStyle(.button)
        .help("All caps lettering")

        if bubble.kind.supportsTail {
            Toggle(isOn: Binding(get: { bubble.showsTail }, set: { v in session.updateBubble(id) { $0.showsTail = v } })) {
                Image(systemName: "arrow.down.left")
            }
            .toggleStyle(.button)
            .help("Show tail")
        }

        Button { session.editingBubbleID = id } label: { Image(systemName: "character.cursor.ibeam") }
            .help("Edit text")
        Button { session.bringBubbleToFront(id) } label: { Image(systemName: "square.3.layers.3d.top.filled") }
            .help("Bring to front")
        Button(role: .destructive) { session.deleteBubble(id) } label: { Image(systemName: "trash") }
    }
}

/// Floating controls for the fill tool (Draw mode).
struct FillInspectorBar: View {
    let session: EditorSession

    var body: some View {
        HStack(spacing: 14) {
            Text(session.isFilling ? "Filling…" : session.fillMode.hint)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize()

            Divider().frame(height: 24)

            Picker("Fill Mode", selection: Binding(get: { session.fillMode }, set: { session.fillMode = $0 })) {
                ForEach(FillMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .fixedSize()

            switch session.fillMode {
            case .smart:
                colorPicker
                Picker("Gaps", selection: Binding(get: { session.fillGap }, set: { session.fillGap = $0 })) {
                    ForEach(FillGap.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)
                .fixedSize()
                .help("Jump over small breaks in your line art so the colour doesn’t leak out.")
            case .wholePanel:
                colorPicker
            case .remove:
                Button("Remove All in Panel", systemImage: "trash", role: .destructive) {
                    session.clearFillsOfActivePanel()
                }
                .disabled(session.activePanel?.fills.isEmpty ?? true)
            }

            Button("Done") { session.isFillMode = false }
                .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
    }

    private var colorPicker: some View {
        ColorPicker("Fill Colour", selection: Binding(
            get: { Color(uiColor: session.fillColor) },
            set: { session.fillColor = UIColor($0) }
        ))
        .labelsHidden()
    }
}
