import SwiftUI
import UIKit

struct ExportSheet: View {
    let session: EditorSession
    @Environment(\.dismiss) private var dismiss

    @State private var format: ExportFormat = .png
    @State private var dpi: Double = 300
    @State private var jpegQuality: Double = 0.9
    @State private var shareItem: ShareItem?
    @State private var errorMessage: String?
    @State private var isExporting = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Format") {
                    Picker("Format", selection: $format) {
                        ForEach(ExportFormat.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }

                Section("Quality") {
                    Picker("Resolution", selection: $dpi) {
                        Text("150 DPI (Web)").tag(150.0)
                        Text("300 DPI (Print)").tag(300.0)
                        Text("600 DPI (Line Art)").tag(600.0)
                    }
                    if format == .jpeg {
                        VStack(alignment: .leading) {
                            Text("JPEG Quality: \(Int(jpegQuality * 100))%")
                            Slider(value: $jpegQuality, in: 0.4...1.0, step: 0.05)
                        }
                    }
                }

                Section {
                    LabeledContent("Trim size", value: session.project.preset.dimensionsLabel)
                    let px = session.project.preset.pixelSize(dpi: dpi)
                    LabeledContent("Pixels", value: "\(Int(px.width)) × \(Int(px.height))")
                    LabeledContent("Pages", value: format == .pdf ? "\(session.project.pages.count)" : "Page \(session.currentPageIndex + 1)")
                }

                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isExporting {
                        ProgressView()
                    } else {
                        Button("Export", action: runExport).bold()
                    }
                }
            }
            .sheet(item: $shareItem) { item in
                ActivityView(items: [item.url])
                    .ignoresSafeArea()
            }
        }
    }

    private func runExport() {
        isExporting = true
        errorMessage = nil
        session.saveNow()
        // Yield one frame so the spinner shows before the (main-thread) render.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(50))
            do {
                let url = try ExportService.export(session: session, format: format, dpi: dpi, jpegQuality: jpegQuality)
                shareItem = ShareItem(url: url)
            } catch {
                errorMessage = error.localizedDescription
            }
            isExporting = false
        }
    }
}

struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

/// Native `UIActivityViewController` share sheet.
struct ActivityView: UIViewControllerRepresentable {
    let items: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
