import Foundation

public enum NALUParser {
    /// Split an Annex-B byte stream into individual NALU payloads (without start codes).
    public static func splitAnnexB(_ data: Data) -> [Data] {
        var result: [Data] = []
        var i = data.startIndex
        var lastNALUStart: Int? = nil

        while i < data.endIndex - 2 {
            // 4-byte start code 00 00 00 01
            if i + 3 < data.endIndex
                && data[i] == 0 && data[i+1] == 0 && data[i+2] == 0 && data[i+3] == 1 {
                if let s = lastNALUStart { result.append(data.subdata(in: s..<i)) }
                lastNALUStart = i + 4
                i += 4
                continue
            }
            // 3-byte start code 00 00 01
            if data[i] == 0 && data[i+1] == 0 && data[i+2] == 1 {
                if let s = lastNALUStart { result.append(data.subdata(in: s..<i)) }
                lastNALUStart = i + 3
                i += 3
                continue
            }
            i += 1
        }
        if let s = lastNALUStart, s < data.endIndex {
            result.append(data.subdata(in: s..<data.endIndex))
        }
        return result
    }

    /// H.264 NALU type from the first byte (`nal_unit_type` is bits 0–4).
    public static func naluType(_ nalu: Data) -> UInt8 {
        guard let first = nalu.first else { return 0 }
        return first & 0x1F
    }

    /// Convert a single NALU from Annex-B (no start code) to AVCC by prepending a 4-byte big-endian length.
    public static func toAVCC(_ nalu: Data) -> Data {
        var out = Data(capacity: nalu.count + 4)
        var len = UInt32(nalu.count).bigEndian
        Swift.withUnsafeBytes(of: &len) { out.append(contentsOf: $0) }
        out.append(nalu)
        return out
    }

    /// Convert AVCC (4-byte length-prefixed NALUs) to Annex-B (00 00 00 01
    /// start codes). The reverse direction (Mac VTCompressionSession output ->
    /// phone MediaCodec input).
    public static func avccToAnnexB(_ data: Data) -> Data {
        var out = Data(capacity: data.count + 16)
        let startCode = Data([0x00, 0x00, 0x00, 0x01])
        var i = data.startIndex
        while i + 4 <= data.endIndex {
            let len = Int(data[i..<i+4].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.bigEndian)
            i += 4
            guard len > 0, i + len <= data.endIndex else { break }
            out.append(startCode)
            out.append(data.subdata(in: i..<i+len))
            i += len
        }
        return out
    }

    /// Convert an H.264 or HEVC access unit to length-prefixed (AVCC) form.
    ///
    /// Accepts either:
    /// - Annex-B data containing one or more NALUs with start codes, or
    /// - a raw single-NALU payload without start codes.
    public static func accessUnitToAVCC(_ data: Data) -> Data {
        let nalus = splitAnnexB(data)
        if nalus.isEmpty {
            return toAVCC(data)
        }

        var out = Data()
        out.reserveCapacity(data.count + nalus.count * 4)
        for nalu in nalus where !nalu.isEmpty {
            var len = UInt32(nalu.count).bigEndian
            Swift.withUnsafeBytes(of: &len) { out.append(contentsOf: $0) }
            out.append(nalu)
        }
        return out
    }
}
