// The app's connection to the engine it hosts: the desktop window's Unix-socket protocol
// (crates/engine-ipc, `client.rs` is the Rust client this mirrors). It says Hello as the window,
// keeps the Welcome's state, routes each Reply to its request and passes the events on, and
// reconnects whenever the connection goes. The socket work and the JSON run on the link's own
// queue; only `state`, `connected` and the waiting requests live on the main actor.
import Foundation
import Network
import UIKit

@MainActor
@Observable
final class EngineLink {
    enum Failure: Error, Equatable {
        /// No connection to the engine right now (still connecting, or reconnecting).
        case notConnected
        /// The engine didn't answer within the request's timeout.
        case timedOut
        /// The engine answered the request with this error.
        case engine(String)
        /// The connection went while the request waited.
        case closed
    }

    nonisolated static let protocolVersion: UInt32 = 2
    static let welcomeTimeout: Duration = .seconds(5)
    static let firstRetry: Duration = .milliseconds(500)
    static let longestRetry: Duration = .seconds(5)
    /// Back from the background after longer than this, the engine is told it was woken: iOS
    /// likely suspended it, and its Spotify session reconnects (`loudauto_engine_wake`).
    static let wakeAfter: Duration = .seconds(30)

    /// The last Welcome's state. A transport only: it follows `Event.player` (for the status
    /// line) and nothing else; applying the other events is the app model's job.
    private(set) var state: EngineState?
    /// Whether the engine has welcomed this connection.
    private(set) var connected = false
    /// How many Welcomes so far: a new one means `state` is a new connection's, to take whole.
    private(set) var welcomes = 0
    /// The engine's events, in order. One consumer; a consumer that keeps up loses none.
    let events: AsyncStream<Event>

    @ObservationIgnored private let eventSink: AsyncStream<Event>.Continuation
    @ObservationIgnored private let path: String
    @ObservationIgnored private var started = false
    @ObservationIgnored private var wire: Wire?
    /// Bumped at each connection, so late news from an old one is ignored.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var pending: [UInt64: CheckedContinuation<Reply, Error>] = [:]
    @ObservationIgnored private var nextId: UInt64 = 1
    @ObservationIgnored private var backoff = EngineLink.firstRetry
    @ObservationIgnored private var retry: Task<Void, Never>?
    /// When the app last went to the background; nil while it is in the foreground.
    @ObservationIgnored private var backgroundedAt: ContinuousClock.Instant?

    init(path: String = AppPaths.socket) {
        self.path = path
        (events, eventSink) = AsyncStream.makeStream(of: Event.self, bufferingPolicy: .bufferingNewest(512))
    }

