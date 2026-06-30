import Foundation
import NYCExplorerCore

/// Builders for small, known-answer street graphs used across the routing/coverage tests.
enum TestGraph {
    static let baseLon = -73.9800
    static let baseLat = 40.7800
    // Degree steps sized to roughly 150 m at this latitude, so distances are realistic.
    static let dLon = 0.001777
    static let dLat = 0.001349

    /// Linear interpolation along a 2-vertex segment (fraction == length fraction here).
    static func lerp(_ a: Coordinate, _ b: Coordinate, _ f: Double) -> Coordinate {
        Coordinate(lon: a.lon + (b.lon - a.lon) * f, lat: a.lat + (b.lat - a.lat) * f)
    }

    /// Grid node coordinate (matching `grid`), with an optional eastward shift in degrees.
    static func coord(_ c: Int, _ r: Int, lonShift: Double = 0) -> Coordinate {
        Coordinate(lon: baseLon + lonShift + Double(c) * dLon, lat: baseLat + Double(r) * dLat)
    }

    static func segment(_ id: SegmentID, _ from: NodeID, _ to: NodeID,
                        _ a: Coordinate, _ b: Coordinate, name: String? = nil) -> Segment {
        Segment(id: id, physicalID: nil, name: name, trafdir: nil,
                lengthM: Geo.meters(a, b), fromNode: from, toNode: to, geometry: [a, b])
    }

    /// A straight west->east chain of `count` segments (count+1 collinear nodes).
    /// Segment ids are 10, 20, 30, ...; node ids are 1, 2, 3, ...
    static func line(count: Int) -> [Segment] {
        var segs: [Segment] = []
        for i in 0..<count {
            let a = Coordinate(lon: baseLon + Double(i) * dLon, lat: baseLat)
            let b = Coordinate(lon: baseLon + Double(i + 1) * dLon, lat: baseLat)
            segs.append(segment(SegmentID((i + 1) * 10), NodeID(i + 1), NodeID(i + 2), a, b,
                                name: "Line St"))
        }
        return segs
    }

    /// A `cols`×`rows` grid of undirected segments. `idBase`/`lonShift` let two disjoint
    /// grids coexist in one store (for the no-route test).
    static func grid(cols: Int, rows: Int, idBase: Int = 0, lonShift: Double = 0) -> [Segment] {
        func coord(_ c: Int, _ r: Int) -> Coordinate {
            Coordinate(lon: baseLon + lonShift + Double(c) * dLon, lat: baseLat + Double(r) * dLat)
        }
        func node(_ c: Int, _ r: Int) -> NodeID { NodeID(idBase + r * 100 + c) }
        var segs: [Segment] = []
        var sid = idBase + 1
        for r in 0..<rows {
            for c in 0..<cols {
                if c < cols - 1 {
                    segs.append(segment(SegmentID(sid), node(c, r), node(c + 1, r),
                                        coord(c, r), coord(c + 1, r), name: "St\(r)"))
                    sid += 1
                }
                if r < rows - 1 {
                    segs.append(segment(SegmentID(sid), node(c, r), node(c, r + 1),
                                        coord(c, r), coord(c, r + 1), name: "Ave\(c)"))
                    sid += 1
                }
            }
        }
        return segs
    }

    /// A SnapResult placed at `fraction` along a 2-vertex segment in `store`.
    static func snap(_ store: StreetGraphStore, _ segmentID: SegmentID, _ fraction: Double) -> SnapResult {
        let seg = store.segments[segmentID]!
        let point = lerp(seg.geometry.first!, seg.geometry.last!, fraction)
        return SnapResult(segmentID: segmentID, point: point, fraction: fraction, distanceMeters: 0)
    }
}
