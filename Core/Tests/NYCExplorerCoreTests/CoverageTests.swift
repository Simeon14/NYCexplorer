import Testing
import NYCExplorerCore

/// Verification item 4: reference-counted coverage with net-contribution diffs (R2.4).
@Suite struct CoverageTests {

    @Test func saveThenDeleteRoundTrips() {
        var coverage = CoverageModel()
        let route = RouteContribution(routedSegmentIDs: [1, 2, 3])
        coverage.save(route)
        #expect(coverage.coveredSegmentIDs == [1, 2, 3])
        coverage.delete(route)
        #expect(coverage.coveredSegmentIDs.isEmpty)
    }

    /// Two routes share a block; deleting one must leave the shared block covered.
    @Test func overlappingRoutes_deletingOneKeepsSharedBlockCovered() {
        var coverage = CoverageModel()
        let a = RouteContribution(routedSegmentIDs: [1, 2, 3])
        let b = RouteContribution(routedSegmentIDs: [3, 4, 5])
        coverage.save(a)
        coverage.save(b)
        #expect(coverage.counts[3] == 2)        // shared block referenced twice

        coverage.delete(a)
        #expect(!coverage.isCovered(1))         // block only in A goes uncovered
        #expect(!coverage.isCovered(2))
        #expect(coverage.isCovered(3))          // shared block stays covered via B
        #expect(coverage.isCovered(4))
        #expect(coverage.isCovered(5))
    }

    /// Editing a route to drop a leg only un-covers blocks not otherwise covered.
    @Test func editDropsLeg_onlyOrphanedBlocksGoUncovered() {
        var coverage = CoverageModel()
        let other = RouteContribution(routedSegmentIDs: [12])       // independently covers 12
        let original = RouteContribution(routedSegmentIDs: [10, 11, 12])
        coverage.save(other)
        coverage.save(original)

        let edited = RouteContribution(routedSegmentIDs: [10])      // drop the 11/12 leg
        coverage.edit(from: original, to: edited)

        #expect(coverage.isCovered(10))         // kept leg stays covered
        #expect(!coverage.isCovered(11))        // orphaned block goes uncovered
        #expect(coverage.isCovered(12))         // still covered by the other route
    }

    @Test func manualOverridesAppliedToNetSet() {
        // Routed 1,2,3; user toggles 2 OFF and toggles 99 ON.
        let contribution = RouteContribution(routedSegmentIDs: [1, 2, 3],
                                             added: [99], removed: [2])
        #expect(contribution.netSegmentIDs == [1, 3, 99])

        var coverage = CoverageModel()
        coverage.save(contribution)
        #expect(coverage.coveredSegmentIDs == [1, 3, 99])
        #expect(!coverage.isCovered(2))
    }

    @Test func editIsDiffOfNetContribution() {
        var coverage = CoverageModel()
        let original = RouteContribution(routedSegmentIDs: [1, 2, 3])
        coverage.save(original)
        let rerouted = RouteContribution(routedSegmentIDs: [3, 4, 5])
        coverage.edit(from: original, to: rerouted)
        #expect(coverage.coveredSegmentIDs == [3, 4, 5])
        #expect(coverage.counts[3] == 1)        // no double counting on the shared block
    }

    @Test func deletingUnknownRouteIsHarmless() {
        var coverage = CoverageModel()
        coverage.delete(RouteContribution(routedSegmentIDs: [7]))
        #expect(coverage.coveredSegmentIDs.isEmpty)
        #expect(!coverage.isCovered(7))
    }
}
