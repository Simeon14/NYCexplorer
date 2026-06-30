import Foundation

/// Codec for the pinned on-disk geometry blob layout (R2.9).
///
/// Layout (must stay byte-identical to `tools/build_street_db.py`):
///   - little-endian throughout
///   - `uint32` vertexCount prefix
///   - then `vertexCount × (Float64 lon, Float64 lat)` — **LON FIRST**
///
/// The Python writer and this Swift reader are the two ends of that contract; the
/// round-trip test (`GeometryBlobTests`) pins the exact bytes so they cannot drift.
public enum GeometryBlob {
    public enum DecodeError: Error, Equatable {
        case truncatedHeader(byteCount: Int)
        case truncatedBody(expectedVertices: Int, byteCount: Int)
    }

    /// Decode a blob into oriented vertices (fromNode -> toNode).
    public static func decode(_ data: Data) throws -> [Coordinate] {
        guard data.count >= 4 else { throw DecodeError.truncatedHeader(byteCount: data.count) }
        // Copy into a contiguous buffer so unaligned 8-byte loads are always safe.
        return try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> [Coordinate] in
            let count = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 0, as: UInt32.self)))
            let needed = 4 + count * 16
            guard data.count >= needed else {
                throw DecodeError.truncatedBody(expectedVertices: count, byteCount: data.count)
            }
            var coords = [Coordinate]()
            coords.reserveCapacity(count)
            var offset = 4
            for _ in 0..<count {
                let lonBits = UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt64.self))
                let latBits = UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: offset + 8, as: UInt64.self))
                coords.append(Coordinate(lon: Double(bitPattern: lonBits), lat: Double(bitPattern: latBits)))
                offset += 16
            }
            return coords
        }
    }

    /// Encode vertices into the R2.9 blob layout (used by tests and tooling).
    public static func encode(_ coords: [Coordinate]) -> Data {
        var data = Data(capacity: 4 + coords.count * 16)
        var count = UInt32(coords.count).littleEndian
        withUnsafeBytes(of: &count) { data.append(contentsOf: $0) }
        for c in coords {
            var lon = c.lon.bitPattern.littleEndian
            var lat = c.lat.bitPattern.littleEndian
            withUnsafeBytes(of: &lon) { data.append(contentsOf: $0) }
            withUnsafeBytes(of: &lat) { data.append(contentsOf: $0) }
        }
        return data
    }
}
