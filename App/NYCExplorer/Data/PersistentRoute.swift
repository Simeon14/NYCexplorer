import Foundation
import SwiftData
import NYCExplorerCore

/// One waypoint, persisted so a leg can be re-routed on edit (R1.3). We store the SNAPPED
/// coordinate plus the segment + offset it landed on; geometry is always derived from the
/// graph at render time, never stored on the route.
struct PersistedWaypoint: Codable, Hashable {
    var lon: Double
    var lat: Double
    var segmentID: Int64
    var fraction: Double

    init(_ snap: SnapResult) {
        self.lon = snap.point.lon
        self.lat = snap.point.lat
        self.segmentID = snap.segmentID
        self.fraction = snap.fraction
    }

    var coordinate: Coordinate { Coordinate(lon: lon, lat: lat) }

    var snapResult: SnapResult {
        SnapResult(segmentID: segmentID, point: coordinate, fraction: fraction, distanceMeters: 0)
    }
}

/// A route the user entered. The local, writable dataset; coverage is DERIVED from these via
/// the reference-counted CoverageModel (R1.2). No polyline is stored — only the waypoints and
/// the resulting SegmentIDs plus any manual overrides (R2.4), the travel day (R2.7), and the
/// street-data version the ids belong to (R2.6).
@Model
final class PersistentRoute {
    var id: UUID = UUID()
    var createdAt: Date = Date()

    // Normalized calendar day (R2.7), stored component-wise to dodge timezone off-by-one.
    var dayYear: Int = 0
    var dayMonth: Int = 0
    var dayDay: Int = 0

    var waypoints: [PersistedWaypoint] = []
    var routedSegmentIDs: [Int64] = []
    var addedSegmentIDs: [Int64] = []
    var removedSegmentIDs: [Int64] = []

    var streetDataVersion: String?

    init(day: CalendarDay,
         waypoints: [PersistedWaypoint],
         routedSegmentIDs: [Int64],
         addedSegmentIDs: [Int64],
         removedSegmentIDs: [Int64],
         streetDataVersion: String?) {
        self.dayYear = day.year
        self.dayMonth = day.month
        self.dayDay = day.day
        self.waypoints = waypoints
        self.routedSegmentIDs = routedSegmentIDs
        self.addedSegmentIDs = addedSegmentIDs
        self.removedSegmentIDs = removedSegmentIDs
        self.streetDataVersion = streetDataVersion
    }

    var calendarDay: CalendarDay { CalendarDay(year: dayYear, month: dayMonth, day: dayDay) }

    /// The route's net contribution to coverage, used by every coverage diff (R2.4).
    var contribution: RouteContribution {
        RouteContribution(routedSegmentIDs: routedSegmentIDs,
                          added: Set(addedSegmentIDs),
                          removed: Set(removedSegmentIDs))
    }

    var snapResults: [SnapResult] { waypoints.map(\.snapResult) }
}
