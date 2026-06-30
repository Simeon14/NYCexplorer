import SwiftUI
import MapKit

#if os(macOS)
import AppKit
public typealias PlatformColor = NSColor
public typealias PlatformImage = NSImage
#else
import UIKit
public typealias PlatformColor = UIColor
public typealias PlatformImage = UIImage
#endif

/// Visual style for the map overlays.
///
/// R2-polish requires the COVERED stroke width to be >= the uncovered width and the
/// covered overlay to sit ABOVE the faint full set, so no anti-aliased faint edges bleed
/// around covered blocks. Colors are stored as SwiftUI `Color` (Sendable) and converted to
/// the platform color inside the renderer.
public struct RenderStyle: Sendable {
    public var uncoveredColor: Color
    public var uncoveredWidth: CGFloat
    public var coveredColor: Color
    public var coveredWidth: CGFloat
    public var proposedColor: Color
    public var proposedWidth: CGFloat
    public var waypointTint: Color

    public init(uncoveredColor: Color, uncoveredWidth: CGFloat,
                coveredColor: Color, coveredWidth: CGFloat,
                proposedColor: Color, proposedWidth: CGFloat,
                waypointTint: Color) {
        self.uncoveredColor = uncoveredColor
        self.uncoveredWidth = uncoveredWidth
        self.coveredColor = coveredColor
        self.coveredWidth = coveredWidth
        self.proposedColor = proposedColor
        self.proposedWidth = proposedWidth
        self.waypointTint = waypointTint
    }

    public static let standard = RenderStyle(
        uncoveredColor: Color(.sRGB, white: 0.58, opacity: 0.5),  // faint, underneath
        uncoveredWidth: 1.6,
        coveredColor: Color(.sRGB, red: 1.0, green: 0.4, blue: 0.05, opacity: 1.0),  // vivid amber
        coveredWidth: 3.4,                                        // >= uncovered (R2-polish)
        proposedColor: Color(.sRGB, red: 0.0, green: 0.48, blue: 1.0, opacity: 0.95),
        proposedWidth: 3.4,
        waypointTint: Color(.sRGB, red: 0.0, green: 0.48, blue: 1.0, opacity: 1.0))
}

extension Color {
    /// Convert to the platform color the MapKit renderer needs.
    var platform: PlatformColor { PlatformColor(self) }
}
