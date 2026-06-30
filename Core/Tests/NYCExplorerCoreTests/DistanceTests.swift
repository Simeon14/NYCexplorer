import Testing
import NYCExplorerCore

@Suite struct DistanceTests {
    @Test func metersToMiles() {
        #expect(abs(Distance.miles(fromMeters: Distance.metersPerMile) - 1.0) < 1e-9)
        #expect(abs(Distance.miles(fromMeters: 804.672) - 0.5) < 1e-9)
    }

    @Test func milesLabelFormatting() {
        #expect(Distance.milesLabel(fromMeters: Distance.metersPerMile) == "1.00 mi")
        #expect(Distance.milesLabel(fromMeters: 0) == "0.00 mi")
        #expect(Distance.milesLabel(fromMeters: 2414.016) == "1.50 mi")   // 1.5 mi
    }
}
