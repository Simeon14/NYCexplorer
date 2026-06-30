import SwiftUI
import MapKit
import NYCExplorerCore

#if os(macOS)
import AppKit
public typealias PlatformGestureRecognizer = NSGestureRecognizer
#else
import UIKit
public typealias PlatformGestureRecognizer = UIGestureRecognizer
#endif

/// MKMapView that calls `onLayout` whenever it lays out. We need this because the initial
/// rotation must be applied once the view actually has a size, and MapKit does NOT fire a
/// visible-region change when only the view's pixel size changes (the map region is "the
/// same"), so a region-change delegate alone misses that first sizing.
final class LayoutReportingMapView: MKMapView {
    var onLayout: (() -> Void)?
    #if os(macOS)
    // setFrameSize is the reliable macOS resize hook — layout() can fire only while bounds are
    // still zero, which is why the initial rotation needs this instead.
    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { onLayout?() }
    }
    #else
    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
    #endif
}

/// The map. An MKMapView bridged into SwiftUI as a true-native view on each platform
/// (NSViewRepresentable on macOS, UIViewRepresentable on iOS — plan item 9). It draws two
/// MKMultiPolyline overlays — the faint full street set underneath and the bright covered
/// set on top with a wider stroke (R2-polish) — plus the dashed proposed route and the
/// waypoint markers, and forwards taps (snapped back to coordinates) to `onTap`.
public struct CoverageMapView {
    public var store: StreetGraphStore
    public var coveredSegmentIDs: Set<SegmentID>
    public var proposedSegmentIDs: Set<SegmentID>
    public var waypoints: [Coordinate]
    public var stations: [SubwayStation]
    public var style: RenderStyle
    public var initialRegion: MKCoordinateRegion?
    public var initialHeading: CLLocationDirection
    public var onTap: (Coordinate) -> Void

    public init(store: StreetGraphStore,
                coveredSegmentIDs: Set<SegmentID>,
                proposedSegmentIDs: Set<SegmentID> = [],
                waypoints: [Coordinate] = [],
                stations: [SubwayStation] = [],
                style: RenderStyle = .standard,
                initialRegion: MKCoordinateRegion? = nil,
                initialHeading: CLLocationDirection = MapGeometry.manhattanGridHeading,
                onTap: @escaping (Coordinate) -> Void) {
        self.store = store
        self.coveredSegmentIDs = coveredSegmentIDs
        self.proposedSegmentIDs = proposedSegmentIDs
        self.waypoints = waypoints
        self.stations = stations
        self.style = style
        self.initialRegion = initialRegion
        self.initialHeading = initialHeading
        self.onTap = onTap
    }

