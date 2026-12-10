import Testing

@testable import LOUDAUTO

/// An engine that answers each request with the next of `answers`, and keeps what it was asked.
@MainActor
private final class FakeEngine {
    var answers: [Result<Reply, Error>]
    var asked: [Request] = []

    init(_ answers: [Result<Reply, Error>]) {
        self.answers = answers
    }

    func answer(_ r: Request) async throws -> Reply {
        asked.append(r)
        guard !answers.isEmpty else { throw EngineLink.Failure.timedOut }
        return try answers.removeFirst().get()
    }
}

private func row(_ id: String) -> TrackRow {
    TrackRow(uri: "spotify:track:\(id)", uid: nil, title: id, artists: [], album: nil, durationMs: 1000,
             images: [], addedAt: nil)
}

private func liked(_ ids: [String], at ms: Int64, stale: Bool = false, error: String? = nil) -> PageReply {
    PageReply(page: .liked(LikedPage(total: UInt32(ids.count), tracks: ids.map(row))), fetchedAtMs: ms,
              stale: stale, error: error)
}

/// Outside `#expect`: a method call on a class inside the macro crashes swiftc.
@MainActor
private func state(_ store: PageStore, _ req: PageRequest) -> PageStore.PageState? {
    store.state(req)
}

private let timeout = "Spotify didn't answer in 15 s."

/// The engine's cached copy comes first, marked stale; the fresh one it announces replaces it, and a
/// late copy older than what is shown never does.
@MainActor @Test func staleThenFresh() async {
    let cached = liked(["a"], at: 1_000, stale: true)
    let fresh = liked(["a", "b"], at: 2_000)
    let engine = FakeEngine([.success(.page(cached))])
    let store = PageStore(fetch: engine.answer)

    await store.appear(.liked)?.value
    let asked = engine.asked
    #expect(asked == [.page(req: .liked, prefetch: false)])
    #expect(state(store, .liked) == .ready(cached))

    store.receive(.pageUpdated(req: .liked, reply: fresh))
    #expect(state(store, .liked) == .ready(fresh))

    store.receive(.pageUpdated(req: .liked, reply: cached))
    #expect(state(store, .liked) == .ready(fresh))
}

/// A refresh that fails leaves the page on screen; the engine's copy again, with why, says so.
/// A page with nothing to show fails, with the engine's words; the link's loss is no failure.
@MainActor @Test func failedKeepsOldContent() async {
    let fresh = liked(["a"], at: 2_000)
    let engine = FakeEngine([.success(.page(fresh)), .failure(EngineLink.Failure.engine(timeout))])
    let store = PageStore(fetch: engine.answer)

    await store.appear(.liked)?.value
    store.disappear(.liked)
    // Landing on it again asks afresh, keeping the copy shown meanwhile.
    let again = store.appear(.liked)
    #expect(state(store, .liked) == .ready(fresh))
    await again?.value
    let count = engine.asked.count
    #expect(count == 2)
    #expect(state(store, .liked) == .ready(fresh))

    let why = liked(["a"], at: 2_000, stale: true, error: timeout)
    store.receive(.pageUpdated(req: .liked, reply: why))
    #expect(state(store, .liked) == .ready(why))

    let playlist = PageRequest.playlist(uri: "spotify:playlist:p")
    engine.answers = [.failure(EngineLink.Failure.engine(timeout))]
    await store.appear(playlist)?.value
    #expect(state(store, playlist) == .failed(timeout))

    let album = PageRequest.album(uri: "spotify:album:x")
    engine.answers = [.failure(EngineLink.Failure.notConnected)]
    await store.appear(album)?.value
    #expect(state(store, album) == .loading)

    // Retry asks again; the page comes.
    engine.answers = [.success(.page(fresh))]
    await store.retry(playlist)?.value
    #expect(state(store, playlist) == .ready(fresh))
}

