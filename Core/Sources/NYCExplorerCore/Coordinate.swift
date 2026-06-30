import Foundation

/// A WGS84 (EPSG:4326) longitude/latitude coordinate.
///
/// Longitude is stored first to match the on-disk geometry blob layout (R2.9) and
/// GeoJSON's `[lon, lat]` ordering, so axis order is consistent end to end.
public struct Coordinate: Equatable, Hashable, Sendable {
    public var lon: Double
    public var lat: Double

    public init(lon: Double, lat: Double) {
        self.lon = lon
        self.lat = lat
    }
}

/// Geodesic helpers. Distances use the haversine great-circle formula, which over a
/// Manhattan block (<300 m) differs from the precise geodesic by well under a meter.
/// Because a straight-line distance can never exceed the along-street distance, using
/// it as the A* heuristic keeps that heuristic admissible.
public enum Geo {
    /// IUGG mean Earth radius (R1), meters.
    public static let earthRadius = 6_371_008.8

    /// Meters per degree of latitude (constant on a sphere).
    public static let metersPerDegreeLat = earthRadius * .pi / 180

    /// Great-circle distance in meters between two coordinates.
    public static func meters(_ a: Coordinate, _ b: Coordinate) -> Double {
        let lat1 = a.lat * .pi / 180
        let lat2 = b.lat * .pi / 180
        let dLat = (b.lat - a.lat) * .pi / 180
        let dLon = (b.lon - a.lon) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthRadius * asin(min(1, sqrt(h)))
    }

    /// Total along-polyline length in meters.
    public static func polylineLength(_ coords: [Coordinate]) -> Double {
        guard coords.count >= 2 else { return 0 }
        var total = 0.0
        for i in 0..<(coords.count - 1) {
            total += meters(coords[i], coords[i + 1])
        }
        return total
    }
}

/// The result of projecting a tap onto a polyline: the snapped point, its distance from
/// the tap, and how far along the polyline (by length, 0...1) the snap landed.
public struct PolylineProjection: Equatable, Sendable {
    public let point: Coordinate
    public let distanceMeters: Double
    public let fraction: Double
}

/// Project `p` onto `poly`, returning the nearest point, the distance, and the
/// fractional position along the polyline. Works in a local equirectangular frame
/// centered on `p`; over the tens-of-meters scale of snapping this is exact enough.
public func nearestPointOnPolyline(_ p: Coordinate, _ poly: [Coordinate]) -> PolylineProjection {
    guard let first = poly.first else {
        return PolylineProjection(point: p, distanceMeters: .greatestFiniteMagnitude, fraction: 0)
    }
    guard poly.count >= 2 else {
        return PolylineProjection(point: first, distanceMeters: Geo.meters(p, first), fraction: 0)
    }

    let mPerLat = Geo.metersPerDegreeLat
    let mPerLon = mPerLat * cos(p.lat * .pi / 180)
    // Local frame with `p` at the origin.
    func local(_ c: Coordinate) -> (x: Double, y: Double) {
        ((c.lon - p.lon) * mPerLon, (c.lat - p.lat) * mPerLat)
    }
    let pts = poly.map(local)

    var bestD2 = Double.greatestFiniteMagnitude
    var bestX = 0.0, bestY = 0.0
    var bestLenAlong = 0.0
    var cumulative = 0.0
    for i in 0..<(pts.count - 1) {
        let a = pts[i], b = pts[i + 1]
        let dx = b.x - a.x, dy = b.y - a.y
        let segLen2 = dx * dx + dy * dy
        let segLen = segLen2.squareRoot()
        // Closest-point parameter of the origin onto segment a->b (clamped).
        var t = 0.0
        if segLen2 > 0 {
            t = -(a.x * dx + a.y * dy) / segLen2
            t = max(0, min(1, t))
        }
        let cx = a.x + t * dx, cy = a.y + t * dy
        let d2 = cx * cx + cy * cy
        if d2 < bestD2 {
            bestD2 = d2
            bestX = cx; bestY = cy
            bestLenAlong = cumulative + t * segLen
        }
        cumulative += segLen
    }

    let lon = p.lon + bestX / mPerLon
    let lat = p.lat + bestY / mPerLat
    let fraction = cumulative > 0 ? bestLenAlong / cumulative : 0
    return PolylineProjection(point: Coordinate(lon: lon, lat: lat),
                              distanceMeters: bestD2.squareRoot(),
                              fraction: fraction)
}
