import Testing
import Foundation
import NYCExplorerCore

/// The JSON persistence layer that replaces SwiftData for the no-Xcode macOS build:
/// routes round-trip through Codable and through a file, and coverage rebuilds from them.
@Suite struct SavedRouteTests {

    private func sampleRoute() -> SavedRoute {
        SavedRoute(
            day: CalendarDay(year: 2026, month: 6, day: 28),
            waypoints: [
                SavedWaypoint(lon: -73.985, lat: 40.758, segmentID: 11, fraction: 0.5),
                SavedWaypoint(lon: -73.991, lat: 40.736, segmentID: 33, fraction: 0.25),
            ],
            routedSegmentIDs: [11, 22, 33],
            addedSegmentIDs: [99],
            removedSegmentIDs: [22],
            streetDataVersion: "LION/test")
    }

    @Test func codableRoundTrip() throws {
        let route = sampleRoute()
        let data = try JSONEncoder().encode(route)
        #expect(try JSONDecoder().decode(SavedRoute.self, from: data) == route)
    }

    @Test func contributionAppliesOverrides() {
        // routed 11,22,33 with 22 removed and 99 added -> {11, 33, 99}.
        #expect(sampleRoute().contribution.netSegmentIDs == [11, 33, 99])
    }

    @Test func fileSaveLoadRoundTrip() throws {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("nyc-\(UUID().uuidString)")
            .appendingPathComponent("routes.json")
        let routes = [sampleRoute(), sampleRoute()]
        try RouteFile.save(routes, to: url)
        #expect(RouteFile.load(from: url) == routes)
    }

    @Test func loadingMissingFileReturnsEmpty() {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("does-not-exist-\(UUID().uuidString).json")
        #expect(RouteFile.load(from: url).isEmpty)
    }

    @Test func coverageRebuildsFromSavedRoutes() {
        // Two routes; deleting one keeps the shared block covered (R2.4), driven off SavedRoutes.
        let a = SavedRoute(day: .init(year: 2026, month: 1, day: 1),
                           waypoints: [], routedSegmentIDs: [1, 2, 3])
        let b = SavedRoute(day: .init(year: 2026, month: 1, day: 2),
                           waypoints: [], routedSegmentIDs: [3, 4, 5])
        var coverage = CoverageModel()
        for route in [a, b] { coverage.save(route.contribution) }
        #expect(coverage.coveredSegmentIDs == [1, 2, 3, 4, 5])

        coverage.delete(a.contribution)
        #expect(!coverage.isCovered(1))
        #expect(coverage.isCovered(3))      // shared, still covered by b
    }
}
