import Foundation

/// One persisted waypoint — the snapped coordinate plus the segment + offset it landed on.
/// Storing this (not a polyline) is what lets a route be re-routed on edit (R1.3).
public struct SavedWaypoint: Codable, Hashable, Sendable {
    public var lon: Double
    public var lat: Double
    public var segmentID: SegmentID
    public var fraction: Double

    public init(lon: Double, lat: Double, segmentID: SegmentID, fraction: Double) {
        self.lon = lon
        self.lat = lat
        self.segmentID = segmentID
        self.fraction = fraction
    }

    public init(_ snap: SnapResult) {
        self.init(lon: snap.point.lon, lat: snap.point.lat,
                  segmentID: snap.segmentID, fraction: snap.fraction)
    }

    public var coordinate: Coordinate { Coordinate(lon: lon, lat: lat) }

    public var snapResult: SnapResult {
        SnapResult(segmentID: segmentID, point: coordinate, fraction: fraction, distanceMeters: 0)
    }
}

/// A route the user entered, in a plain Codable form (no SwiftData needed). Coverage is
/// derived from these via the reference-counted CoverageModel (R1.2); geometry is always
/// derived from the graph, never stored (R1.3). The travel day is a normalized calendar
/// day (R2.7) and the street-data version is recorded for migration awareness (R2.6).
public struct SavedRoute: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var createdAt: Date
    public var day: CalendarDay
    public var waypoints: [SavedWaypoint]
    public var routedSegmentIDs: [SegmentID]
    public var addedSegmentIDs: [SegmentID]
    public var removedSegmentIDs: [SegmentID]
    public var streetDataVersion: String?

    public init(id: UUID = UUID(),
                createdAt: Date = Date(),
                day: CalendarDay,
                waypoints: [SavedWaypoint],
                routedSegmentIDs: [SegmentID],
                addedSegmentIDs: [SegmentID] = [],
                removedSegmentIDs: [SegmentID] = [],
                streetDataVersion: String? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.day = day
        self.waypoints = waypoints
        self.routedSegmentIDs = routedSegmentIDs
        self.addedSegmentIDs = addedSegmentIDs
        self.removedSegmentIDs = removedSegmentIDs
        self.streetDataVersion = streetDataVersion
    }

    /// The route's net contribution to coverage, used by every coverage diff (R2.4).
    public var contribution: RouteContribution {
        RouteContribution(routedSegmentIDs: routedSegmentIDs,
                          added: Set(addedSegmentIDs),
                          removed: Set(removedSegmentIDs))
    }

    public var snapResults: [SnapResult] { waypoints.map(\.snapResult) }

    /// Total covered length in meters (for display), resolved against a graph.
    public func lengthMeters(in store: StreetGraphStore) -> Double {
        contribution.netSegmentIDs.reduce(0) { $0 + (store.segments[$1]?.lengthM ?? 0) }
    }
}

/// Atomic JSON persistence for the user's routes — the local, writable dataset. This is the
/// no-SwiftData store used by the native macOS build; it survives quit/relaunch (the
/// persistence the plan gets from SwiftData).
public enum RouteFile {
    /// `~/Library/Application Support/NYCExplorer/routes.json`.
    public static func defaultURL(appName: String = "NYCExplorer") -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent(appName, isDirectory: true)
            .appendingPathComponent("routes.json")
    }

    public static func load(from url: URL) -> [SavedRoute] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? decoder.decode([SavedRoute].self, from: data)) ?? []
    }

    public static func save(_ routes: [SavedRoute], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let data = try encoder.encode(routes)
        try data.write(to: url, options: .atomic)
    }

    // Default date strategy (timeIntervalSinceReferenceDate) is used deliberately so
    // `createdAt` round-trips exactly; the human-readable travel date is the `day` field.
    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    private static let decoder = JSONDecoder()
}
