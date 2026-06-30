// swift-tools-version: 6.0
import PackageDescription

// The NYCExplorer package hosts two products:
//
//  • NYCExplorerCore   — the platform-independent heart of the app. Everything that does
//    NOT need SwiftUI/MapKit/SwiftData lives here so it builds and unit-tests headlessly
//    with `swift build` / `swift test` (no Xcode): the R2.9 geometry blob codec, the
//    bundled street-graph loader (GRDB, read-only SQLite + R*Tree), waypoint snapping
//    (R2.2), A* routing with mid-segment splitting (R2.2), and reference-counted coverage
//    with net-contribution diffs (R2.4).
//
//  • NYCExplorerMapKit — the SwiftUI + MapKit layer: the MKMapView bridge (one #if os()
//    gesture split), the two-overlay covered/uncovered renderer (R2-polish), and the
//    @Observable input/editing view-model. It depends on NYCExplorerCore but NOT on
//    SwiftData, so it too compiles headlessly with `swift build`.
//
// The Xcode app target (App/) is the thin shell that adds SwiftData persistence and @main.
let package = Package(
    name: "NYCExplorer",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
    ],
    products: [
        .library(name: "NYCExplorerCore", targets: ["NYCExplorerCore"]),
        .library(name: "NYCExplorerMapKit", targets: ["NYCExplorerMapKit"]),
    ],
    dependencies: [
        // GRDB.swift gives us SQLite + the R*Tree module used by the bundled DB.
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
    ],
    targets: [
        .target(
            name: "NYCExplorerCore",
            dependencies: [
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
        // A small native-macOS runner so the map + routing + coverage can be launched without
        // Xcode (the App/ target needs Xcode for SwiftData). Same Core + MapKit UI as the real
        // app, but routes are kept in memory rather than persisted with SwiftData.
        .executableTarget(
            name: "NYCExplorerDemo",
            dependencies: ["NYCExplorerCore", "NYCExplorerMapKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "NYCExplorerMapKit",
            dependencies: ["NYCExplorerCore"],
            // The MapKit/AppKit/UIKit bridge is inherently main-thread UI interop. Like most
            // such layers it builds in the Swift 5 language mode, which keeps the strict
            // Swift 6 concurrency checking focused on NYCExplorerCore (the pure logic) without
            // fighting MapKit's main-actor delegate isolation here.
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "NYCExplorerCoreTests",
            dependencies: ["NYCExplorerCore"]
        ),
    ]
)
