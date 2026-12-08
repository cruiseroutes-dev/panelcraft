import SwiftUI

@main
struct PanelCraftApp: App {
    @State private var store: ProjectStore
    private let initialPath: [UUID]

    init() {
        var path: [UUID] = []
        #if DEBUG
        if DemoContent.isEnabled {
            let id = DemoContent.install()
            if DemoContent.opensEditor { path = [id] }
        }
        #endif
        initialPath = path
        _store = State(initialValue: ProjectStore())
    }

    var body: some Scene {
        WindowGroup {
            ProjectBrowserView(initialPath: initialPath)
                .environment(store)
        }
    }
}
