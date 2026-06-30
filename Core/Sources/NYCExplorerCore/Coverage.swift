import Foundation

/// A route's net contribution to coverage (R2.4): the set of SegmentIDs it covers after
/// manual overrides are applied. Coverage cares only about WHICH blocks, not their order
/// or geometry, so this is a set, not a path.
public struct RouteContribution: Equatable, Sendable {
    /// SegmentIDs produced by routing the waypoints.
    public var routedSegmentIDs: [SegmentID]
    /// Blocks the user manually toggled ON (added) via the segment-toggle edit.
    public var addedSegmentIDs: Set<SegmentID>
    /// Blocks the user manually toggled OFF (removed) from the routed set.
    public var removedSegmentIDs: Set<SegmentID>

    public init(routedSegmentIDs: [SegmentID] = [],
                added: Set<SegmentID> = [],
                removed: Set<SegmentID> = []) {
        self.routedSegmentIDs = routedSegmentIDs
        self.addedSegmentIDs = added
        self.removedSegmentIDs = removed
    }

    /// The blocks this route actually covers: routed ∪ added, minus removed.
    public var netSegmentIDs: Set<SegmentID> {
        Set(routedSegmentIDs).union(addedSegmentIDs).subtracting(removedSegmentIDs)
    }
}

/// Coverage derived from the user's routes via a per-segment reference count (R1.2): a
/// block is covered while at least one route contributes it. All mutations go through a
/// single net-contribution diff (R2.4), which makes save, delete and edit the same
/// operation and fixes the whole class of "deleting one route un-covers a shared block"
/// bugs.
public struct CoverageModel: Equatable, Sendable {
    /// SegmentID -> reference count. By construction it only ever holds counts > 0, so its
    /// keys ARE the covered set.
    public private(set) var counts: [SegmentID: Int]

    public init() { self.counts = [:] }

    public init(counts: [SegmentID: Int]) {
        self.counts = counts.filter { $0.value > 0 }
    }

    public func isCovered(_ id: SegmentID) -> Bool { (counts[id] ?? 0) > 0 }

    public var coveredSegmentIDs: Set<SegmentID> { Set(counts.keys) }

    public var coveredCount: Int { counts.count }

    /// The one true coverage mutation: decrement blocks in `old` but not `new`, increment
    /// blocks in `new` but not `old`. Everything else is expressed in terms of this.
    public mutating func apply(old: Set<SegmentID>, new: Set<SegmentID>) {
        for id in old.subtracting(new) { decrement(id) }
        for id in new.subtracting(old) { increment(id) }
    }

    /// save = diff(empty, new): increment counts for the new route's blocks.
    public mutating func save(_ contribution: RouteContribution) {
        apply(old: [], new: contribution.netSegmentIDs)
    }

    /// delete = diff(old, empty): decrement counts for the deleted route's blocks.
    public mutating func delete(_ contribution: RouteContribution) {
        apply(old: contribution.netSegmentIDs, new: [])
    }

    /// edit = diff(old, new): the net change between a route's old and new contribution.
    public mutating func edit(from old: RouteContribution, to new: RouteContribution) {
        apply(old: old.netSegmentIDs, new: new.netSegmentIDs)
    }

    private mutating func increment(_ id: SegmentID) {
        counts[id, default: 0] += 1
    }

    private mutating func decrement(_ id: SegmentID) {
        guard let value = counts[id] else { return }
        if value <= 1 { counts.removeValue(forKey: id) } else { counts[id] = value - 1 }
    }
}
