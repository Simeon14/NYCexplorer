import MapKit
import CoreGraphics
import NYCExplorerCore

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Official MTA trunk-line colors, and how to reduce a station's lines to the distinct
/// colors its circle should be split into.
public enum SubwayPalette {
    /// Trunk color (as 0xRRGGBB) for a single route token.
    static func colorHex(forLine token: String) -> Int {
        var t = token.uppercased()
        if t.count == 2, t.hasSuffix("X") { t = String(t.dropLast()) }   // 6X -> 6
        switch t {
        case "1", "2", "3":            return 0xEE352E   // red
        case "4", "5", "6":            return 0x00933C   // green
        case "7":                      return 0xB933AD   // purple
        case "A", "C", "E":            return 0x0039A6   // blue
        case "B", "D", "F", "M":       return 0xFF6319   // orange
        case "G":                      return 0x6CBE45   // light green
        case "J", "Z":                 return 0x996633   // brown
        case "L":                      return 0xA7A9AC   // grey
        case "N", "Q", "R", "W":       return 0xFCCC0A   // yellow
        case "T":                      return 0x00ADD0   // teal (Second Ave future)
        default:                       return 0x808183   // shuttles / unknown: dark grey
        }
    }

    /// The distinct colors for a station, first-seen order preserved (so "C B" -> [blue, orange]
    /// and "1 2 3" -> [red]).
    public static func distinctColorHexes(forLines lines: String) -> [Int] {
        var seen = Set<Int>()
        var out: [Int] = []
        for token in lines.split(whereSeparator: { $0 == " " || $0 == "," }) {
            let hex = colorHex(forLine: String(token))
            if seen.insert(hex).inserted { out.append(hex) }
        }
        return out.isEmpty ? [0x808183] : out
    }
}

/// A non-interactive station marker (a colored circle). Carries only the colors it needs.
public final class StationAnnotation: NSObject, MKAnnotation {
    public let coordinate: CLLocationCoordinate2D
    public let colorHexes: [Int]
    public var cacheKey: String { colorHexes.map(String.init).joined(separator: "-") }

    public init(station: SubwayStation) {
        self.coordinate = station.coordinate.clLocationCoordinate
        self.colorHexes = SubwayPalette.distinctColorHexes(forLines: station.lines)
    }
}

/// Renders the little station circle: one solid color, or equal pie wedges per distinct line color.
public enum StationIcon {
    public static func image(colorHexes: [Int], diameter d: CGFloat = 13) -> PlatformImage {
        #if os(macOS)
        let image = NSImage(size: NSSize(width: d, height: d), flipped: false) { _ in
            if let ctx = NSGraphicsContext.current?.cgContext {
                draw(in: ctx, diameter: d, colorHexes: colorHexes)
            }
            return true
        }
        return image
        #else
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: d, height: d))
        return renderer.image { ctx in draw(in: ctx.cgContext, diameter: d, colorHexes: colorHexes) }
        #endif
    }

    private static func cgColor(_ hex: Int) -> CGColor {
        CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    private static func draw(in ctx: CGContext, diameter d: CGFloat, colorHexes: [Int]) {
        let inset: CGFloat = 1
        let rect = CGRect(x: inset, y: inset, width: d - 2 * inset, height: d - 2 * inset)
        let center = CGPoint(x: d / 2, y: d / 2)
        let radius = (d - 2 * inset) / 2

        if colorHexes.count <= 1 {
            ctx.setFillColor(cgColor(colorHexes.first ?? 0x808183))
            ctx.fillEllipse(in: rect)
        } else {
            let per = 2 * CGFloat.pi / CGFloat(colorHexes.count)
            for (i, hex) in colorHexes.enumerated() {
                let start = -CGFloat.pi / 2 + CGFloat(i) * per
                ctx.beginPath()
                ctx.move(to: center)
                ctx.addArc(center: center, radius: radius, startAngle: start, endAngle: start + per, clockwise: false)
                ctx.closePath()
                ctx.setFillColor(cgColor(hex))
                ctx.fillPath()
            }
        }
        // Thin outline for contrast on the light street map.
        ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
        ctx.setLineWidth(1)
        ctx.strokeEllipse(in: rect)
    }
}
