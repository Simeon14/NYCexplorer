import Foundation
import GRDB

/// Loads the bundled, read-only street database produced by `tools/build_street_db.py`.
///
/// Schema (kept in lockstep with the Python writer):
///   segments(segmentID PK, physicalID, name, trafdir, length_m, fromNode, toNode, geom_blob)
///   segments_rtree USING rtree(id, minLon, maxLon, minLat, maxLat)
///   meta(key PRIMARY KEY, value)   -- holds streetDataVersion (the pinned LION release, R2.6)
public enum StreetDatabase {
    public enum LoadError: Error { case fileNotFound(String) }

    /// Open the DB read-only, decode every segment's geometry blob (R2.9), and build the
    /// in-memory `StreetGraphStore`. Snapping/hit-testing go through the DB's R*Tree.
    public static func load(path: String) throws -> StreetGraphStore {
        guard FileManager.default.fileExists(atPath: path) else {
            throw LoadError.fileNotFound(path)
        }
        var config = Configuration()
        config.readonly = true
        let dbQueue = try DatabaseQueue(path: path, configuration: config)

        let (segments, version) = try dbQueue.read { db -> ([Segment], String?) in
            let version = try String.fetchOne(
                db, sql: "SELECT value FROM meta WHERE key = 'streetDataVersion'")

            let rows = try Row.fetchAll(db, sql: """
                SELECT segmentID, physicalID, name, trafdir, length_m, fromNode, toNode, geom_blob
                FROM segments
                """)

            var segs: [Segment] = []
            segs.reserveCapacity(rows.count)
            for row in rows {
                let blob: Data = row["geom_blob"]
                let geometry = try GeometryBlob.decode(blob)
                segs.append(Segment(
                    id: row["segmentID"],
                    physicalID: row["physicalID"],
                    name: row["name"],
                    trafdir: row["trafdir"],
                    lengthM: row["length_m"],
                    fromNode: row["fromNode"],
                    toNode: row["toNode"],
                    geometry: geometry))
            }
            return (segs, version)
        }

        return StreetGraphStore(segments: segments,
                                streetDataVersion: version,
                                spatialIndex: RTreeSpatialIndex(database: dbQueue))
    }
}

/// R*Tree-backed spatial index over segment bounding boxes (the plan's snapping +
/// hit-testing index). A query returns SegmentIDs whose stored bbox overlaps the window;
/// the caller refines with `nearestPointOnPolyline`.
public struct RTreeSpatialIndex: SpatialIndex {
    let database: DatabaseQueue

    public init(database: DatabaseQueue) { self.database = database }

    public func candidates(in box: BoundingBox) -> [SegmentID] {
        (try? database.read { db in
            try SegmentID.fetchAll(db, sql: """
                SELECT id FROM segments_rtree
                WHERE minLon <= ? AND maxLon >= ? AND minLat <= ? AND maxLat >= ?
                """, arguments: [box.maxLon, box.minLon, box.maxLat, box.minLat])
        }) ?? []
    }
}
