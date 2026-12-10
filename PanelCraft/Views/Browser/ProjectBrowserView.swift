import SwiftUI

/// Home screen: grid of comics with create / open / rename / duplicate / delete.
struct ProjectBrowserView: View {
    @Environment(ProjectStore.self) private var store
    @State private var path: [UUID]
    @State private var showsNewProject = false
    @State private var renaming: ProjectSummary?
    @State private var renameText = ""
    @State private var deleting: ProjectSummary?

    private let columns = [GridItem(.adaptive(minimum: 180, maximum: 240), spacing: 28)]

    init(initialPath: [UUID] = []) {
        _path = State(initialValue: initialPath)
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if store.summaries.isEmpty {
                    ContentUnavailableView {
                        Label("No Comics Yet", systemImage: "book.pages")
                    } description: {
                        Text("Create a comic to start laying out panels and drawing with Apple Pencil.")
                    } actions: {
                        Button("New Comic") { showsNewProject = true }.buttonStyle(.borderedProminent)
                    }
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 32) {
                            ForEach(store.summaries) { summary in
                                Button { path.append(summary.id) } label: {
                                    ProjectCard(summary: summary)
                                }
                                .buttonStyle(.plain)
                                .contextMenu { menuItems(for: summary) }
                            }
                        }
                        .padding(32)
                    }
                }
            }
            .navigationTitle("PanelCraft")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showsNewProject = true } label: { Label("New Comic", systemImage: "plus") }
                }
            }
            .navigationDestination(for: UUID.self) { id in
                EditorContainerView(projectID: id)
            }
            .sheet(isPresented: $showsNewProject) {
                NewProjectSheet { id in path.append(id) }
            }
            .alert("Rename Comic", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Title", text: $renameText)
                Button("Cancel", role: .cancel) { renaming = nil }
                Button("Rename") {
                    if let renaming { store.rename(renaming.id, to: renameText) }
                    renaming = nil
                }
            }
            .confirmationDialog("Delete “\(deleting?.title ?? "")”? This can’t be undone.",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible) {
                Button("Delete Comic", role: .destructive) {
                    if let deleting { store.delete(deleting.id) }
                    deleting = nil
                }
            }
            .onAppear { store.refresh() }
        }
    }

    @ViewBuilder
    private func menuItems(for summary: ProjectSummary) -> some View {
        Button("Open", systemImage: "book") { path.append(summary.id) }
        Button("Rename", systemImage: "pencil") {
            renameText = summary.title
            renaming = summary
        }
        Button("Duplicate", systemImage: "plus.square.on.square") { store.duplicate(summary.id) }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { deleting = summary }
    }
}

private struct ProjectCard: View {
    let summary: ProjectSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let size = summary.preset.pointSize
            ZStack {
                Color.white
                if let image = UIImage(contentsOfFile: summary.thumbnailURL.path) {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    Image(systemName: "book.pages").font(.largeTitle).foregroundStyle(.tertiary)
                }
            }
            .aspectRatio(size.width / size.height, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
            .id(summary.modifiedAt) // reload thumbnail after edits

            Text(summary.title).font(.headline).lineLimit(1)
            Text("\(summary.pageCount) page\(summary.pageCount == 1 ? "" : "s") · \(summary.preset.displayName)")
                .font(.caption).foregroundStyle(.secondary)
            Text(summary.modifiedAt, format: .relative(presentation: .named))
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }
}

struct NewProjectSheet: View {
    @Environment(ProjectStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let onCreate: (UUID) -> Void

    @State private var title = ""
    @State private var preset: PagePreset = .usComic
    @State private var template: LayoutTemplate = .classicSix
    @State private var pageCount = 1
    @State private var includesCover = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Title") {
                    TextField("Untitled Comic", text: $title)
                }
                Section("Page Size (300 DPI export)") {
                    Picker("Preset", selection: $preset) {
                        ForEach(PagePreset.allCases) { preset in
                            VStack(alignment: .leading) {
                                Text(preset.displayName)
                                Text(preset.dimensionsLabel).font(.caption).foregroundStyle(.secondary)
                            }
                            .tag(preset)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section {
                    Toggle("Add a Cover Page", isOn: $includesCover)
                } footer: {
                    Text("Optional. Adds a completely blank page at the front, with no panels, borders or margins, to draw your cover on.")
                }
                Section("Starting Layout") {
                    Picker("Template", selection: $template) {
                        ForEach(LayoutTemplate.allCases) { Label($0.displayName, systemImage: $0.systemImage).tag($0) }
                    }
                    Stepper(includesCover ? "Pages: \(pageCount) + cover" : "Pages: \(pageCount)",
                            value: $pageCount, in: 1...64)
                }
            }
            .navigationTitle("New Comic")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        if let id = store.create(title: title, preset: preset, template: template, pageCount: pageCount,
                                                  includesCover: includesCover) {
                            dismiss()
                            onCreate(id)
                        }
                    }
                    .bold()
                }
            }
        }
    }
}
