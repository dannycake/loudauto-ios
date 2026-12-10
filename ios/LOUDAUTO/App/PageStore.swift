// Every page the engine has sent, by request, and which tracks are liked: the desktop window's
// `Pages` (crates/app/src/page_frame.rs) and `LikedSet` (pages/mod.rs), lighter.
//
// Stale-while-revalidate: each landing on a page (opened, or come back to) asks the engine for it
// afresh. The engine answers at once with its cached copy (stale) and announces the fresh one as
// `Event.pageUpdated`; the copy on screen stays meanwhile, and a later copy always replaces an
// earlier one. A refresh that fails leaves the copy shown; a page with nothing to show fails, with
// the engine's words. A request the link's loss failed is no failure: the page stays Loading and
// is asked for again once the link is back (`connected`).
import Foundation
import Observation

@MainActor
@Observable
final class PageStore {
    /// A page, as far as the app knows it.
    enum PageState: Equatable {
        /// Asked for (or to be, once connected).
        case loading
        /// The page; stale when it is the engine's cached copy.
        case ready(PageReply)
        /// Why there is no page.
        case failed(String)
    }

    typealias Fetch = @MainActor (Request) async throws -> Reply

    private(set) var states: [PageRequest: PageState] = [:]
    /// Whether each track is liked, as far as the engine has said.
    private(set) var liked: [String: Bool] = [:]

    @ObservationIgnored private let fetch: Fetch
    /// The pages on screen, and how many views show each.
    @ObservationIgnored private var shown: [PageRequest: Int] = [:]
    /// The page requests out with the engine, by page.
    @ObservationIgnored private var asking: [PageRequest: Int] = [:]
    /// The copy (its `fetchedAtMs`) of each page whose tracks were asked about.
    @ObservationIgnored private var likedAsked: [PageRequest: Int64] = [:]
    /// A page failed, or came with why its refresh failed, since the last fresh copy.
    @ObservationIgnored private var troubled = false

    init(fetch: @escaping Fetch) {
        self.fetch = fetch
    }

    /// Whether `req` is a page the engine is asked for: not a search with no words yet.
    nonisolated static func fetches(_ req: PageRequest) -> Bool {
        if case .search(let query) = req { return !query.trimmingCharacters(in: .whitespaces).isEmpty }
        return true
    }

    func state(_ req: PageRequest) -> PageState? {
        states[req]
    }

    // MARK: - What the views say

    /// A view showing `req` appeared: a landing on it. It is asked for, loaded or not; `nil` when
    /// nothing was asked (a search with no words, or a request already out).
    @discardableResult
    func appear(_ req: PageRequest) -> Task<Void, Never>? {
        shown[req, default: 0] += 1
        guard PageStore.fetches(req) else { return nil }
        switch states[req] {
        case nil, .failed: return load(req)
        case .loading: return asking[req, default: 0] > 0 ? nil : load(req)
        case .ready: return asking[req, default: 0] > 0 ? nil : ask(req)
        }
    }

    func disappear(_ req: PageRequest) {
        guard let n = shown[req] else { return }
        shown[req] = n > 1 ? n - 1 : nil
    }

    /// Asks for `req` again (its Retry button).
    @discardableResult
    func retry(_ req: PageRequest) -> Task<Void, Never>? {
        PageStore.fetches(req) ? load(req) : nil
    }

    /// Whether `uri` is liked on `page`: Liked Songs' rows are, unless the engine has said
    /// otherwise since. `nil` while unknown.
    func isLiked(_ uri: String, on page: PageRequest) -> Bool? {
        liked[uri] ?? (page == .liked ? true : nil)
    }

    /// Hearts `uri` (or not), keeping the engine's answer.
    func setLiked(_ uri: String, _ on: Bool) async throws {
        if case .liked(let uri, let now) = try await fetch(.setLiked(uri: uri, liked: on)) {
            liked[uri] = now
        }
    }

    /// Once per copy of `page`: asks the engine which of its rows are liked, in one request.
    func askLiked(_ page: PageRequest, reply: PageReply, rows: [TrackRow]) {
        guard page != .liked, likedAsked[page] != reply.fetchedAtMs else { return }
        likedAsked[page] = reply.fetchedAtMs
        askLiked(uris: rows.map(\.uri))
    }

