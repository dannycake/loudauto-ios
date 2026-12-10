import Foundation
import Testing

@testable import LOUDAUTO

/// The engine's frames (crates/engine-ipc/src/frame.rs): a big-endian u32 length, then the bytes.
struct FramingTests {
    @Test func roundTrip() throws {
        let payload = Data(#"{"a":1}"#.utf8)
        let frame = Framing.encode(payload)
        #expect(frame == Data([0, 0, 0, 7]) + payload)
        var buffer = frame + Framing.encode(Data("xy".utf8))
        #expect(try Framing.decode(&buffer) == payload)
        #expect(try Framing.decode(&buffer) == Data("xy".utf8))
        #expect(try Framing.decode(&buffer) == nil)
        #expect(buffer.isEmpty)
    }

    @Test func partialFrameWaits() throws {
        let frame = Framing.encode(Data("abc".utf8))
        #expect(frame.count == 7)
        var buffer = frame.prefix(3)
        #expect(try Framing.decode(&buffer) == nil)
        #expect(buffer.count == 3)
        buffer.append(frame.dropFirst(3))
        #expect(try Framing.decode(&buffer) == Data("abc".utf8))
        #expect(buffer.isEmpty)
    }

    @Test func oversizeThrows() {
        let length = UInt32(16 * 1024 * 1024 + 1)
        var buffer = withUnsafeBytes(of: length.bigEndian) { Data($0) }
        #expect(throws: FramingError.self) { try Framing.decode(&buffer) }
    }
}
