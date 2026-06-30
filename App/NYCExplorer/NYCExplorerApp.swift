import SwiftUI
import SwiftData

@main
struct NYCExplorerApp: App {
    @State private var appModel = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(appModel)
        }
        .modelContainer(for: PersistentRoute.self)
        #if os(macOS)
        .windowToolbarStyle(.unified)
        #endif
    }
}