/// Reconnected, the pages on screen are asked for again, and those that waited for the link load.
@MainActor @Test func reconnectAsksForWhatIsShown() async {
    let fresh = liked(["a"], at: 2_000)
    let engine = FakeEngine([.failure(EngineLink.Failure.notConnected)])
    let store = PageStore(fetch: engine.answer)
    await store.appear(.liked)?.value
    #expect(state(store, .liked) == .loading)

    engine.answers = [.success(.page(fresh))]
    for task in store.connected() { await task.value }
    #expect(state(store, .liked) == .ready(fresh))
}

/// A search with no words isn't asked for.
@MainActor @Test func emptySearchIsNotAsked() async {
    let engine = FakeEngine([])
    let store = PageStore(fetch: engine.answer)
    let none = store.appear(.search(query: "  ")) == nil
    #expect(none)
    let nothing = engine.asked.isEmpty
    #expect(nothing)
}

/// Rows play as the desktop's `play_request` has them: in their list's context, told apart by
/// uid; with no context (search), the track alone.
@Test func trackPlayRequests() {
    var rows = [row("a"), row("b")]
    rows[1].uid = "u2"
    #expect(TrackPlay.request(rows: rows, context: "spotify:playlist:p", index: 1)
        == .playContext(contextUri: "spotify:playlist:p", trackUri: "spotify:track:b", trackUid: "u2", shuffle: nil))
    #expect(TrackPlay.request(rows: rows, context: nil, index: 0) == .playUri(uri: "spotify:track:a"))
    #expect(TrackPlay.request(rows: rows, context: nil, index: 2) == nil)
    #expect(TrackPlay.likedContext("owner") == "spotify:user:owner:collection")
}

/// The smallest size at least as wide as drawn; else the largest.
@Test func picksTheSizeDrawn() {
    let sizes = [640, 64, 300].map { PageImage(url: "\($0)", width: UInt32($0)) }
    #expect(CoverPick.pick(sizes, px: 150)?.url == "300")
    #expect(CoverPick.pick(sizes, px: 40)?.url == "64")
    #expect(CoverPick.pick(sizes, px: 2000)?.url == "640")
    #expect(CoverPick.pick([PageImage(url: "any", width: nil)], px: 99)?.url == "any")
}

/// The desktop's copy over a stale page.
@Test func staleLineSaysTheAge() {
    let now: Int64 = 10 * 86_400_000
    #expect(PageText.staleLine(liked([], at: now - 5_000, stale: true), nowMs: now) == "Offline copy from just now")
    #expect(PageText.staleLine(liked([], at: now - 5 * 60_000, stale: true), nowMs: now) == "Offline copy from 5 min ago")
    #expect(PageText.staleLine(liked([], at: now - 3 * 86_400_000, stale: true, error: timeout), nowMs: now)
        == "Offline copy from 3 days ago — \(timeout)")
    #expect(PageText.plainText("A <a href=\"x\">mix</a> &amp; more&#x2F;less") == "A mix & more/less")
}

/// The session back, or the login done: a failed page on screen is asked for again, and one whose
/// copy says why its refresh failed; a page gone from the screen isn't.
@MainActor @Test func failedPagesAskedAgainOnComeBack() async {
    let fresh = liked(["a"], at: 2_000)
    let notLoggedIn = EngineLink.Failure.engine("not logged in")
    let engine = FakeEngine([.failure(notLoggedIn), .failure(notLoggedIn)])
    let store = PageStore(fetch: engine.answer)
    let playlist = PageRequest.playlist(uri: "spotify:playlist:p")
    await store.appear(.liked)?.value
    await store.appear(playlist)?.value
    store.disappear(playlist)
    #expect(state(store, .liked) == .failed("not logged in"))

    engine.answers = [.success(.page(fresh))]
    for task in store.refreshFailing() { await task.value }
    #expect(state(store, .liked) == .ready(fresh))
    #expect(state(store, playlist) == .failed("not logged in"))
    let count = engine.asked.count
    #expect(count == 3)
}

/// A stale copy is being refreshed until the fresh one comes, or the refresh fails.
@Test func staleCopyRefreshing() {
    #expect(PageText.refreshing(liked([], at: 1, stale: true)))
    #expect(!PageText.refreshing(liked([], at: 1, stale: true, error: "timed out")))
    #expect(!PageText.refreshing(liked([], at: 1)))
}
