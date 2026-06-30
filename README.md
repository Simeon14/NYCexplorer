# NYCExplorer

A personal app for iPhone and native macOS that tracks which Manhattan streets you've
travelled, so the streets you've covered build up on a map over time. Routes are entered
manually — tap at each turn and A\* fills the straight runs, or enter an origin/destination —
and every route stays editable.

This repository implements [`plan_v3.txt`](plan_v3.txt). The key architectural insight from
the plan drives everything: **routing runs over our own bundled street graph, so a computed
route is already an ordered list of our block-segments.** Both input methods produce covered
segments directly — there is no separate map-matching step, and the street graph is the
single source of truth for rendering, snapping, routing, and coverage.

## Repository layout

```
plan_v3.txt                     The design this repo implements.
tools/                          Phase 0: the offline LION → SQLite pipeline (build-time only).
  build_street_db.py              LION → manhattan_streets.sqlite (filters, graph, R2.9 blob; incl. Central Park paths).
  make_synthetic_lion.py          Known-answer synthetic fixture for offline / CI builds.
  fetch_subway_stations.py        MTA subway stations → subway_stations.json.
  requirements.txt · README.md
Resources/
  manhattan_streets.sqlite        The bundled street graph (built from real LION; ~2 MB, 13,333 segments).
  subway_stations.json            153 Manhattan subway stations (name, lines, coordinate).
  AppIcon.icns                    The app icon (built from the logo).
Core/                           Swift package — builds & unit-tests headlessly (no Xcode).
  Sources/NYCExplorerCore/        Pure logic: geometry blob, graph load, snapping, A*, coverage.
  Sources/NYCExplorerMapKit/      SwiftUI + MapKit layer: the map bridge + @Observable editor.
  Tests/NYCExplorerCoreTests/     25 tests (swift-testing): blob round-trip, routing, coverage, real DB.
App/                            The Xcode multiplatform app (the thin SwiftData shell).
  project.yml                     XcodeGen spec (true-native iOS + macOS, no Catalyst).
  NYCExplorer.xcodeproj           Generated project (regenerate with scripts/generate_xcodeproj.sh).
  NYCExplorer/                    @main App, SwiftData model, screens.
scripts/generate_xcodeproj.sh   Re-generate the Xcode project from project.yml.
```

### Why the split

The entire algorithmic heart lives in **`NYCExplorerCore`**, a plain Swift package with no
SwiftUI/MapKit/SwiftData. That keeps it buildable and unit-testable from the command line
(`swift test`) and is the cleanest place for the parts that must be correct: the R2.9 blob
codec, A\* routing with mid-segment splitting, and the reference-counted coverage diff. The
**`NYCExplorerMapKit`** target adds the MapKit bridge and the `@Observable` input/editing
view-model (still no SwiftData, so it also builds headlessly). The **App** target is then a
thin shell: SwiftData persistence (`@Model`), `@main`, and the SwiftUI screens.

## How the plan maps to the code

| Plan item | Where |
|---|---|
| Phase 0 pipeline, R2.1/R2.3/R2.5 filters, R2.9 blob, R*Tree, streetDataVersion | `tools/build_street_db.py` |
| R1.1 SegmentID is the edge + coverage key | `Segment.swift`, pipeline dedupe |
| R2.9 geometry blob (LE, uint32 count, Float64 lon/lat lon-first) | `GeometryBlob.swift` ↔ `encode_geometry_blob()` |
| Bundled SQLite load (GRDB, read-only) + R*Tree snapping | `StreetDatabase.swift`, `SpatialIndex.swift` |
| R2.2 snap to nearest *segment*, mid-segment waypoint split | `StreetGraphStore.nearestSegment`, `Routing.swift` |
| A\* (cost = length_m, geodesic heuristic), R1.5 no-route | `Routing.swift` |
| R2.8 true-intersection node index (degree ≠ 2) | `StreetGraphStore.init` |
| R1.2 / R2.4 reference-counted coverage, net-contribution diff | `Coverage.swift` |
| R2.7 normalized calendar day | `CalendarDay.swift` |
| R1.9 true-native map bridge, one `#if os()` gesture split | `CoverageMapView.swift` |
| R2-polish two overlays, covered stroke ≥ uncovered, on top | `CoverageMapView.swift`, `RenderStyle.swift` |
| Tap-waypoint + origin/destination + editing + manual toggle | `RouteEditorModel.swift`, `MapScreen.swift`, `AddressSearchView.swift` |
| R1.3 persist waypoints (geometry derived, not stored) | `PersistentRoute.swift` |
| Phase 3 history list with edit/delete | `RouteHistoryView.swift` |

