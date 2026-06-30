import Foundation

/// A spatial index over segment bounding boxes. Returns candidate SegmentIDs whose
/// bbox could overlap a query box; callers refine with `nearestPointOnPolyline`.
///
/// Two implementations exist: `RTreeSpatialIndex` (GRDB R*Tree, used by the bundled
/// database per the plan) and `GridSpatialIndex` (in-memory, used when there is no DB,
/// e.g. unit tests and synthetic fixtures).
public protocol SpatialIndex: Sendable {
    func candidates(in box: BoundingBox) -> [SegmentID]
}

/// In-memory uniform-grid index. Each segment is bucketed into every grid cell its
/// bounding box touches; a query unions the segments in the cells the box overlaps.
public struct GridSpatialIndex: SpatialIndex {
    private struct Cell: Hashable { let col: Int; let row: Int }
    private let cellSizeDeg: Double
    private let buckets: [Cell: [SegmentID]]

    /// `cellSizeDeg` ≈ 0.0035° ≈ one Manhattan block, a good bucket granularity here.
    public init(segments: [Segment], cellSizeDeg: Double = 0.0035) {
        self.cellSizeDeg = cellSizeDeg
        var buckets: [Cell: [SegmentID]] = [:]
        for s in segments {
            for cell in Self.cells(for: s.bbox, size: cellSizeDeg) {
                buckets[cell, default: []].append(s.id)
            }
        }
        self.buckets = buckets
    }

    private static func cells(for box: BoundingBox, size: Double) -> [Cell] {
        let c0 = Int((box.minLon / size).rounded(.down))
        let c1 = Int((box.maxLon / size).rounded(.down))
        let r0 = Int((box.minLat / size).rounded(.down))
        let r1 = Int((box.maxLat / size).rounded(.down))
        var out: [Cell] = []
        var c = c0
        while c <= c1 {
            var r = r0
            while r <= r1 {
                out.append(Cell(col: c, row: r))
                r += 1
            }
            c += 1
        }
        return out
    }

    public func candidates(in box: BoundingBox) -> [SegmentID] {
        var seen = Set<SegmentID>()
        for cell in Self.cells(for: box, size: cellSizeDeg) {
            if let ids = buckets[cell] { seen.formUnion(ids) }
        }
        return Array(seen)
    }
}
