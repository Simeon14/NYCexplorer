import MapKit
import NYCExplorerCore

// Bridging between Core's platform-independent `Coordinate` and MapKit's CLLocationCoordinate2D,
// plus helpers to turn SegmentIDs into the MapKit overlay geometry the renderer draws.

public extension Coordinate {
    var clLocationCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }
    init(_ cl: CLLocationCoordinate2D) {
        self.init(lon: cl.longitude, lat: cl.latitude)
    }
}

public extension CLLocationCoordinate2D {
    var coordinate: Coordinate { Coordinate(lon: longitude, lat: latitude) }
}

public enum MapGeometry {
    /// Compass heading (degrees) that puts the Manhattan grid orthogonal on screen: the
    /// avenues run vertically and the cross-streets horizontally (the island stands upright,
    /// uptown up). The Commissioners' grid is rotated ~29° east of true north.
    public static let manhattanGridHeading: CLLocationDirection = 29.0

    /// One block-segment as an MKPolyline (oriented fromNode -> toNode).
    public static func polyline(for segment: Segment) -> MKPolyline {
        let coords = segment.geometry.map(\.clLocationCoordinate)
        return MKPolyline(coordinates: coords, count: coords.count)
    }

    /// A bundle of segments as a single MKMultiPolyline (one overlay, many sub-lines).
    public static func multiPolyline<S: Sequence>(for ids: S, in store: StreetGraphStore)
        -> MKMultiPolyline where S.Element == SegmentID {
        var lines: [MKPolyline] = []
        for id in ids {
            if let segment = store.segments[id] { lines.append(polyline(for: segment)) }
        }
        return MKMultiPolyline(lines)
    }

    /// A region framing the whole street graph (used as the default camera over the island).
    public static func region(for store: StreetGraphStore, padding: Double = 1.12) -> MKCoordinateRegion {
        var minLon = Double.greatestFiniteMagnitude, minLat = Double.greatestFiniteMagnitude
        var maxLon = -Double.greatestFiniteMagnitude, maxLat = -Double.greatestFiniteMagnitude
        for segment in store.segments.values {
            minLon = Swift.min(minLon, segment.bbox.minLon); maxLon = Swift.max(maxLon, segment.bbox.maxLon)
            minLat = Swift.min(minLat, segment.bbox.minLat); maxLat = Swift.max(maxLat, segment.bbox.maxLat)
        }
        guard minLon <= maxLon else {
            // Empty graph: fall back to a sensible Manhattan frame.
            return MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 40.785, longitude: -73.968),
                span: MKCoordinateSpan(latitudeDelta: 0.18, longitudeDelta: 0.12))
        }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2,
                                            longitude: (minLon + maxLon) / 2)
        let span = MKCoordinateSpan(latitudeDelta: (maxLat - minLat) * padding,
                                    longitudeDelta: (maxLon - minLon) * padding)
        return MKCoordinateRegion(center: center, span: span)
    }
}
