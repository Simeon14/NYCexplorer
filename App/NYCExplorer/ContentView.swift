import SwiftUI
import SwiftData
import NYCExplorerCore

/// Root view: shows the loading / failure / ready states, and seeds coverage from the
/// persisted routes exactly once when the graph finishes loading.
struct ContentView: View {
    @Environment(AppModel.self) private var appModel
    @Query(sort: \PersistentRoute.createdAt, order: .reverse) private var routes: [PersistentRoute]
    @State private var seededCoverage = false

    var body: some View {
        Group {
            switch appModel.loadState {
            case .loading:
                LoadingView()
            case .failed(let message):
                FailureView(message: message)
            case .ready:
                if let store = appModel.store {
                    MapScreen(store: store)
                } else {
                    FailureView(message: "Street graph unavailable.")
                }
            }
        }
        .task { appModel.loadGraphIfNeeded() }
        .onChange(of: appModel.loadState) { _, state in
            if state == .ready, !seededCoverage {
                appModel.rebuildCoverage(from: routes)
                seededCoverage = true
            }
        }
    }
}

private struct LoadingView: View {
    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
            Text("Loading Manhattan streets…")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }
}

private struct FailureView: View {
    let message: String
    var body: some View {
        ContentUnavailableView {
            Label("Couldn’t load streets", systemImage: "map.fill")
        } description: {
            Text(message)
        }
    }
}
