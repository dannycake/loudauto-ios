import Darwin
import Foundation
import Testing

@testable import LOUDAUTO

/// The engine's socket must be bindable where the app puts it: a Unix socket's path may be at
/// most 104 bytes, and the simulator's container path alone is about 160.
@Test func socketPathBinds() throws {
    let paths = AppPaths.standard()
    try paths.enter()
    let path = AppPaths.socket.replacingOccurrences(of: "e.sock", with: "e-test.sock")
    unlink(path)
    defer { unlink(path) }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    #expect(fd >= 0)
    defer { close(fd) }
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let fits = withUnsafeMutableBytes(of: &addr.sun_path) { raw in
        let bytes = Array(path.utf8)
        guard bytes.count < raw.count else { return false }
        raw.copyBytes(from: bytes)
        raw[bytes.count] = 0
        return true
    }
    #expect(fits, "\(path) is too long for a Unix socket")
    let bound = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    #expect(bound == 0, "bind failed: \(String(cString: strerror(errno)))")
}
