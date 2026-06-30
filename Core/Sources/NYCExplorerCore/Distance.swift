import Foundation

/// Distance formatting. The app shows miles (US customary), since it's a New York City tool.
public enum Distance {
    public static let metersPerMile = 1609.344

    public static func miles(fromMeters meters: Double) -> Double {
        meters / metersPerMile
    }

    /// e.g. "0.42 mi". Two decimals gives ~50-foot resolution, enough to tell blocks apart.
    public static func milesLabel(fromMeters meters: Double, fractionDigits: Int = 2) -> String {
        String(format: "%.\(fractionDigits)f mi", miles(fromMeters: meters))
    }
}
