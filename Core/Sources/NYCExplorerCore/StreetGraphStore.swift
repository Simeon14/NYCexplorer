import Foundation

/// The result of snapping a tap to the street graph (R2.2): which segment, the snapped
/// point on it, the fractional position fromNode->toNode, and the snap distance.
public struct SnapResult: Equatable, Sendable {
    public let segmentID: SegmentID
    public let point: Coordinate
    public let fraction: Double
    public let distanceMeters: Double

    public init(segmentID: SegmentID, point: Coordinate, fraction: Double, distanceMeters: Double) {
        self.segmentID = segmentID
        self.point = point
        self.fraction = fraction
        self.distanceMeters = distanceMeters
    }
}

/// The in-memory street graph: the single source of truth for rendering, snapping and
/// routing (the key architectural insight). Built once from the bundled SQLite (or from
/// an in-memory segment list in tests) and immutable thereafter, so it is freely shared
/// across threads — the app builds it off the main thread during a brief loading state.
public final class StreetGraphStore: Sendable {
    /// An undirected adjacency edge. Traveling a block either way completes it (Direction: undirected).
    struct Edge: Sendable {
        let to: NodeID
        let segmentID: SegmentID
        let cost: Double          // length_m, the authoritative A* cost
    }

    /// All segments, keyed by SegmentID.
    public let segments: [SegmentID: Segment]
    /// nodeID -> outgoing undirected edges.
    let adjacency: [NodeID: [Edge]]
    /// Coordinate of every node (true intersections AND mid-block pseudo-nodes).
    let nodeCoords: [NodeID: Coordinate]
    /// Snap-target nodes: true intersections and dead-ends only (degree != 2, R2.8).
    public let intersectionNodes: Set<NodeID>
    /// Spatial index over segment bboxes (R*Tree in production, grid in tests).
    let spatial: SpatialIndex
    /// The pinned LION release id the graph was built from (R2.6).
    public let streetDataVersion: String?

    public init(segments segs: [Segment],
                streetDataVersion: String? = nil,
                spatialIndex: SpatialIndex? = nil) {
        var byID: [SegmentID: Segment] = [:]
        byID.reserveCapacity(segs.count)
        var adjacency: [NodeID: [Edge]] = [:]
        var nodeCoords: [NodeID: Coordinate] = [:]
        var degree: [NodeID: Int] = [:]

        for s in segs {
            byID[s.id] = s
            if let a = s.geometry.first { nodeCoords[s.fromNode] = a }
            if let b = s.geometry.last { nodeCoords[s.toNode] = b }
            adjacency[s.fromNode, default: []].append(Edge(to: s.toNode, segmentID: s.id, cost: s.lengthM))
            adjacency[s.toNode, default: []].append(Edge(to: s.fromNode, segmentID: s.id, cost: s.lengthM))
            degree[s.fromNode, default: 0] += 1
            degree[s.toNode, default: 0] += 1
        }

        self.segments = byID
        self.adjacency = adjacency
        self.nodeCoords = nodeCoords
        // degree != 2 -> a real corner or dead-end; degree == 2 -> a mid-block pseudo-node (R2.8).
        self.intersectionNodes = Set(degree.lazy.filter { $0.value != 2 }.map(\.key))
        self.spatial = spatialIndex ?? GridSpatialIndex(segments: segs)
        self.streetDataVersion = streetDataVersion
    }

    /// "Are you on a street?" Snap a tap to the nearest SEGMENT (not node), measured by
    /// distance to the segment polyline (R2.2). Returns nil if nothing is within
    /// `maxDistanceMeters` — the caller then shows the "tap on a street" guidance (R1.5).
    public func nearestSegment(to coord: Coordinate, maxDistanceMeters: Double = 50) -> SnapResult? {
        let box = BoundingBox(minLon: coord.lon, minLat: coord.lat, maxLon: coord.lon, maxLat: coord.lat)
            .expanded(byMeters: maxDistanceMeters)
        var best: SnapResult?
        for id in spatial.candidates(in: box) {
            guard let seg = segments[id] else { continue }
            let proj = nearestPointOnPolyline(coord, seg.geometry)
            guard proj.distanceMeters <= maxDistanceMeters else { continue }
            if best == nil || proj.distanceMeters < best!.distanceMeters {
                best = SnapResult(segmentID: id, point: proj.point,
                                  fraction: proj.fraction, distanceMeters: proj.distanceMeters)
            }
        }
        return best
    }

    /// Coordinate for a node, used by the routing heuristic.
    func coordinate(of node: NodeID) -> Coordinate? { nodeCoords[node] }
}
