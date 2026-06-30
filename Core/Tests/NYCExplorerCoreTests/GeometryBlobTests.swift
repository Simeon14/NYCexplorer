import Testing
import Foundation
import NYCExplorerCore

/// Verification item 2: the geometry blob written by Python (`tools/build_street_db.py`)
/// and read by Swift agree byte-for-byte (R2.9 layout).
@Suite struct GeometryBlobTests {

    @Test func roundTrip() throws {
        let coords = [
            Coordinate(lon: -73.9680, lat: 40.7850),
            Coordinate(lon: -73.9690, lat: 40.7860),
            Coordinate(lon: -73.9705, lat: 40.7875),
        ]
        #expect(try GeometryBlob.decode(GeometryBlob.encode(coords)) == coords)
    }

    @Test func emptyRoundTrip() throws {
        #expect(try GeometryBlob.decode(GeometryBlob.encode([])) == [])
    }

    /// The golden bytes below were produced by the Python writer:
    ///   encode_geometry_blob([(-73.9680,40.7850),(-73.9690,40.7860),(-73.9705,40.7875)])
    /// Decoding them in Swift must reproduce the exact coordinates — this pins the
    /// cross-language R2.9 contract so the two ends cannot silently drift.
    @Test func decodesGoldenBytesFromPythonWriter() throws {
        let hex = "03000000cba145b6f37d52c014ae47e17a644440bc749318047e52c0f853e3a5" +
                  "9b644440273108ac1c7e52c0cdcccccccc644440"
        let coords = try GeometryBlob.decode(Data(hexString: hex))
        let expected = [
            Coordinate(lon: -73.9680, lat: 40.7850),
            Coordinate(lon: -73.9690, lat: 40.7860),
            Coordinate(lon: -73.9705, lat: 40.7875),
        ]
        #expect(coords.count == 3)
        for (got, want) in zip(coords, expected) {
            #expect(abs(got.lon - want.lon) < 1e-12)
            #expect(abs(got.lat - want.lat) < 1e-12)
        }
    }

    @Test func truncatedHeaderThrows() {
        #expect(throws: GeometryBlob.DecodeError.self) {
            try GeometryBlob.decode(Data([0x01, 0x02]))
        }
    }

    @Test func truncatedBodyThrows() {
        // Claims 5 vertices but carries no body.
        do {
            _ = try GeometryBlob.decode(Data([0x05, 0x00, 0x00, 0x00]))
            Issue.record("expected a truncatedBody error")
        } catch GeometryBlob.DecodeError.truncatedBody(let vertices, _) {
            #expect(vertices == 5)
        } catch {
            Issue.record("unexpected error \(error)")
        }
    }

    @Test func geodesicLengthIsSane() {
        // The ~150 m grid step should measure ~150 m (within 1 m).
        let a = Coordinate(lon: -73.98, lat: 40.78)
        let b = Coordinate(lon: -73.98 + TestGraph.dLon, lat: 40.78)
        #expect(abs(Geo.meters(a, b) - 150) < 1.0)
    }
}

extension Data {
    /// Parse a hex string into bytes (test helper for the golden-bytes pin).
    init(hexString: String) {
        var bytes = [UInt8]()
        bytes.reserveCapacity(hexString.count / 2)
        var index = hexString.startIndex
        while index < hexString.endIndex {
            let next = hexString.index(index, offsetBy: 2)
            bytes.append(UInt8(hexString[index..<next], radix: 16)!)
            index = next
        }
        self.init(bytes)
    }
}