    // The only platform fork is the gesture-recognizer type; everything else is shared.
    fileprivate func makeMapView(_ coordinator: Coordinator) -> MKMapView {
        let mapView = LayoutReportingMapView()
        mapView.delegate = coordinator
        coordinator.mapView = mapView
        mapView.onLayout = { [coordinator] in
            coordinator.applyInitialHeadingIfNeeded()
            coordinator.updateStationVisibility()
        }
        mapView.setRegion(initialRegion ?? MapGeometry.region(for: store), animated: false)
        mapView.pointOfInterestFilter = .excludingAll

        #if os(macOS)
        let recognizer = NSClickGestureRecognizer(target: coordinator,
                                                  action: #selector(Coordinator.handleTap(_:)))
        #else
        let recognizer = UITapGestureRecognizer(target: coordinator,
                                                action: #selector(Coordinator.handleTap(_:)))
        #endif
        mapView.addGestureRecognizer(recognizer)

        coordinator.installUncoveredOverlay()
        coordinator.installStations()
        coordinator.applyInitialHeadingIfNeeded()
        coordinator.refresh()
        return mapView
    }

    fileprivate func sync(_ mapView: MKMapView, _ coordinator: Coordinator) {
        coordinator.parent = self
        coordinator.refresh()
    }

    public func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// Holds the long-lived MapKit objects and bridges delegate callbacks + taps.
    public final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: CoverageMapView
        weak var mapView: MKMapView?

        private var uncoveredOverlay: MKMultiPolyline?
        private var coveredOverlay: MKMultiPolyline?
        private var proposedOverlay: MKMultiPolyline?
        private var waypointAnnotations: [MKPointAnnotation] = []
        private var stationAnnotations: [StationAnnotation] = []
        private var stationsVisible = false
        private var stationImageCache: [String: PlatformImage] = [:]
        private var didApplyInitialHeading = false

        /// Station dots appear only once the map is zoomed in to roughly block level, where a
        /// dot sits within a street. This is the max meters-per-point at which they show;
        /// smaller = more zoomed in (so a larger value makes them appear slightly earlier).
        static let stationVisibilityMaxMetersPerPoint: Double = 0.95

        init(_ parent: CoverageMapView) { self.parent = parent }

        /// The full street set is large and static, so it is built exactly once and never
        /// rebuilt on coverage changes (only the covered/proposed overlays churn).
        func installUncoveredOverlay() {
            guard let mapView, uncoveredOverlay == nil else { return }
            let overlay = MapGeometry.multiPolyline(for: parent.store.segments.keys, in: parent.store)
            uncoveredOverlay = overlay
            mapView.addOverlay(overlay, level: .aboveRoads)
        }

        /// Subway stations are static reference markers — built once, non-interactive, and
        /// only attached to the map while zoomed in past the visibility threshold.
        func installStations() {
            guard stationAnnotations.isEmpty, !parent.stations.isEmpty else { return }
            stationAnnotations = parent.stations.map(StationAnnotation.init)
            updateStationVisibility()
        }

        /// Rotate to the initial heading once the map has a real size — deferred from
        /// makeMapView (where bounds can still be zero) so the rotation actually sticks. Runs
        /// only once, so it never fights the user's own rotation afterwards.
        func applyInitialHeadingIfNeeded() {
            guard let mapView, !didApplyInitialHeading,
                  mapView.bounds.width > 0, parent.initialHeading != 0 else { return }
            didApplyInitialHeading = true
            let current = mapView.camera
            let camera = MKMapCamera(lookingAtCenter: current.centerCoordinate,
                                     fromDistance: current.centerCoordinateDistance,
                                     pitch: current.pitch,
                                     heading: parent.initialHeading)
            mapView.setCamera(camera, animated: false)
        }

        /// Show/hide the station dots based on the current zoom (called on every region change).
        func updateStationVisibility() {
            guard let mapView, !stationAnnotations.isEmpty else { return }
            let shouldShow = metersPerPoint(mapView) <= Self.stationVisibilityMaxMetersPerPoint
            if shouldShow, !stationsVisible {
                mapView.addAnnotations(stationAnnotations)
                stationsVisible = true
            } else if !shouldShow, stationsVisible {
                mapView.removeAnnotations(stationAnnotations)
                stationsVisible = false
            }
        }

        /// Meters of real world per screen point at the current zoom (smaller = more zoomed in).
        /// Measured from two points across the map center, so it is correct even when the map
        /// is rotated.
        private func metersPerPoint(_ mapView: MKMapView) -> Double {
            guard mapView.bounds.width > 0 else { return .greatestFiniteMagnitude }
            let mid = CGPoint(x: mapView.bounds.midX, y: mapView.bounds.midY)
            let right = CGPoint(x: mid.x + 100, y: mid.y)
            let a = MKMapPoint(mapView.convert(mid, toCoordinateFrom: mapView))
            let b = MKMapPoint(mapView.convert(right, toCoordinateFrom: mapView))
            return a.distance(to: b) / 100.0
        }

        func refresh() {
            guard let mapView else { return }

            // Covered overlay, rebuilt on change and added AFTER uncovered so it draws above.
            if let existing = coveredOverlay { mapView.removeOverlay(existing) }
            let covered = MapGeometry.multiPolyline(for: parent.coveredSegmentIDs, in: parent.store)
            coveredOverlay = covered
            mapView.addOverlay(covered, level: .aboveRoads)

            // Proposed route (only the not-yet-covered part), dashed, on the very top.
            if let existing = proposedOverlay { mapView.removeOverlay(existing) }
            let proposedOnly = parent.proposedSegmentIDs.subtracting(parent.coveredSegmentIDs)
            let proposed = MapGeometry.multiPolyline(for: proposedOnly, in: parent.store)
            proposedOverlay = proposed
            mapView.addOverlay(proposed, level: .aboveRoads)

            // Waypoint markers.
            mapView.removeAnnotations(waypointAnnotations)
            waypointAnnotations = parent.waypoints.map { coordinate in
                let annotation = MKPointAnnotation()
                annotation.coordinate = coordinate.clLocationCoordinate
                return annotation
            }
            mapView.addAnnotations(waypointAnnotations)
        }

        public func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let multi = overlay as? MKMultiPolyline else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let renderer = MKMultiPolylineRenderer(multiPolyline: multi)
            let style = parent.style
            if overlay === coveredOverlay {
                renderer.strokeColor = style.coveredColor.platform
                renderer.lineWidth = style.coveredWidth
            } else if overlay === proposedOverlay {
                renderer.strokeColor = style.proposedColor.platform
                renderer.lineWidth = style.proposedWidth
                renderer.lineDashPattern = [2, 6]
            } else {
                renderer.strokeColor = style.uncoveredColor.platform
                renderer.lineWidth = style.uncoveredWidth
            }
            renderer.lineCap = .round
            renderer.lineJoin = .round
            return renderer
        }

        public func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            // Subway stations: a little colored circle, non-interactive, no callout.
            if let station = annotation as? StationAnnotation {
                let id = "subway"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: id)
                    ?? MKAnnotationView(annotation: annotation, reuseIdentifier: id)
                view.annotation = annotation
                let image = stationImageCache[station.cacheKey]
                    ?? StationIcon.image(colorHexes: station.colorHexes)
                stationImageCache[station.cacheKey] = image
                view.image = image
                view.isEnabled = false              // clicks pass through to add waypoints
                view.canShowCallout = false
                view.displayPriority = .required    // show every station
                view.collisionMode = .circle
                return view
            }

            guard annotation is MKPointAnnotation else { return nil }
            let id = "waypoint"
            let view = (mapView.dequeueReusableAnnotationView(withIdentifier: id) as? MKMarkerAnnotationView)
                ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: id)
            view.annotation = annotation
            view.markerTintColor = parent.style.waypointTint.platform
            view.glyphImage = nil
            view.displayPriority = .required
            return view
        }

        public func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            applyInitialHeadingIfNeeded()
            updateStationVisibility()
        }

        @objc func handleTap(_ recognizer: PlatformGestureRecognizer) {
            guard let mapView else { return }
            let point = recognizer.location(in: mapView)
            let coordinate = mapView.convert(point, toCoordinateFrom: mapView)
            parent.onTap(coordinate.coordinate)
        }
    }
}

#if os(macOS)
extension CoverageMapView: NSViewRepresentable {
    public func makeNSView(context: Context) -> MKMapView { makeMapView(context.coordinator) }
    public func updateNSView(_ nsView: MKMapView, context: Context) { sync(nsView, context.coordinator) }
}
#else
extension CoverageMapView: UIViewRepresentable {
    public func makeUIView(context: Context) -> MKMapView { makeMapView(context.coordinator) }
    public func updateUIView(_ uiView: MKMapView, context: Context) { sync(uiView, context.coordinator) }
}
#endif
