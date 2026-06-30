import Testing
import Foundation
import NYCExplorerCore

/// Verification items 1 & 5 (data side): load the REAL bundled database produced by the
/// Phase 0 pipeline and exercise GRDB + the R*Tree snapping path + A* on real geometry.
///
/// These tests are skipped (they pass trivially) when the DB has not been built yet, so
/// the suite stays green on a fresh checkout before `tools/build_street_db.py` is run.
@Suite struct StreetDatabaseTests {

    static var databasePath: String {
        // .../Core/Tests/NYCExplorerCoreTests/StreetDatabaseTests.swift -> repo root.
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()    // NYCExplorerCoreTests
            .deletingLastPathComponent()    // Tests
            .deletingLastPathComponent()    // Core
            .deletingLastPathComponent()    // repo root
            .appendingPathComponent("Resources/manhattan_streets.sqlite")
            .path
    }

    static var databaseExists: Bool { FileManager.default.fileExists(atPath: databasePath) }

    @Test func loadsRealManhattanGraph() throws {
        // Skipped on a fresh checkout; run tools/build_street_db.py to populate Resources/.
        guard Self.databaseExists else { return }

        let store = try StreetDatabase.load(path: Self.databasePath)
        #expect(store.segments.count > 12_000)          // ~13k main-island block-segments
        #expect(store.streetDataVersion?.isEmpty == false)
        // Every segment carries decoded geometry and a positive geodesic length.
        let sample = store.segments.values.prefix(500)
        #expect(sample.allSatisfy { $0.geometry.count >= 2 && $0.lengthM > 0 })
    }

    @Test func snapsAndRoutesAcrossMidtown() throws {
        guard Self.databaseExists else { return }
        let store = try StreetDatabase.load(path: Self.databasePath)

        // Two real Manhattan points on the grid: Times Square -> Union Square.
        let timesSquare = Coordinate(lon: -73.9855, lat: 40.7580)
        let unionSquare = Coordinate(lon: -73.9911, lat: 40.7359)

        let a = try #require(store.nearestSegment(to: timesSquare), "Times Square should snap")
        let b = try #require(store.nearestSegment(to: unionSquare), "Union Square should snap")
        #expect(a.distanceMeters < 50)      // R2.2 acceptance
        #expect(b.distanceMeters < 50)

        let path = try store.route(from: a, to: b)
        #expect(!path.isEmpty)
        assertConnectedPath(path, in: store)

        // ~2.2 km straight-line; a street route should be in a sane 1.5–6 km band.
        let meters = path.reduce(0.0) { $0 + (store.segments[$1]?.lengthM ?? 0) }
        #expect(meters > 1_500 && meters < 6_000)
    }

    @Test func rejectsTapInTheHudsonRiver() throws {
        guard Self.databaseExists else { return }
        let store = try StreetDatabase.load(path: Self.databasePath)
        // Well out in the Hudson, far from any segment.
        #expect(store.nearestSegment(to: Coordinate(lon: -74.020, lat: 40.760)) == nil)
    }
}