## Build & run

### 1. The street database (Phase 0) — already built

`Resources/manhattan_streets.sqlite` is committed. To rebuild from live LION:

```bash
python3 -m pip install -r tools/requirements.txt
python3 tools/build_street_db.py --source arcgis -o Resources/manhattan_streets.sqlite
```

(See [`tools/README.md`](tools/README.md), including the fully offline synthetic build.)

### 2. The core (no Xcode needed)

```bash
cd Core
swift build      # compiles NYCExplorerCore + NYCExplorerMapKit
swift test       # runs the 25-test suite
```

### 3a. The native macOS app — no Xcode required

A full native-macOS build lives in `Core/Sources/NYCExplorerDemo` (target `NYCExplorerDemo`).
It reuses the tested Core engine + the MapKit UI layer and replaces SwiftData with plain
JSON persistence (`RouteFile`), so the complete experience — saved routes that persist, the
history sidebar with edit/delete, tap-at-each-turn + origin/destination entry, editing, and
per-route dates — builds and runs with only the Command Line Tools:

```bash
cd Core && swift build -c release --product NYCExplorerDemo
# bundle it into an .app and install:
../scripts/install_macos_app.sh        # builds, bundles, signs, installs to /Applications
```

Routes are stored at `~/Library/Application Support/NYCExplorer/routes.json`. (The only thing
this build can't do is run on iOS — that needs Xcode, below.)

### 3b. The iOS / SwiftData app — requires Xcode

```bash
open App/NYCExplorer.xcodeproj
```

Select the **NYCExplorer** scheme and run on an iOS 17+ simulator/device or as a native
macOS 14+ app (this variant uses SwiftData for persistence). If you change `App/project.yml`,
regenerate with `scripts/generate_xcodeproj.sh`.

## Verification status

Everything that can be verified without Xcode **has been**, on real data:

- ✅ **Phase 0 pipeline** runs on live LION: 36,421 → 13,110 main-island segments; **all
  Phase 0 spot-checks pass** (Park Ave once/not doubled, both Central Park drives, an in-grid
  viaduct, `EAST 9 STREET`; FDR Drive / West Side Highway / Marble Hill absent; SegmentIDs
  unique). The synthetic fixture passes the same hard checks offline.
- ✅ **`swift build`** compiles `NYCExplorerCore` (strict Swift 6) and `NYCExplorerMapKit`
  (the MapKit bridge + `@Observable` view-model).
- ✅ **`swift test` — 25/25 pass**, covering plan verification items 2–4:
  - geometry blob round-trip **and** a byte-for-byte golden-bytes check against the Python
    writer (R2.9);
  - A\* routing (exact ordered segments, mid-segment splitting, route-through-waypoints,
    mid-block snap accept/reject per R2.2, disconnected → no-route per R1.5, R2.8 node index);
  - reference-counted coverage diffs (overlapping routes, delete keeps shared blocks, edit
    only orphans un-covered — R2.4);
  - loading the **real** `manhattan_streets.sqlite` (GRDB + R*Tree) and routing Times Square →
    Union Square in ~0.18 s.
- ✅ **`App/NYCExplorer.xcodeproj`** generates and validates (true-native iOS + macOS,
  `SUPPORTS_MACCATALYST = NO`, both package products linked, the DB bundled as a resource).

What needs Xcode (not available in the build environment used here, only Command Line Tools):
**compiling and running the App target.** SwiftData's `@Model` macro and the iOS SDK ship
only with full Xcode. The app's source is written against the same patterns verified in
`NYCExplorerMapKit`, but it has not been compiled — open it in Xcode to build and run.

## Dependencies

- **App / Core:** SwiftUI, MapKit, SwiftData (first-party) + [GRDB.swift](https://github.com/groue/GRDB.swift) via SPM.
- **Phase 0 tooling:** Python 3 + `pyproj` (dev-time only).
