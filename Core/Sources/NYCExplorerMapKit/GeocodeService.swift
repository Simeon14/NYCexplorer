import MapKit
import NYCExplorerCore

/// Address search for origin/destination entry (Phase 2). This is the ONE online feature;
/// the offline fallback is tapping the two endpoints on the map, which needs no network.
public struct GeocodeService: Sendable {
    public init() {}

    public func search(_ query: String, near region: MKCoordinateRegion? = nil) async throws -> [GeocodeResult] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        if let region { request.region = region }
        let response = try await MKLocalSearch(request: request).start()
        return response.mapItems.map { item in
            GeocodeResult(name: item.name ?? query,
                          coordinate: item.placemark.coordinate.coordinate)
        }
    }
}

public struct GeocodeResult: Identifiable, Sendable {
    public let id = UUID()
    public let name: String
    public let coordinate: Coordinate
}
