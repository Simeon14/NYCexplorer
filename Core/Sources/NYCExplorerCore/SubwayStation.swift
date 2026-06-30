import Foundation

/// A subway station marker: a point plus the lines that serve it (e.g. "C B"). Bundled,
/// read-only reference data (Resources/subway_stations.json from tools/fetch_subway_stations.py).
public struct SubwayStation: Codable, Identifiable, Hashable, Sendable {
    public var name: String
    public var lines: String
    public var lon: Double
    public var lat: Double

    public init(name: String, lines: String, lon: Double, lat: Double) {
        self.name = name
        self.lines = lines
        self.lon = lon
        self.lat = lat
    }

    public var id: String { "\(lon),\(lat)|\(lines)" }
    public var coordinate: Coordinate { Coordinate(lon: lon, lat: lat) }

    /// Individual route tokens, e.g. ["C", "B"].
    public var lineTokens: [String] {
        lines.split { $0 == " " || $0 == "," }.map(String.init)
    }
}

public enum SubwayStations {
    public static func load(from url: URL) -> [SubwayStation] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([SubwayStation].self, from: data)) ?? []
    }
}
