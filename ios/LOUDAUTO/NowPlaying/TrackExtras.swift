// The lyrics and credits of the tracks Now Playing showed, asked for once per track and kept for
// the session (side_panel.rs `ByTrack`). A failure stays, with Retry; an answer the connection's
// loss swallowed is asked for again once connected.
import Foundation
import Observation

@MainActor
@Observable
final class TrackExtras {
    enum Fetch<T: Equatable>: Equatable {
        case loading
        case ready(T)
        /// Why there are none, in the engine's words.
        case failed(String)
    }

    static let otherReply = "The engine sent something other than what was asked for."

    /// `nil` before it is asked for, and after a connection's loss swallowed the answer.
    private(set) var lyrics: [String: Fetch<Lyrics?>] = [:]
    private(set) var credits: [String: Fetch<[CreditRole]>] = [:]

    @ObservationIgnored private let fetch: PageStore.Fetch

    init(fetch: @escaping PageStore.Fetch) {
        self.fetch = fetch
    }

    /// Whether `uri` is a track's (only a track has lyrics and credits: not an episode or a file).
    nonisolated static func isTrack(_ uri: String) -> Bool {
        uri.hasPrefix("spotify:track:")
    }

    /// Asks for `uri`'s lyrics unless they are here or on their way; `retry` asks again.
    func askLyrics(_ uri: String, retry: Bool = false) async {
        guard retry || lyrics[uri] == nil else { return }
        lyrics[uri] = .loading
        lyrics[uri] = TrackExtras.taken(await answer(.lyrics(trackUri: uri))) { (r: Reply) -> Lyrics?? in
            if case .lyrics(let l) = r { .some(l) } else { .none }
        }
    }

    /// Asks for `uri`'s credits unless they are here or on their way; `retry` asks again.
    func askCredits(_ uri: String, retry: Bool = false) async {
        guard retry || credits[uri] == nil else { return }
        credits[uri] = .loading
        credits[uri] = TrackExtras.taken(await answer(.credits(trackUri: uri))) { (r: Reply) -> [CreditRole]? in
            if case .credits(let c) = r { c } else { nil }
        }
    }

    /// The link (re)connected: what failed or waited is asked for again when next shown; what
    /// came is kept.
    func connected() {
        lyrics = lyrics.filter { if case .ready = $0.value { true } else { false } }
        credits = credits.filter { if case .ready = $0.value { true } else { false } }
    }

    private enum Answer {
        case reply(Reply)
        case failed(String)
    }

    /// The engine's reply to `r`; `nil` when the connection, not the track, failed.
    private func answer(_ r: Request) async -> Answer? {
        do {
            return .reply(try await fetch(r))
        } catch {
            switch error as? EngineLink.Failure {
            case .notConnected, .closed: return nil
            case .engine(let why): return .failed(why)
            case .timedOut: return .failed("The engine didn't answer.")
            case nil: return .failed(String(describing: error))
            }
        }
    }

    /// What `answer` keeps: `nil` (asked for again later) for a lost connection.
    private static func taken<T: Equatable>(_ answer: Answer?, _ value: (Reply) -> T?) -> Fetch<T>? {
        switch answer {
        case nil: nil
        case .failed(let why): .failed(why)
        case .reply(let reply): value(reply).map(Fetch.ready) ?? .failed(otherReply)
        }
    }
}