    /// Connects, and keeps reconnecting for the life of the app. Call once the engine runs.
    func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.backgroundedAt = .now }
        }
        NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.cameBack() }
        }
        connect()
    }

    /// Sends `r` and waits for its reply, as long as `timeout(for:)` says.
    func request(_ r: Request) async throws -> Reply {
        guard connected, let wire else { throw Failure.notConnected }
        let id = nextId
        nextId += 1
        let wait = EngineLink.timeout(for: r)
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            wire.send(.request(id: id, req: r))
            Task { [weak self] in
                try? await Task.sleep(for: wait)
                self?.finish(id, .failure(Failure.timedOut))
            }
        }
    }

    /// How long a request waits for its reply: engine-ipc's `timeout_for`, past the longest
    /// the engine itself waits before answering.
    nonisolated static func timeout(for r: Request) -> Duration {
        switch r {
        case .page, .lyrics, .credits: .seconds(20)
        case .playContext: .seconds(25)
        case .startRadio: .seconds(35)
        case .toggleHeart, .setLiked: .seconds(50)
        default: .seconds(10)
        }
    }

    // MARK: - The connection

    private func connect() {
        retry = nil
        generation += 1
        let gen = generation
        let deliver: @Sendable (@escaping @Sendable @MainActor (EngineLink) -> Void) -> Void = { [weak self] work in
            // The main queue keeps the frames in order, which Tasks wouldn't promise.
            DispatchQueue.main.async { MainActor.assumeIsolated { if let self { work(self) } } }
        }
        let wire = Wire(
            path: path,
            onMessage: { msg in deliver { $0.received(msg, gen) } },
            onEnd: { why in deliver { $0.lost(gen, why) } })
        self.wire = wire
        wire.start()
        Task { [weak self] in
            try? await Task.sleep(for: EngineLink.welcomeTimeout)
            guard let self, self.generation == gen, !self.connected else { return }
            self.lost(gen, "no Welcome in 5 s")
        }
    }

    private func received(_ msg: ServerMsg, _ gen: Int) {
        guard gen == generation else { return }
        switch msg {
        case .welcome(let version, let welcome):
            guard !connected else { return EngineLink.log("a second Welcome, ignored") }
            guard version == EngineLink.protocolVersion else {
                return lost(gen, "the engine speaks protocol \(version), this build speaks \(EngineLink.protocolVersion)")
            }
            state = welcome
            welcomes += 1
            connected = true
            backoff = EngineLink.firstRetry
            EngineLink.log("connected; Welcome: \(EngineLink.describe(welcome.player))")
        case .reply(let id, let result):
            switch result {
            case .ok(let reply): finish(id, .success(reply))
            case .err(let why): finish(id, .failure(Failure.engine(why)))
            }
        case .event(let event):
            guard connected else { return lost(gen, "the engine's first message wasn't Welcome") }
            if case .player(let player) = event { state?.player = player }
            eventSink.yield(event)
        }
    }

    private func finish(_ id: UInt64, _ result: Result<Reply, Error>) {
        pending.removeValue(forKey: id)?.resume(with: result)
    }

    /// The connection `gen` is gone: fail what waits, and try again after the backoff.
    private func lost(_ gen: Int, _ why: String) {
        guard gen == generation, let wire else { return }
        EngineLink.log("connection lost (\(why)); retrying in \(backoff)")
        wire.cancel()
        self.wire = nil
        connected = false
        let waiting = pending
        pending = [:]
        for continuation in waiting.values { continuation.resume(throwing: Failure.closed) }
        let delay = backoff
        backoff = min(backoff * 2, EngineLink.longestRetry)
        retry = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, self.generation == gen else { return }
            self.connect()
        }
    }

    /// The app came back to the foreground: after a long while away the engine's session is
    /// told to reconnect, and the link is checked.
    private func cameBack() {
        if let away = backgroundedAt.map({ ContinuousClock.now - $0 }), away > EngineLink.wakeAfter {
            EngineLink.log("back after \(away.components.seconds) s away: waking the engine")
            loudauto_engine_wake()
        }
        backgroundedAt = nil
        checkNow()
    }

    /// Checks the link now (the app came back to the foreground, or a lock-screen command woke it):
    /// a link that isn't up reconnects now instead of waiting out its backoff, and one a
    /// suspension broke starts over.
    func checkNow() {
        guard started else { return }
        if connected, let wire, wire.isReady { return }
        if wire != nil, !connected { return }  // Still saying Hello; the Welcome timeout covers it.
        EngineLink.log("checked: reconnecting now")
        if wire != nil { lost(generation, "broken while suspended") }
        retry?.cancel()
        backoff = EngineLink.firstRetry
        connect()
    }

    /// A frame that doesn't decode and can't be skipped.
    struct Undecodable: Error, CustomStringConvertible {
        let description: String
    }

    /// Takes every whole frame off `buffer` and passes its message to `deliver`, in order. A
    /// message that doesn't decode (an engine newer than this build) is logged and skipped, but
    /// a reply is passed on as its request's error, so the request doesn't wait out its timeout.
    /// Throws for a frame over the limit, and for a Welcome that doesn't decode (without its
    /// state the connection is no use).
    nonisolated static func drain(_ buffer: inout Data, _ deliver: (ServerMsg) -> Void) throws {
        while let frame = try Framing.decode(&buffer) {
            if let msg = try decode(frame) { deliver(msg) }
        }
    }

    /// One frame's message; nil for one skipped.
    private nonisolated static func decode(_ frame: Data) throws -> ServerMsg? {
        do {
            return try JSONDecoder().decode(ServerMsg.self, from: frame)
        } catch {
            let message = (try? JSONSerialization.jsonObject(with: frame)) as? [String: Any]
            let tag = message?["t"] as? String
            let content = message?["c"] as? [String: Any]
            switch tag {
            case "Welcome":
                throw Undecodable(description: "a Welcome that doesn't decode: \(error)")
            case "Reply":
                if let id = (content?["id"] as? NSNumber)?.uint64Value {
                    log("the reply to request \(id) doesn't decode: \(error)")
                    return .reply(id: id, result: .err("This build couldn't read the engine's answer."))
                }
            default:
                break
            }
            let kind = [tag, content?["t"] as? String].compactMap { $0 }.joined(separator: " ")
            log("skipped a message that doesn't decode (\(kind.isEmpty ? "untagged" : kind)): \(error)")
            return nil
        }
    }

    nonisolated static func log(_ line: String) {
        FileHandle.standardError.write(Data("EngineLink: \(line)\n".utf8))
    }

    private static func describe(_ player: PlayerState) -> String {
        guard let track = player.track else { return "nothing playing" }
        return "\(track.title) by \(track.artists.joined(separator: ", ")) (\(player.status))"
    }
}

