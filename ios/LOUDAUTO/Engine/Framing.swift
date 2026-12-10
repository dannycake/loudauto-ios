// The engine socket's framing, as crates/engine-ipc/src/frame.rs writes it: a big-endian u32
// length, then that many bytes of JSON.
import Foundation

enum FramingError: Error, Equatable {
    /// A declared length over `Framing.maxFrame`; refused before anything waits for its body.
    case oversize(UInt32)
}

enum Framing {
    /// The largest frame either side accepts, 16 MiB (`MAX_FRAME`).
    static let maxFrame: UInt32 = 16 * 1024 * 1024

    /// `data` as one frame. The caller keeps messages under `maxFrame`.
    static func encode(_ data: Data) -> Data {
        var frame = withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) }
        frame.append(data)
        return frame
    }

    /// Takes the first whole frame off `buffer` and returns its payload; nil (and `buffer`
    /// untouched) while the frame is still arriving.
    static func decode(_ buffer: inout Data) throws -> Data? {
        guard buffer.count >= 4 else { return nil }
        let start = buffer.startIndex
        let length = buffer[start..<start + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        guard length <= maxFrame else { throw FramingError.oversize(length) }
        let end = start + 4 + Int(length)
        guard buffer.count >= 4 + Int(length) else { return nil }
        let payload = Data(buffer[(start + 4)..<end])
        buffer = Data(buffer[end...])
        return payload
    }
}
