import Testing

@testable import LOUDAUTO

private func line(_ ms: UInt64, _ words: String = "la") -> LyricLine {
    LyricLine(startMs: ms, words: words)
}

/// The line playing is the last to have started; none before the first (side_panel.rs).
@Test func currentLyricLine() {
    let lines = [line(1000), line(2000), line(2000, ""), line(5000)]
    #expect(LyricsView.currentLine(lines, 0) == nil)
    #expect(LyricsView.currentLine(lines, 1000) == 0)
    #expect(LyricsView.currentLine(lines, 1999) == 0)
    #expect(LyricsView.currentLine(lines, 4000) == 2)
    #expect(LyricsView.currentLine(lines, 99_000) == 3)
    #expect(LyricsView.currentLine([], 1000) == nil)
}

/// Repeat goes off, the list, the track, off.
@Test func repeatCycles() {
    #expect(NowPlayingView.next(.off) == .context)
    #expect(NowPlayingView.next(.context) == .track)
    #expect(NowPlayingView.next(.track) == .off)
}

/// Credits show only named roles, with their named people.
@Test func creditsShown() {
    let roles = [CreditRole(role: "Writers", names: ["a", " ", "b"]), CreditRole(role: " ", names: ["c"]),
                 CreditRole(role: "Producers", names: [""])]
    #expect(CreditsView.shown(roles) == [CreditRole(role: "Writers", names: ["a", "b"])])
}

/// A queued track becomes a row with its artists' pages and its one cover.
@Test func queueRow() {
    let track = NowPlaying(uri: "spotify:track:t", title: "t", artists: ["a", "b"], artistUris: ["spotify:artist:a"],
                           album: "al", albumUri: nil, durationMs: nil, coverUrl: "https://i.scdn.co/image/x")
    let row = QueueView.row(track)
    #expect(row.artists == [Named(uri: "spotify:artist:a", name: "a"), Named(uri: "", name: "b")])
    #expect(row.album == Named(uri: "", name: "al"))
    #expect(row.images == [PageImage(url: "https://i.scdn.co/image/x", width: nil)])
    #expect(row.durationMs == 0)
}
