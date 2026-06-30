import SwiftUI

// Native-macOS NYCExplorer, built from the tested NYCExplorerCore engine + the
// NYCExplorerMapKit UI layer, with plain-JSON persistence instead of SwiftData so the whole
// app — saved routes, history, editing, and origin/destination search — runs without Xcode.
// (Xcode is only needed to additionally build/run on iPhone.)

@main
struct NYCExplorerApp: App {
    @State private var store = RouteStore()

    var body: some Scene {
        WindowGroup("NYCExplorer") {
            ContentView(store: store)
                .frame(minWidth: 1040, minHeight: 720)
                .task { store.load() }
        }
        .defaultSize(width: 1180, height: 820)
    }
}

struct ContentView: View {
    let store: RouteStore

    var body: some View {
        switch store.loadState {
        case .loading:
            VStack(spacing: 14) {
                ProgressView().controlSize(.large)
                Text("Loading Manhattan streets…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .failed(let message):
            ContentUnavailableView("Couldn’t load streets", systemImage: "map", description: Text(message))

        case .ready:
            if store.graph != nil {
                MainView(store: store)
            } else {
                ContentUnavailableView("Street graph unavailable", systemImage: "map")
            }
        }
    }
}