/// One connection to the socket. Everything it holds is touched only on its queue.
private final class Wire: @unchecked Sendable {
    private let queue = DispatchQueue(label: "to.skunk.loudauto.engine-link")
    private let connection: NWConnection
    private let onMessage: @Sendable (ServerMsg) -> Void
    private let onEnd: @Sendable (String) -> Void
    private var buffer = Data()
    private var ended = false

    init(path: String, onMessage: @escaping @Sendable (ServerMsg) -> Void, onEnd: @escaping @Sendable (String) -> Void) {
        connection = NWConnection(to: .unix(path: path), using: .tcp)
        self.onMessage = onMessage
        self.onEnd = onEnd
    }

    var isReady: Bool {
        if case .ready = connection.state { true } else { false }
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.write(.hello(version: EngineLink.protocolVersion, role: .window))
                self.receive()
            case .waiting(let error), .failed(let error): self.end("\(error)")
            case .cancelled: self.end("cancelled")
            default: break
            }
        }
        connection.start(queue: queue)
    }

    func send(_ msg: ClientMsg) {
        queue.async { self.write(msg) }
    }

    func cancel() {
        queue.async {
            self.ended = true
            self.connection.cancel()
        }
    }

    private func write(_ msg: ClientMsg) {
        guard !ended else { return }
        let json: Data
        do { json = try JSONEncoder().encode(msg) } catch { return end("encoding \(msg): \(error)") }
        guard json.count <= Int(Framing.maxFrame) else {
            return EngineLink.log("a message of \(json.count) bytes is over the frame limit, not sent")
        }
        connection.send(content: Framing.encode(json), completion: .contentProcessed { [weak self] error in
            if let error { self?.end("writing: \(error)") }
        })
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, isComplete, error in
            guard let self, !self.ended else { return }
            if let data { self.buffer.append(data) }
            do {
                try EngineLink.drain(&self.buffer, self.onMessage)
            } catch {
                return self.end("reading: \(error)")
            }
            if let error { return self.end("reading: \(error)") }
            if isComplete { return self.end("the engine closed the connection") }
            self.receive()
        }
    }

    private func end(_ why: String) {
        guard !ended else { return }
        ended = true
        connection.cancel()
        onEnd(why)
    }
}
