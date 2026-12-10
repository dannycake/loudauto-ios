// Search: the words are sent 150 ms after the last keystroke. While typing, the results of the
// last query sent stay on screen until the next query's arrive (no `Loading…` per keystroke); a
// late reply for a query sent before the last one is never shown. Results: tracks (each plays
// alone), artists, albums and playlists (crates/app/src/pages/search.rs).
import SwiftUI

struct SearchView: View {
    static let debounce: Duration = .milliseconds(150)
    static let hint = "Songs, artists, albums or playlists"
    static let nothingFound = "Nothing found."

    @Environment(PageStore.self) private var store
    @State private var text = ""
    /// The words last sent.
    @State private var query = ""
    /// The query whose results are on screen: the last sent that has its answer.
    @State private var shown: String?

    private var sent: PageRequest { .search(query: query) }

    var body: some View {
        Group {
            if query.isEmpty {
                Color.clear
            } else {
                let req = PageRequest.search(query: shown ?? query)
                PageStateView(state: store.state(req), retry: { store.retry(req) }) { reply in
                    if case .search(let results) = reply.page {
                        SearchResultsView(req: req, reply: reply, results: results)
                    } else {
                        OtherPage()
                    }
                }
            }
        }
        .pageBackground()
        .navigationTitle("Search")
        .searchable(text: $text, prompt: SearchView.hint)
        .task(id: text) {
            try? await Task.sleep(for: SearchView.debounce)
            guard !Task.isCancelled else { return }
            let words = text.trimmingCharacters(in: .whitespaces)
            guard words != query else { return }
            store.disappear(sent)
            query = words
            if words.isEmpty { shown = nil }
            store.appear(sent)
            answered()
        }
        .onChange(of: store.state(sent)) { answered() }
        .onAppear { store.appear(sent) }
        .onDisappear { store.disappear(sent) }
    }

    /// The last query sent has its answer: it is what's shown from now on.
    private func answered() {
        switch store.state(sent) {
        case .ready, .failed: shown = query
        case .loading, nil: break
        }
    }
}

struct SearchResultsView: View {
    let req: PageRequest
    let reply: PageReply
    let results: SearchResults

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !results.tracks.isEmpty {
                    SectionTitle("Tracks")
                    TrackList(page: req, reply: reply, rows: results.tracks, context: nil)
                        .padding(.bottom, 20)
                }
                CardShelf(title: "Artists", cards: results.artists)
                CardShelf(title: "Albums", cards: results.albums)
                CardShelf(title: "Playlists", cards: results.playlists)
                if nothing {
                    Text(SearchView.nothingFound).foregroundStyle(.secondary).padding(16)
                }
            }
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private var nothing: Bool {
        results.tracks.isEmpty
            && [results.artists, results.albums, results.playlists].allSatisfy { !$0.contains(where: CardAction.isShown) }
    }
}
