import Foundation
import SwiftData
import Observation
import NYCExplorerCore
import NYCExplorerMapKit

/// The app's root model: it loads the bundled street graph off the main thread (brief
/// loading state, per Phase 1), holds the derived CoverageModel, and funnels every route
/// mutation through the net-contribution diff so coverage and the SwiftData store stay in
/// lockstep. SwiftData is the source of truth for routes; coverage is rebuilt from them.
@MainActor
@Observable
final class AppModel {
    enum LoadState: Equatable {
        case loading
        case ready
        case failed(String)
    }

    private(set) var loadState: LoadState = .loading
    private(set) var store: StreetGraphStore?
    private(set) var coverage = CoverageModel()
    private(set) var stations: [SubwayStation] = []

    /// Load the bundled SQLite into the in-memory graph, off the main thread.
    func loadGraphIfNeeded() {
        guard case .loading = loadState, store == nil else { return }
        guard let url = Bundle.main.url(forResource: "manhattan_streets", withExtension: "sqlite") else {
            loadState = .failed("Bundled street database 'manhattan_streets.sqlite' is missing.")
            return
        }
        Task {
            do {
                let loaded = try await Task.detached(priority: .userInitiated) {
                    try StreetDatabase.load(path: url.path)
                }.value
                self.store = loaded
                if let stationsURL = Bundle.main.url(forResource: "subway_stations", withExtension: "json") {
                    self.stations = SubwayStations.load(from: stationsURL)
                }
                self.loadState = .ready
            } catch {
                self.loadState = .failed(error.localizedDescription)
            }
        }
    }

    /// Rebuild coverage from scratch out of all persisted routes (called once on launch).
    func rebuildCoverage(from routes: [PersistentRoute]) {
        var rebuilt = CoverageModel()
        for route in routes { rebuilt.save(route.contribution) }
        coverage = rebuilt
    }

    // MARK: - Route CRUD (each keeps coverage in sync via a diff, R2.4)

    func createRoute(from editor: RouteEditorModel, day: CalendarDay, in context: ModelContext) {
        let route = PersistentRoute(
            day: day,
            waypoints: editor.waypoints.map(PersistedWaypoint.init),
            routedSegmentIDs: editor.routedSegmentIDs,
            addedSegmentIDs: Array(editor.addedSegmentIDs),
            removedSegmentIDs: Array(editor.removedSegmentIDs),
            streetDataVersion: store?.streetDataVersion)
        context.insert(route)
        coverage.save(route.contribution)         // diff(empty, new)
    }

    func updateRoute(_ route: PersistentRoute, from editor: RouteEditorModel, in context: ModelContext) {
        let old = route.contribution
        route.waypoints = editor.waypoints.map(PersistedWaypoint.init)
        route.routedSegmentIDs = editor.routedSegmentIDs
        route.addedSegmentIDs = Array(editor.addedSegmentIDs)
        route.removedSegmentIDs = Array(editor.removedSegmentIDs)
        coverage.edit(from: old, to: route.contribution)   // diff(old, new)
    }

    func deleteRoute(_ route: PersistentRoute, in context: ModelContext) {
        coverage.delete(route.contribution)        // diff(old, empty)
        context.delete(route)
    }
}
