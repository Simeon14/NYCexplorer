import Observation
import NYCExplorerCore

public enum RouteEditorError: Error, Equatable, Sendable {
    /// The tap was more than the snap tolerance from any street (R2.2 rejection).
    case tapNotOnStreet
    /// A* could not connect the waypoints (R1.5 no-route).
    case noRouteFound
}

/// The state machine behind both input methods and the editor. It owns the working set of
/// snapped waypoints and manual overrides, recomputes the routed segments through Core's A*,
/// and hands back a `RouteContribution` for the app to persist. It holds NO SwiftData and no
/// view types, so it builds headlessly and is the same on iOS and macOS.
@Observable
public final class RouteEditorModel {
    public enum Mode: Equatable, Sendable { case tapWaypoints, originDestination }

    public let store: StreetGraphStore
    public var mode: Mode = .tapWaypoints
    public var maxSnapMeters: Double = 50

    /// Snapped waypoints (the data needed to re-route on edit, R1.3). Tap at each TURN.
    public private(set) var waypoints: [SnapResult] = []
    /// SegmentIDs A* produced across the waypoints.
    public private(set) var routedSegmentIDs: [SegmentID] = []
    /// Manual per-block overrides (R2.4).
    public private(set) var addedSegmentIDs: Set<SegmentID> = []
    public private(set) var removedSegmentIDs: Set<SegmentID> = []

    public private(set) var lastError: RouteEditorError?

    public init(store: StreetGraphStore) { self.store = store }

    /// The blocks the map should draw as the in-progress route: routed ∪ added − removed.
    public var proposedSegmentIDs: Set<SegmentID> {
        Set(routedSegmentIDs).union(addedSegmentIDs).subtracting(removedSegmentIDs)
    }

    public var waypointCoordinates: [Coordinate] { waypoints.map(\.point) }
    public var hasProposal: Bool { !proposedSegmentIDs.isEmpty }

    @discardableResult
    public func appendWaypoint(at coordinate: Coordinate) -> Bool {
        guard let snap = snapOrReportError(coordinate) else { return false }
        waypoints.append(snap)
        recompute()
        return true
    }

    public func insertWaypoint(at index: Int, coordinate: Coordinate) {
        guard let snap = snapOrReportError(coordinate) else { return }
        waypoints.insert(snap, at: min(max(index, 0), waypoints.count))
        recompute()
    }

    public func moveWaypoint(_ index: Int, to coordinate: Coordinate) {
        guard waypoints.indices.contains(index), let snap = snapOrReportError(coordinate) else { return }
        waypoints[index] = snap
        recompute()
    }

    public func removeWaypoint(at index: Int) {
        guard waypoints.indices.contains(index) else { return }
        waypoints.remove(at: index)
        recompute()
    }

    /// "Toggle this block" (R2.4): hit-test the nearest segment and flip its membership in
    /// this route's coverage, layering correctly over the routed set and prior overrides.
    public func toggleSegment(at coordinate: Coordinate) {
        guard let snap = snapOrReportError(coordinate) else { return }
        let id = snap.segmentID
        if removedSegmentIDs.contains(id) {
            removedSegmentIDs.remove(id)            // restore a routed block we'd removed
        } else if addedSegmentIDs.contains(id) {
            addedSegmentIDs.remove(id)              // undo a manual addition
        } else if routedSegmentIDs.contains(id) {
            removedSegmentIDs.insert(id)            // carve a block out of the route
        } else {
            addedSegmentIDs.insert(id)              // hand-add an off-route block
        }
    }

    public func reset() {
        waypoints = []
        routedSegmentIDs = []
        addedSegmentIDs = []
        removedSegmentIDs = []
        lastError = nil
    }

    /// Re-open a saved route in the editor (Phase 2 edit, possible because waypoints persist).
    public func load(waypoints: [SnapResult], added: Set<SegmentID>, removed: Set<SegmentID>) {
        self.waypoints = waypoints
        self.addedSegmentIDs = added
        self.removedSegmentIDs = removed
        recompute()
    }

    public func makeContribution() -> RouteContribution {
        RouteContribution(routedSegmentIDs: routedSegmentIDs,
                          added: addedSegmentIDs,
                          removed: removedSegmentIDs)
    }

    // MARK: - Internals

    private func snapOrReportError(_ coordinate: Coordinate) -> SnapResult? {
        guard let snap = store.nearestSegment(to: coordinate, maxDistanceMeters: maxSnapMeters) else {
            lastError = .tapNotOnStreet
            return nil
        }
        lastError = nil
        return snap
    }

    private func recompute() {
        lastError = nil
        guard waypoints.count >= 2 else {
            routedSegmentIDs = waypoints.first.map { [$0.segmentID] } ?? []
            return
        }
        do {
            routedSegmentIDs = try store.route(through: waypoints)
        } catch {
            routedSegmentIDs = []
            lastError = .noRouteFound
        }
    }
}
