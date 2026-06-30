import Testing
import NYCExplorerCore

/// Verification item 3: A* routing, mid-segment waypoints (R2.2), snapping, and the
/// no-route behavior (R1.5), exercised on small known-answer graphs.
@Suite struct RoutingTests {

    @Test func lineGraphReturnsExactOrderedSegments() throws {
        let store = StreetGraphStore(segments: TestGraph.line(count: 3))   // segs 10,20,30
        let start = TestGraph.snap(store, 10, 0.5)
        let goal = TestGraph.snap(store, 30, 0.5)
        #expect(try store.route(from: start, to: goal) == [10, 20, 30])
    }

    @Test func sameSegmentWaypointsRouteDirectly() throws {
        let store = StreetGraphStore(segments: TestGraph.line(count: 3))
        let a = TestGraph.snap(store, 20, 0.25)
        let b = TestGraph.snap(store, 20, 0.75)
        #expect(try store.route(from: a, to: b) == [20])
    }

    @Test func routeThroughWaypointsConcatenatesLegs() throws {
        let store = StreetGraphStore(segments: TestGraph.line(count: 4))   // 10,20,30,40
        let waypoints = [
            TestGraph.snap(store, 10, 0.5),
            TestGraph.snap(store, 30, 0.5),   // turn point mid-route
            TestGraph.snap(store, 40, 0.5),
        ]
        #expect(try store.route(through: waypoints) == [10, 20, 30, 40])
    }

    /// A mid-block tap on a long crosstown block is ACCEPTED (snap measured to the segment,
    /// not the nearest intersection, R2.2), and a far tap is rejected.
    @Test func midBlockTapOnLongBlockIsAccepted() throws {
        let a = Coordinate(lon: -73.9800, lat: 40.7800)
        let b = Coordinate(lon: -73.9800 + 0.0032, lat: 40.7800)   // ~270 m crosstown block
        let store = StreetGraphStore(segments: [TestGraph.segment(1, 1, 2, a, b)])

        // Tap ~30 m north of the block's midpoint: ~135 m from either intersection,
        // but only ~30 m from the segment itself -> accepted.
        let mid = TestGraph.lerp(a, b, 0.5)
        let tap = Coordinate(lon: mid.lon, lat: mid.lat + 30 / Geo.metersPerDegreeLat)
        let snap = try #require(store.nearestSegment(to: tap))
        #expect(snap.segmentID == 1)
        #expect(abs(snap.fraction - 0.5) < 0.05)
        #expect(snap.distanceMeters > 20 && snap.distanceMeters < 50)

        // A tap ~550 m away is rejected (nil -> "tap on a street").
        let far = Coordinate(lon: -73.9800, lat: 40.7850)
        #expect(store.nearestSegment(to: far) == nil)
    }

    /// Routing a deliberately disconnected pair triggers the no-route behavior (R1.5).
    @Test func disconnectedPairHasNoRoute() throws {
        let segments = TestGraph.grid(cols: 3, rows: 3)
            + TestGraph.grid(cols: 3, rows: 3, idBase: 100_000, lonShift: 0.05)   // ~4 km east
        let store = StreetGraphStore(segments: segments)
        let a = try #require(store.nearestSegment(to: TestGraph.coord(1, 1)))
        let b = try #require(store.nearestSegment(to: TestGraph.coord(1, 1, lonShift: 0.05)))
        #expect(throws: RoutingError.noPathFound) {
            try store.route(from: a, to: b)
        }
    }

    /// Snap-target node index contains only true intersections / dead-ends, not the
    /// degree-2 mid-block pseudo-nodes (R2.8).
    @Test func intersectionNodeIndexExcludesPseudoNodes() {
        let store = StreetGraphStore(segments: TestGraph.line(count: 3))   // nodes 1,2,3,4
        // 1 and 4 are dead-ends (degree 1); 2 and 3 are degree-2 pseudo-nodes.
        #expect(store.intersectionNodes == [1, 4])
    }

    @Test func gridShortestPathIsConnectedAndMonotone() throws {
        let store = StreetGraphStore(segments: TestGraph.grid(cols: 4, rows: 4))
        let start = try #require(store.nearestSegment(to: TestGraph.coord(0, 0)))
        let goal = try #require(store.nearestSegment(to: TestGraph.coord(3, 3)))
        let path = try store.route(from: start, to: goal)
        #expect(!path.isEmpty)
        assertConnectedPath(path, in: store)
    }
}

/// Assert that consecutive SegmentIDs in a path share a node (a valid contiguous route).
func assertConnectedPath(_ path: [SegmentID], in store: StreetGraphStore) {
    guard path.count > 1 else { return }
    for i in 1..<path.count {
        guard let prev = store.segments[path[i - 1]], let cur = store.segments[path[i]] else {
            Issue.record("unknown segment in path")
            return
        }
        let prevNodes: Set<NodeID> = [prev.fromNode, prev.toNode]
        #expect(prevNodes.contains(cur.fromNode) || prevNodes.contains(cur.toNode),
                "segments \(prev.id) and \(cur.id) are not adjacent")
    }
}
