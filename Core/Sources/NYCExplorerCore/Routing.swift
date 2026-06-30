import Foundation

public enum RoutingError: Error, Equatable {
    /// A* could not connect the two waypoints (e.g. across a disconnected pair). The UI
    /// then offers the add-waypoint / manual-toggle fallback (R1.5).
    case noPathFound
    /// A waypoint's segment is not present in the graph (should not happen in practice).
    case unknownSegment(SegmentID)
}

extension StreetGraphStore {
    /// Route one leg between two snapped waypoints, returning the ordered SegmentIDs the
    /// leg traverses. Mid-segment waypoints split their segment with a temporary node
    /// connected to the segment's two endpoints (partial-length edges), so a leg starts
    /// and ends exactly where tapped (R2.2). Every traversed block is reported, since a
    /// segment a leg passes through is covered block-level and undirected.
    public func route(from start: SnapResult, to goal: SnapResult) throws -> [SegmentID] {
        guard let startSeg = segments[start.segmentID] else { throw RoutingError.unknownSegment(start.segmentID) }
        guard let goalSeg = segments[goal.segmentID] else { throw RoutingError.unknownSegment(goal.segmentID) }

        // Search nodes: the real graph nodes plus two synthetic endpoints.
        enum SearchNode: Hashable {
            case real(NodeID)
            case start
            case goal
        }

        let goalPoint = goal.point
        func coordinate(_ n: SearchNode) -> Coordinate {
            switch n {
            case .real(let id): return nodeCoords[id] ?? goalPoint
            case .start: return start.point
            case .goal: return goalPoint
            }
        }
        func heuristic(_ n: SearchNode) -> Double { Geo.meters(coordinate(n), goalPoint) }

        // Edges into `.goal`, attached to the two endpoints of the goal segment.
        let goalLen = goalSeg.lengthM
        let goalFromCost = goal.fraction * goalLen          // endpoint == goalSeg.fromNode
        let goalToCost = (1 - goal.fraction) * goalLen       // endpoint == goalSeg.toNode

        func neighbors(_ n: SearchNode) -> [(node: SearchNode, cost: Double, segment: SegmentID)] {
            switch n {
            case .start:
                var out: [(SearchNode, Double, SegmentID)] = []
                let len = startSeg.lengthM
                out.append((.real(startSeg.fromNode), start.fraction * len, start.segmentID))
                out.append((.real(startSeg.toNode), (1 - start.fraction) * len, start.segmentID))
                // Start and goal on the same block: a direct partial edge between them.
                if start.segmentID == goal.segmentID {
                    out.append((.goal, abs(start.fraction - goal.fraction) * len, start.segmentID))
                }
                return out.map { (node: $0.0, cost: $0.1, segment: $0.2) }
            case .goal:
                return []
            case .real(let id):
                var out: [(SearchNode, Double, SegmentID)] = (adjacency[id] ?? []).map {
                    (.real($0.to), $0.cost, $0.segmentID)
                }
                if id == goalSeg.fromNode { out.append((.goal, goalFromCost, goal.segmentID)) }
                if id == goalSeg.toNode { out.append((.goal, goalToCost, goal.segmentID)) }
                return out.map { (node: $0.0, cost: $0.1, segment: $0.2) }
            }
        }

        // A* with a lazy-deletion binary heap.
        var gScore: [SearchNode: Double] = [.start: 0]
        var cameFrom: [SearchNode: (node: SearchNode, segment: SegmentID)] = [:]
        var closed = Set<SearchNode>()
        var frontier = Heap<(priority: Double, node: SearchNode)> { $0.priority < $1.priority }
        frontier.push((heuristic(.start), .start))

        while let current = frontier.pop() {
            let node = current.node
            if node == .goal { break }
            if closed.contains(node) { continue }   // stale heap entry
            closed.insert(node)
            let g = gScore[node] ?? .greatestFiniteMagnitude
            for edge in neighbors(node) where !closed.contains(edge.node) {
                let tentative = g + edge.cost
                if tentative < (gScore[edge.node] ?? .greatestFiniteMagnitude) {
                    gScore[edge.node] = tentative
                    cameFrom[edge.node] = (node, edge.segment)
                    frontier.push((tentative + heuristic(edge.node), edge.node))
                }
            }
        }

        guard gScore[.goal] != nil else { throw RoutingError.noPathFound }

        // Reconstruct the SegmentID sequence start->goal, collapsing consecutive repeats
        // (a partial end block can equal the adjacent full block).
        var segmentsReversed: [SegmentID] = []
        var cursor: SearchNode = .goal
        while let step = cameFrom[cursor] {
            if segmentsReversed.last != step.segment { segmentsReversed.append(step.segment) }
            cursor = step.node
        }
        return segmentsReversed.reversed()
    }

    /// Route through an ordered list of snapped waypoints — the expected input is a tap at
    /// each turn, with A* filling the straight runs between them (R2-polish). SegmentIDs are
    /// concatenated with consecutive duplicates collapsed across leg joins.
    public func route(through waypoints: [SnapResult]) throws -> [SegmentID] {
        guard waypoints.count >= 2 else {
            return waypoints.first.map { [$0.segmentID] } ?? []
        }
        var result: [SegmentID] = []
        for i in 0..<(waypoints.count - 1) {
            let leg = try route(from: waypoints[i], to: waypoints[i + 1])
            for id in leg where result.last != id { result.append(id) }
        }
        return result
    }

    /// Convenience: snap both coordinates then route. Throws `noPathFound` if either tap
    /// is not on a street (treated as no usable route for the caller's no-route handling).
    public func route(fromCoordinate from: Coordinate, toCoordinate to: Coordinate,
                      maxSnapMeters: Double = 50) throws -> [SegmentID] {
        guard let a = nearestSegment(to: from, maxDistanceMeters: maxSnapMeters),
              let b = nearestSegment(to: to, maxDistanceMeters: maxSnapMeters) else {
            throw RoutingError.noPathFound
        }
        return try route(from: a, to: b)
    }
}

/// A minimal binary min-heap with lazy deletion, sufficient for A* over the street graph.
struct Heap<Element> {
    private var storage: [Element] = []
    private let isHigherPriority: (Element, Element) -> Bool

    init(isHigherPriority: @escaping (Element, Element) -> Bool) {
        self.isHigherPriority = isHigherPriority
    }

    var isEmpty: Bool { storage.isEmpty }

    mutating func push(_ element: Element) {
        storage.append(element)
        siftUp(from: storage.count - 1)
    }

    mutating func pop() -> Element? {
        guard !storage.isEmpty else { return nil }
        storage.swapAt(0, storage.count - 1)
        let element = storage.removeLast()
        if !storage.isEmpty { siftDown(from: 0) }
        return element
    }

    private mutating func siftUp(from index: Int) {
        var child = index
        var parent = (child - 1) / 2
        while child > 0 && isHigherPriority(storage[child], storage[parent]) {
            storage.swapAt(child, parent)
            child = parent
            parent = (child - 1) / 2
        }
    }

    private mutating func siftDown(from index: Int) {
        var parent = index
        let count = storage.count
        while true {
            let left = parent * 2 + 1
            let right = parent * 2 + 2
            var candidate = parent
            if left < count && isHigherPriority(storage[left], storage[candidate]) { candidate = left }
            if right < count && isHigherPriority(storage[right], storage[candidate]) { candidate = right }
            if candidate == parent { return }
            storage.swapAt(parent, candidate)
            parent = candidate
        }
    }
}
