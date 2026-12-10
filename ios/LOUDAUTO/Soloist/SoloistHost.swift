// Runs Spotify's Soloist inside this app's process: dlopen the dylib tools/soloist-ios made
// from the macOS build, then call its entry point (LC_MAIN) on a thread of its own with the
// arguments `soloist` would get on a Mac. Soloist plays straight to iOS's audio output; this
// file never sees the audio.
import AVFoundation
import Foundation
import MachO

enum SoloistHostError: Error, CustomStringConvertible {
    case noKey(String)
    case load(String)
    case noEntry

    var description: String {
        switch self {
        case .noKey(let path): "No Soloist API key at \(path)"
        case .load(let why): "dlopen failed: \(why)"
        case .noEntry: "No LC_MAIN in the loaded image"
        }
    }
}

struct SoloistPaths {
    let data: URL
    let cache: URL
    let log: URL
    let key: URL

    static func standard() -> SoloistPaths {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let library = fm.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        return SoloistPaths(
            data: support.appendingPathComponent("soloist-data"),
            cache: caches.appendingPathComponent("soloist"),
            log: caches.appendingPathComponent("soloist.log"),
            key: library.appendingPathComponent("soloist-key"))
    }
}

enum SoloistHost {
    typealias Main = @convention(c) (
        Int32,
        UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?,
        UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?,
        UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
    ) -> Int32

    nonisolated(unsafe) private static var started = false

    /// Starts Soloist once per process. Throws before anything runs if it can't.
    static func start(paths: SoloistPaths, deviceName: String) throws {
        precondition(!started, "Soloist runs once per process")
        let fm = FileManager.default
        try fm.createDirectory(at: paths.data, withIntermediateDirectories: true)
        try fm.createDirectory(at: paths.cache, withIntermediateDirectories: true)
        // A previous run's runtime files would point the WebSocket at a dead port.
        for stale in ["ws.port", "ws.addr", "soloist.pid"] {
            try? fm.removeItem(at: paths.data.appendingPathComponent(stale))
        }
        // The key: a file copied into the container, else the one the build put in the bundle
        // from 1Password (scripts/mac.sh; never in the repo).
        let bundled = Bundle.main.url(forResource: "soloist-key", withExtension: nil)
        guard let raw = (try? String(contentsOf: paths.key, encoding: .utf8))
                ?? bundled.flatMap({ try? String(contentsOf: $0, encoding: .utf8) }),
              case let key = raw.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty
        else { throw SoloistHostError.noKey(paths.key.path) }

        ensureQualityPrefs(dataDir: paths.data)

        // Soloist's log (stderr and stdout) goes to a file the app can show and the engine
        // reads; the run before is kept beside it, as the desktop keeps soloist.log.1.
        let previous = paths.log.appendingPathExtension("1")
        try? fm.removeItem(at: previous)
        try? fm.moveItem(at: paths.log, to: previous)
        let fd = open(paths.log.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        if fd >= 0 {
            dup2(fd, STDERR_FILENO)
            dup2(fd, STDOUT_FILENO)
            close(fd)
        }
        setvbuf(stdout, nil, _IOLBF, 0)

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default)
        try session.setActive(true)

        let path = Bundle.main.privateFrameworksPath! + "/libSoloistCore.dylib"
        guard dlopen(path, RTLD_NOW) != nil else {
            throw SoloistHostError.load(String(cString: dlerror()))
        }
        guard let entry = entryPoint(imageSuffix: "/libSoloistCore.dylib") else {
            throw SoloistHostError.noEntry
        }

        let args = [
            "soloist", "-n", deviceName, "-k", key,
            "-D", paths.data.path, "-C", paths.cache.path,
            "-w", "127.0.0.1:0", "-z", "1024", "-v",
        ]
        started = true
        let thread = Thread {
            var argv: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) } + [nil]
            var apple: [UnsafeMutablePointer<CChar>?] = [nil]
            let code = argv.withUnsafeMutableBufferPointer { argvBuf in
                apple.withUnsafeMutableBufferPointer { appleBuf in
                    entry(Int32(args.count), argvBuf.baseAddress, environ, appleBuf.baseAddress)
                }
            }
            FileHandle.standardError.write("[host] soloist main returned \(code)\n".data(using: .utf8)!)
        }
        thread.name = "soloist-main"
        thread.stackSize = 8 << 20
        thread.start()
    }

    /// Lossless and no normalization, as crates/playback/src/prefs.rs writes them on the desktop
    /// (the official app's own keys). Only before Soloist starts; only these keys.
    static func ensureQualityPrefs(dataDir: URL) {
        let wanted = [
            ("audio.play_bitrate_enumeration", "5"),
            ("audio.play_bitrate_non_metered_enumeration", "5"),
            ("audio.normalize_v2", "false"),
        ]
        let users = dataDir.appendingPathComponent("settings/Users")
        guard let dirs = try? FileManager.default.contentsOfDirectory(atPath: users.path) else { return }
        for dir in dirs where dir.hasSuffix("-user") {
            let file = users.appendingPathComponent(dir).appendingPathComponent("prefs")
            let before = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            var lines = before.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            if lines.last == "" { lines.removeLast() }
            for (key, value) in wanted {
                if let i = lines.firstIndex(where: { $0.hasPrefix(key + "=") }) {
                    lines[i] = "\(key)=\(value)"
                } else {
                    lines.append("\(key)=\(value)")
                }
            }
            let after = lines.joined(separator: "\n") + "\n"
            if after != before { try? after.write(to: file, atomically: true, encoding: .utf8) }
        }
    }

    /// LC_MAIN's entry in the loaded image whose path ends with `imageSuffix`.
    private static func entryPoint(imageSuffix: String) -> Main? {
        for i in 0..<_dyld_image_count() {
            guard let name = _dyld_get_image_name(i), String(cString: name).hasSuffix(imageSuffix),
                  let header = _dyld_get_image_header(i)
            else { continue }
            let base = UnsafeRawPointer(header)
            let mh = base.load(as: mach_header_64.self)
            var cmd = base + MemoryLayout<mach_header_64>.size
            for _ in 0..<mh.ncmds {
                let lc = cmd.load(as: load_command.self)
                if lc.cmd == UInt32(LC_MAIN) {
                    let main = cmd.load(as: entry_point_command.self)
                    return unsafeBitCast(base + Int(main.entryoff), to: Main.self)
                }
                cmd += Int(lc.cmdsize)
            }
        }
        return nil
    }
}
