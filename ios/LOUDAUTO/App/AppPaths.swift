// Where the app keeps things, and the process setup that makes the engine find them.
import Foundation

struct AppPaths: Sendable {
    /// Library/Application Support: the settings, the Spotify login, Soloist's data.
    let support: URL
    /// Library/Caches: the page cache, the pathfinder hashes, Soloist's cache and log.
    let caches: URL
    /// tmp/: the engine's socket.
    let tmp: URL
    let soloist: SoloistPaths

    /// The engine's socket, relative to `tmp`: a Unix socket's path may be at most 104 bytes,
    /// and the simulator's container path alone is about 160.
    static let socket = "./e.sock"

    var sessionFile: URL { support.appendingPathComponent("loudauto/spotify-session.json") }

    static func standard() -> AppPaths {
        let fm = FileManager.default
        return AppPaths(
            support: fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0],
            caches: fm.urls(for: .cachesDirectory, in: .userDomainMask)[0],
            tmp: fm.temporaryDirectory,
            soloist: .standard())
    }

    /// Makes `tmp` the working directory (for `socket`) and points the engine's XDG lookups
    /// into the container: settings under Application Support, caches under Caches.
    func enter() throws {
        let fm = FileManager.default
        for dir in [support, caches, tmp, sessionFile.deletingLastPathComponent()] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        guard fm.changeCurrentDirectoryPath(tmp.path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: tmp.path])
        }
        setenv("XDG_CONFIG_HOME", support.path, 1)
        setenv("XDG_DATA_HOME", support.path, 1)
        setenv("XDG_CACHE_HOME", caches.path, 1)
    }
}