    /// Asks the engine which of `uris` are liked, in one request (the queue's hearts).
    func askLiked(uris: [String]) {
        var seen = Set<String>()
        let uris = uris.filter { seen.insert($0).inserted }
        guard !uris.isEmpty else { return }
        Task {
            // The hearts stay as they are on a failure; they are asked about again once connected.
            guard case .likedState(let answers)? = try? await fetch(.likedState(uris: uris)),
                  answers.count == uris.count else { return }
            for (uri, answer) in zip(uris, answers) {
                if let answer { liked[uri] = answer }
            }
        }
    }

    // MARK: - What the engine says

    /// The page and like events, which `AppModel` passes on.
    func receive(_ event: Event) {
        switch event {
        case .pageUpdated(let req, let reply): store(req, reply)
        case .likedChanged(let uri, let on): liked[uri] = on
        // The engine has read Liked Songs: everything is asked about again.
        case .likedSetReady: likedAsked = [:]
        default: break
        }
    }

    /// The link (re)connected: what failed or waited is asked for afresh when next opened, and the
    /// pages on screen now, loaded or not (the engine may have restarted, and its copies be newer).
    @discardableResult
    func connected() -> [Task<Void, Never>] {
        states = states.filter { if case .ready = $0.value { true } else { false } }
        likedAsked = [:]
        return shown.keys.filter(PageStore.fetches).map { req in
            states[req] == nil ? load(req) : ask(req)
        }
    }

    // MARK: -

    /// Marks `req` Loading and asks for it.
    @discardableResult
    private func load(_ req: PageRequest) -> Task<Void, Never> {
        states[req] = .loading
        return ask(req)
    }

    @discardableResult
    private func ask(_ req: PageRequest) -> Task<Void, Never> {
        asking[req, default: 0] += 1
        return Task {
            let result: Result<Reply, Error>
            do { result = .success(try await fetch(.page(req: req, prefetch: false))) } catch { result = .failure(error) }
            asking[req, default: 1] -= 1
            if asking[req] == 0 { asking[req] = nil }
            answered(req, result)
        }
    }

    private func answered(_ req: PageRequest, _ result: Result<Reply, Error>) {
        let why: String
        switch result {
        case .success(.page(let reply)): return store(req, reply)
        // A refused prefetch: nothing changes.
        case .success(.dropped): return
        case .success: why = "The engine sent something other than a page."
        case .failure(let error):
            switch error as? EngineLink.Failure {
            // Not the page's failure: it stays as it is, and is asked for again once connected.
            case .notConnected, .closed: return
            case .engine(let message): why = message
            case .timedOut: why = "The engine didn't answer."
            case nil: why = String(describing: error)
            }
        }
        troubled = true
        // The copy on screen stays; the engine says why when it announces it again.
        if case .ready = states[req] { return }
        states[req] = .failed(why)
    }

    /// Keeps `reply` as `req`'s page unless a newer copy is here. A fresh copy after trouble means
    /// Spotify answers again: the failing pages on screen are asked for again.
    private func store(_ req: PageRequest, _ reply: PageReply) {
        var recovered = false
        if reply.error != nil {
            troubled = true
        } else if !reply.stale, troubled {
            troubled = false
            recovered = true
        }
        if case .ready(let old) = states[req], !PageStore.replaces(reply, old) { return }
        states[req] = .ready(reply)
        if recovered { refreshFailing() }
    }

    /// Asks again for the pages on screen that failed, or whose copy says why its refresh failed,
    /// unless they are being asked for already: what was asked for before the session was ready
    /// or the login done, or while the network was down.
    @discardableResult
    func refreshFailing() -> [Task<Void, Never>] {
        shown.keys.filter { asking[$0] == nil }.compactMap { req in
            switch states[req] {
            case .failed: load(req)
            case .ready(let reply) where reply.error != nil: ask(req)
            default: nil
            }
        }
    }

    /// Whether `new` replaces `old`, both copies of one page: a later copy does, an earlier one
    /// never; the same copy again only to say it is stale, or why its refresh failed.
    nonisolated static func replaces(_ new: PageReply, _ old: PageReply) -> Bool {
        if new.fetchedAtMs != old.fetchedAtMs { return new.fetchedAtMs > old.fetchedAtMs }
        return new.error != nil || !new.stale || old.stale
    }
}
