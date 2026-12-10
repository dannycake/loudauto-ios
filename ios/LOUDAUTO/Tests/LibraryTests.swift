import Testing

@testable import LOUDAUTO

private func sidebar(_ entries: [RootEntry], stale: Bool = false, error: String? = nil) -> PageReply {
    PageReply(page: .sidebar(entries), fetchedAtMs: 1_000, stale: stale, error: error)
}

private let entries: [RootEntry] = [
    .playlist(PlaylistRef(uri: "spotify:playlist:a", name: "A")),
    .folderStart(id: "f", name: "Folder"),
    .playlist(PlaylistRef(uri: "spotify:playlist:b", name: "B")),
    .folderEnd(id: "f"),
    .playlist(PlaylistRef(uri: "spotify:playlist:c", name: "C")),
]

/// Each playlist (and folder) is its own row of the Library's list, one link each: the page's
/// state is never one row holding them all (the owner's phone had every playlist in one cell, and
/// a tap opened three).
@Test func libraryRowsAreOnePerPlaylist() {
    let rows = LibraryView.rows(.ready(sidebar(entries)))
    #expect(rows == [
        .entry(.playlist(uri: "spotify:playlist:a", name: "A", depth: 0)),
        .entry(.folder(name: "Folder", depth: 0)),
        .entry(.playlist(uri: "spotify:playlist:b", name: "B", depth: 1)),
        .entry(.playlist(uri: "spotify:playlist:c", name: "C", depth: 0)),
    ])
    // Each row opens at most one page, and every playlist's page is opened by exactly one row.
    let opens = rows.map(\.opens)
    #expect(opens == [.playlist(uri: "spotify:playlist:a"), nil,
                      .playlist(uri: "spotify:playlist:b"), .playlist(uri: "spotify:playlist:c")])
}

/// A stale copy's line is a row of its own above the playlists; loading and a failure are one row.
@Test func libraryRowsForEachState() {
    let stale = sidebar(entries, stale: true)
    let staleRows = LibraryView.rows(.ready(stale))
    #expect(staleRows.first == .stale(stale))
    #expect(staleRows.count == 5)
    #expect(LibraryView.rows(nil) == [.loading])
    #expect(LibraryView.rows(.loading) == [.loading])
    #expect(LibraryView.rows(.failed("no")) == [.failed("no")])
    #expect(LibraryView.rows(.ready(PageReply(page: .recents([]), fetchedAtMs: 1, stale: false, error: nil)))
        == [.otherPage])
}
