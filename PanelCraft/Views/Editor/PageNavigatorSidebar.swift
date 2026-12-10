import SwiftUI

/// Collapsible page thumbnail strip: select, add, duplicate, delete, reorder.
struct PageNavigatorSidebar: View {
    let session: EditorSession
    @State private var editMode: EditMode = .inactive
    @State private var pendingDelete: UUID?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Pages").font(.headline)
                Spacer()
                Button(editMode.isEditing ? "Done" : "Reorder") {
                    withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                }
                .font(.subheadline)
                Menu {
                    ForEach(LayoutTemplate.allCases) { template in
                        Button(template.displayName, systemImage: template.systemImage) {
                            session.addPage(template: template, after: session.selectedPageID)
                        }
                    }
                    if !session.project.hasCover {
                        Divider()
                        Button("Add Cover Page", systemImage: "book.closed") { session.addCover() }
                    }
                } label: {
                    Image(systemName: "plus.circle.fill").font(.title3)
                }
                .accessibilityLabel("Add Page")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            List {
                ForEach(Array(session.project.pages.enumerated()), id: \.element.id) { index, page in
                    PageThumbnailRow(session: session, page: page, label: session.project.label(for: page),
                                     isSelected: page.id == session.selectedPageID)
                        .contentShape(Rectangle())
                        .onTapGesture { session.selectPage(page.id) }
                        .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .contextMenu {
                            Button("Duplicate Page", systemImage: "plus.square.on.square") {
                                session.duplicatePage(page.id)
                            }
                            Menu("Insert Page After", systemImage: "doc.badge.plus") {
                                ForEach(LayoutTemplate.allCases) { template in
                                    Button(template.displayName) { session.addPage(template: template, after: page.id) }
                                }
                            }
                            Divider()
                            Button("Delete Page", systemImage: "trash", role: .destructive) {
                                pendingDelete = page.id
                            }
                            .disabled(session.project.pages.count < 2)
                        }
                }
                .onMove { session.movePages(from: $0, to: $1) }
            }
            .listStyle(.plain)
            .environment(\.editMode, $editMode)
        }
        .background(Color(uiColor: .secondarySystemBackground))
        .confirmationDialog("Delete this page and all of its artwork?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete Page", role: .destructive) {
                if let id = pendingDelete { session.deletePage(id) }
                pendingDelete = nil
            }
        }
    }
}

private struct PageThumbnailRow: View {
    let session: EditorSession
    let page: ComicPage
    /// Page number, or "Cover".
    let label: String
    let isSelected: Bool
    @State private var image: UIImage?

    private struct RenderKey: Hashable {
        let page: ComicPage
        let revision: Int
        let gutter: CGFloat
        let border: CGFloat
        let margin: CGFloat
    }

    var body: some View {
        let size = session.project.pageSize
        VStack(spacing: 4) {
            ZStack {
                Color.white
                if let image {
                    Image(uiImage: image).resizable().interpolation(.medium)
                }
            }
            .aspectRatio(size.width / size.height, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(isSelected ? Color.accentColor : Color.black.opacity(0.15), lineWidth: isSelected ? 3 : 1)
            )
            .shadow(color: .black.opacity(0.12), radius: 2, y: 1)

            Text(label)
                .font(.caption.monospacedDigit())
                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
        }
        .task(id: RenderKey(page: page, revision: session.revision(of: page.id),
                            gutter: session.project.gutterWidth, border: session.project.borderWidth,
                            margin: session.project.margin)) {
            // Debounce: rapid edits cancel this task before it renders.
            if image != nil { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            image = ComicRenderer.thumbnail(page: page, project: session.project,
                                            drawings: session.drawings, maxDimension: 320)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label == "Cover" ? "Cover" : "Page \(label)")
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}
