// Library: Liked Songs and Recently played, then the owner's playlists from the rootlist
// (`PageRequest.sidebar`), a folder as a secondary header with its playlists indented under it,
// as the desktop's sidebar has them (crates/app/src/sidebar.rs).
import SwiftUI

/// The rootlist as lines, folders flattened.
enum RootList {
    enum Row: Equatable {
        case playlist(uri: String, name: String, depth: Int)
        case folder(name: String, depth: Int)
    }

    static func rows(_ entries: [RootEntry]) -> [Row] {
        var depth = 0
        var rows: [Row] = []
        for entry in entries {
            switch entry {
            case .playlist(let p): rows.append(.playlist(uri: p.uri, name: p.name, depth: depth))
            case .folderStart(_, let name):
                rows.append(.folder(name: name, depth: depth))
                depth += 1
            case .folderEnd: depth = max(depth - 1, 0)
            case .other: break
            }
        }
        return rows
    }
}

struct LibraryView: View {
    let openSettings: () -> Void
    @Environment(PageStore.self) private var store

    /// One row of the Library's playlists section. Each is its own row of the `List`: the
    /// section's only content is a `ForEach` over these, so the rootlist never becomes one row
    /// holding every playlist's link (the owner's phone: squashed rows, one tap opening three).
    enum Row: Equatable {
        case loading
        case failed(String)
        /// The stale copy's line, over its playlists.
        case stale(PageReply)
        case otherPage
        case entry(RootList.Row)

        /// The page a tap on the row opens.
        var opens: PageRequest? {
            if case .entry(.playlist(let uri, _, _)) = self { return .playlist(uri: uri) }
            return nil
        }
    }

    nonisolated static func rows(_ state: PageStore.PageState?) -> [Row] {
        switch state {
        case nil, .loading: return [.loading]
        case .failed(let message): return [.failed(message)]
        case .ready(let reply):
            guard case .sidebar(let entries) = reply.page else { return [.otherPage] }
            return (reply.stale ? [.stale(reply)] : []) + RootList.rows(entries).map(Row.entry)
        }
    }

    var body: some View {
        List {
            Section {
                NavigationLink(value: PageRequest.liked) {
                    Label("Liked Songs", systemImage: "heart.fill")
                }
                NavigationLink(value: PageRequest.recents) {
                    Label("Recently played", systemImage: "clock")
                }
            }
            .listRowBackground(Theme.background)
            Section("Playlists") {
                ForEach(Array(LibraryView.rows(sidebar).enumerated()), id: \.offset) { _, row in
                    rowView(row)
                }
            }
            .listRowBackground(Theme.background)
        }
        .listStyle(.plain)
        .pageBackground()
        .navigationTitle("Library")
        .toolbar { SettingsButton(open: openSettings) }
        .onAppear { store.appear(.sidebar) }
        .onDisappear { store.disappear(.sidebar) }
    }

    /// The rootlist's state: in debug builds, `-librarySidebar` can stand in for it.
    private var sidebar: PageStore.PageState? {
        Launch.sidebar ?? store.state(.sidebar)
    }

    @ViewBuilder private func rowView(_ row: Row) -> some View {
        switch row {
        case .loading:
            LoadingRow()
        case .failed(let message):
            FailedBox(message: message, retry: { store.retry(.sidebar) })
        case .stale(let reply):
            StaleLine(reply: reply)
                .listRowInsets(EdgeInsets())
        case .otherPage:
            OtherPage()
        case .entry(.playlist(let uri, let name, let depth)):
            NavigationLink(value: PageRequest.playlist(uri: uri)) {
                Text(name).lineLimit(1)
            }
            .padding(.leading, CGFloat(depth) * 16)
        case .entry(.folder(let name, let depth)):
            Label(name, systemImage: "folder")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, CGFloat(depth) * 16)
        }
    }
}
