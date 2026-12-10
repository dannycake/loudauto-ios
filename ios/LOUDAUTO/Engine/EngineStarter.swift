// Starts LOUDAUTO's engine (crates/loudauto-ios) inside the app.
import Foundation

enum EngineStarter {
    /// engine::embedded::EmbeddedConfig, as the engine reads it.
    struct Config: Encodable {
        let socket: String
        let soloist_data_dir: String
        let soloist_log: String
        let device_name: String
        let session_file: String
    }

    struct Failed: Error, CustomStringConvertible {
        let code: Int32
        var description: String {
            switch code {
            case 1: "The engine didn't understand its configuration."
            case 3: "The engine's thread couldn't start."
            default: "The engine didn't start (\(code))."
            }
        }
    }

    /// Starts the engine once; a second call is a no-op.
    static func start(_ paths: AppPaths, deviceName: String) throws {
        let config = Config(
            socket: AppPaths.socket,
            soloist_data_dir: paths.soloist.data.path,
            soloist_log: paths.soloist.log.path,
            device_name: deviceName,
            session_file: paths.sessionFile.path)
        let json = String(decoding: try JSONEncoder().encode(config), as: UTF8.self)
        let code = json.withCString { loudauto_engine_start($0) }
        guard code == 0 || code == 2 else { throw Failed(code: code) }
    }
}
