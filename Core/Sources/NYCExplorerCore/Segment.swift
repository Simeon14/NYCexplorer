import Foundation

/// LION SegmentID — the edge AND coverage key (R1.1). Unique within a LION release (R2.6).
public typealias SegmentID = Int64
/// LION node id (intersection / endpoint). Unique within a LION release.
public typealias NodeID = Int64

/// One representative centerline block-segment (R2.1).
///
/// Exactly one row per block survives the pipeline's row-selection rule, so a `Segment`
/// is both a routable edge and a unit of coverage. `physicalID` is retained only to group
/// segments into a named street (R1.1); it is never the key.
public struct Segment: Identifiable, Sendable {
    /// LION SegmentID. The coverage key.
    public let id: SegmentID
    /// LION PHYSICALID — grouping attribute only (R1.1).
    public let physicalID: Int64?
    public let name: String?
    /// LION TrafDir. RESERVED for a future one-way-aware routing mode; not consumed today (R2-polish).
    public let trafdir: String?
    /// Geodesic length in meters (computed offline, authoritative A* cost).
    public let lengthM: Double
    public let fromNode: NodeID
    public let toNode: NodeID
    /// Vertices oriented fromNode -> toNode (R1.11).
    public let geometry: [Coordinate]
    /// Axis-aligned bounding box, precomputed for spatial indexing.
    public let bbox: BoundingBox

    public init(id: SegmentID, physicalID: Int64?, name: String?, trafdir: String?,
                lengthM: Double, fromNode: NodeID, toNode: NodeID, geometry: [Coordinate]) {
        self.id = id
        self.physicalID = physicalID
        self.name = name
        self.trafdir = trafdir
        self.lengthM = lengthM
        self.fromNode = fromNode
        self.toNode = toNode
        self.geometry = geometry
        self.bbox = BoundingBox(enclosing: geometry)
    }

    /// Coordinate of one endpoint node, or nil if the geometry is empty.
    public func coordinate(of node: NodeID) -> Coordinate? {
        if node == fromNode { return geometry.first }
        if node == toNode { return geometry.last }
        return nil
    }
}

/// Axis-aligned lon/lat bounding box.
public struct BoundingBox: Equatable, Sendable {
    public var minLon, minLat, maxLon, maxLat: Double

    public init(minLon: Double, minLat: Double, maxLon: Double, maxLat: Double) {
        self.minLon = minLon; self.minLat = minLat
        self.maxLon = maxLon; self.maxLat = maxLat
    }

    public init(enclosing coords: [Coordinate]) {
        guard let f = coords.first else {
            self.init(minLon: 0, minLat: 0, maxLon: 0, maxLat: 0); return
        }
        var minLon = f.lon, maxLon = f.lon, minLat = f.lat, maxLat = f.lat
        for c in coords.dropFirst() {
            minLon = Swift.min(minLon, c.lon); maxLon = Swift.max(maxLon, c.lon)
            minLat = Swift.min(minLat, c.lat); maxLat = Swift.max(maxLat, c.lat)
        }
        self.init(minLon: minLon, minLat: minLat, maxLon: maxLon, maxLat: maxLat)
    }

    public func intersects(_ other: BoundingBox) -> Bool {
        minLon <= other.maxLon && maxLon >= other.minLon &&
        minLat <= other.maxLat && maxLat >= other.minLat
    }

    /// Expand the box outward by `meters` on every side (using the latitude for the
    /// lon scale), e.g. to turn a tap point into a candidate search window.
    public func expanded(byMeters meters: Double) -> BoundingBox {
        let dLat = meters / Geo.metersPerDegreeLat
        let midLat = (minLat + maxLat) / 2
        let mPerLon = Geo.metersPerDegreeLat * Foundation.cos(midLat * .pi / 180)
        let dLon = mPerLon > 0 ? meters / mPerLon : dLat
        return BoundingBox(minLon: minLon - dLon, minLat: minLat - dLat,
                           maxLon: maxLon + dLon, maxLat: maxLat + dLat)
    }
}
