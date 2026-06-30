import Foundation
import Observation
import NYCExplorerCore

/// The native-macOS app's data layer — the no-SwiftData replacement. It loads the bundled
/// street graph and the user's saved routes (JSON), keeps the derived CoverageModel in sync
/// through net-contribution diffs (R2.4), and persists on every change so routes survive
/// quit/relaunch.
@MainActor
@Observable
final class RouteStore {
    enum LoadState: Equatable {
        case loading
        case ready
        case failed(String)
    }

    private(set) var loadState: LoadState = .loading
    private(set) var graph: StreetGraphStore?
    private(set) var routes: [SavedRoute] = []
    private(set) var coverage = CoverageModel()
    private(set) var stations: [SubwayStation] = []

    private let fileURL: URL

    init(fileURL: URL = RouteFile.defaultURL()) {
        self.fileURL = fileURL
    }

    var streetDataVersion: String? { graph?.streetDataVersion }
    var coveredCount: Int { coverage.coveredCount }

    func load() {
        guard case .loading = loadState else { return }
        guard let path = Self.locateDatabase() else {
            loadState = .failed("Couldn’t find manhattan_streets.sqlite (set NYC_DB_PATH or bundle it).")
            return
        }
        Task {
            do {
                let loaded = try await Task.detached(priority: .userInitiated) {
                    try StreetDatabase.load(path: path)
                }.value
                self.graph = loaded
                self.routes = RouteFile.load(from: self.fileURL)
                if let stationsURL = Self.locateStations() {
                    self.stations = SubwayStations.load(from: stationsURL)
                }
                self.rebuildCoverage()
                self.loadState = .ready
            } catch {
                self.loadState = .failed(error.localizedDescription)
            }
        }
    }

    func rebuildCoverage() {
        var rebuilt = CoverageModel()
        for route in routes { rebuilt.save(route.contribution) }
        coverage = rebuilt
    }

    /// Coverage from every route EXCEPT one — so the route being edited shows up as a live
    /// "proposed" overlay rather than already-covered.
    func coveredExcluding(_ id: UUID?) -> Set<SegmentID> {
        guard let id else { return coverage.coveredSegmentIDs }
        var partial = CoverageModel()
        for route in routes where route.id != id { partial.save(route.contribution) }
        return partial.coveredSegmentIDs
    }

    func route(_ id: UUID?) -> SavedRoute? {
        guard let id else { return nil }
        return routes.first { $0.id == id }
    }

    // MARK: - Mutations (each diffs coverage and persists)

    func add(_ route: SavedRoute) {
        routes.insert(route, at: 0)
        coverage.save(route.contribution)
        persist()
    }

    func update(_ route: SavedRoute) {
        guard let index = routes.firstIndex(where: { $0.id == route.id }) else { return }
        let old = routes[index].contribution
        routes[index] = route
        coverage.edit(from: old, to: route.contribution)
        persist()
    }

    func delete(_ route: SavedRoute) {
        guard let index = routes.firstIndex(where: { $0.id == route.id }) else { return }
        coverage.delete(routes[index].contribution)
        routes.remove(at: index)
        persist()
    }

    func delete(ids: Set<UUID>) {
        for id in ids { if let route = route(id) { delete(route) } }
    }

    private func persist() {
        do { try RouteFile.save(routes, to: fileURL) }
        catch { NSLog("NYCExplorer: failed to save routes: \(error)") }
    }

    static func locateDatabase() -> String? {
        let fm = FileManager.default
        if let path = ProcessInfo.processInfo.environment["NYC_DB_PATH"], fm.fileExists(atPath: path) {
            return path
        }
        if let url = Bundle.main.url(forResource: "manhattan_streets", withExtension: "sqlite") {
            return url.path
        }
        return nil
    }

    static func locateStations() -> URL? {
        let fm = FileManager.default
        if let path = ProcessInfo.processInfo.environment["NYC_STATIONS_PATH"], fm.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return Bundle.main.url(forResource: "subway_stations", withExtension: "json")
    }
}
