// Starts what the app hosts, once per process and in this order: the Soloist build's expiry
// (an expired build stops here), the working directory and paths, the audio session and
// Soloist, the engine, then the Bonjour announcement of Soloist's ZeroConf endpoint. All of it
// off the main thread; only the published state changes on it.
import Foundation

@MainActor
@Observable
final class Boot {
    enum Phase: Equatable {
        case idle
        case starting
        case running
        /// The Soloist build has expired: neither Soloist nor the engine was started.
        case expired
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    /// The line `soloist --version` printed for this build, once read.
    private(set) var soloistVersion: String?
    /// Days until this Soloist build expires (0 or less: it has), once read.
    private(set) var expiryDays: Int?
    let paths = AppPaths.standard()
    private let advert = ConnectAdvert()

    nonisolated static var deviceName: String {
        #if targetEnvironment(simulator)
        "LOUDAUTO Sim"
        #else
        "LOUDAUTO iPhone"
        #endif
    }

    /// Unit tests run inside the app: they get no Soloist and no engine.
    nonisolated static var underTest: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    func start() {
        guard phase == .idle, !Boot.underTest else { return }
        phase = .starting
        let paths = self.paths
        Task.detached(priority: .userInitiated) {
            let version = Expiry.bundledVersion()
            let days = version.flatMap { Expiry.days(left: $0, now: Date()) }
            await MainActor.run {
                self.soloistVersion = version
                self.expiryDays = days
            }
            // An expired Soloist exits the process as it starts: it never starts.
            if let days, days <= 0 {
                await MainActor.run { self.phase = .expired }
                return
            }
            do {
                try paths.enter()
                try SoloistHost.start(paths: paths.soloist, deviceName: Boot.deviceName)
                try EngineStarter.start(paths, deviceName: Boot.deviceName)
                await MainActor.run { self.phase = .running }
                await self.announce()
            } catch {
                await MainActor.run { self.phase = .failed(String(describing: error)) }
            }
        }
    }

    /// The app went to the background or came back: the announcement follows.
    func scene(active: Bool) {
        if active { advert.resume() } else { advert.pause() }
    }

    /// Announces Soloist through Bonjour once its log names the ZeroConf endpoint.
    private nonisolated func announce() async {
        let log = paths.soloist.log
        for _ in 0..<300 {
            if let endpoint = ConnectAdvert.endpoint(log: log) {
                advert.start(endpoint)
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
}
