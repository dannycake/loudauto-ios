// The library: Home, Library and Search as tabs, each its own navigation stack that playlists,
// albums and artists are pushed onto, with the mini player above the tab bar; a tap on it opens
// Now Playing as a sheet.
import SwiftUI

enum MainTab: String, Hashable {
    case home, library, search
}

struct MainTabs: View {
    let openSettings: () -> Void

    @State private var tab = Launch.tab ?? .home
    @State private var home = Launch.tab == .home || Launch.tab == nil ? Launch.path : []
    @State private var library = Launch.tab == .library ? Launch.path : []
    @State private var search: [PageRequest] = []
    @State private var nowPlaying = Launch.nowPlaying
    @Environment(AppModel.self) private var model

    var body: some View {
        TabView(selection: $tab) {
            Tab("Home", systemImage: "house.fill", value: MainTab.home) {
                PageStack(path: $home) { HomeView(openSettings: openSettings) }
            }
            Tab("Library", systemImage: "books.vertical.fill", value: MainTab.library) {
                PageStack(path: $library) { LibraryView(openSettings: openSettings) }
            }
            Tab(value: MainTab.search, role: .search) {
                PageStack(path: $search) { SearchView() }
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory {
            MiniPlayer(onOpen: { nowPlaying = true })
        }
        .sheet(isPresented: $nowPlaying) {
            NowPlayingView()
                .environment(model)
                .environment(model.pages)
                .tint(Theme.green)
                .presentationDragIndicator(.visible)
                .presentationBackground(Theme.background)
                .preferredColorScheme(.dark)
        }
    }
}

/// A tab's navigation stack: the pages pushed onto it are `PageRequest`s.
struct PageStack<Root: View>: View {
    @Binding var path: [PageRequest]
    @ViewBuilder let root: () -> Root

    var body: some View {
        NavigationStack(path: $path) {
            root().navigationDestination(for: PageRequest.self) { PageDestination(req: $0) }
        }
    }
}

/// The page pushed for `req`.
struct PageDestination: View {
    let req: PageRequest

    var body: some View {
        switch req {
        case .album(let uri): AlbumView(uri: uri)
        case .playlist(let uri): PlaylistView(uri: uri)
        case .artist(let uri): ArtistView(uri: uri)
        case .liked: LikedView()
        case .recents: RecentsView()
        case .home, .search, .sidebar: EmptyView()
        }
    }
}

/// The gear that opens the settings, on a tab's root.
struct SettingsButton: ToolbarContent {
    let open: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("Settings", systemImage: "gearshape", action: open)
        }
    }
}

/// Where the app opens, for screenshots without taps: debug builds read `-startTab home|library|search`,
/// `-openPage liked|recents|playlist:<uri>|album:<uri>|artist:<uri>`, `-openNowPlaying YES` and
/// `-nowPlayingPanel queue|lyrics|credits` and `-librarySidebar loading|ready|stale` from the
/// launch arguments.
enum Launch {
    static let tab: MainTab? = {
        #if DEBUG
        UserDefaults.standard.string(forKey: "startTab").flatMap(MainTab.init(rawValue:))
        #else
        nil
        #endif
    }()

    static let nowPlaying: Bool = {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "openNowPlaying")
        #else
        false
        #endif
    }()

    /// `-nowPlayingPanel queue|lyrics|credits`: that panel shown, scrolled into view.
    static let panel: NowPlayingView.Panel? = {
        #if DEBUG
        UserDefaults.standard.string(forKey: "nowPlayingPanel").flatMap { NowPlayingView.Panel(rawValue: $0.capitalized) }
        #else
        nil
        #endif
    }()

    /// `-librarySidebar loading|ready|stale`: Library shows a made-up rootlist (or its loading)
    /// in place of the engine's, as the simulator has no account.
    static let sidebar: PageStore.PageState? = {
        #if DEBUG
        guard let kind = UserDefaults.standard.string(forKey: "librarySidebar") else { return nil }
        let names = ["Discover Weekly", "Release Radar", "night drive", "gym", "2hollis essentials",
                     "Daylist", "slow songs", "road trip 2026"]
        var entries = names.prefix(4).enumerated().map { i, name in
            RootEntry.playlist(PlaylistRef(uri: "spotify:playlist:fixture\(i)", name: name))
        }
        entries.append(.folderStart(id: "f", name: "Folder"))
        entries += names.dropFirst(4).enumerated().map { i, name in
            RootEntry.playlist(PlaylistRef(uri: "spotify:playlist:fixture\(i + 4)", name: name))
        }
        entries.append(.folderEnd(id: "f"))
        let stale = kind == "stale"
        let reply = PageReply(page: .sidebar(entries), fetchedAtMs: nowMs() - (stale ? 5 * 60_000 : 0),
                              stale: stale, error: nil)
        return kind == "loading" ? .loading : .ready(reply)
        #else
        nil
        #endif
    }()

    static let path: [PageRequest] = {
        #if DEBUG
        guard let page = UserDefaults.standard.string(forKey: "openPage") else { return [] }
        let (kind, uri) = (page.prefix { $0 != ":" }, String(page.drop { $0 != ":" }.dropFirst()))
        switch kind {
        case "liked": return [.liked]
        case "recents": return [.recents]
        case "playlist": return [.playlist(uri: uri)]
        case "album": return [.album(uri: uri)]
        case "artist": return [.artist(uri: uri)]
        default: return []
        }
        #else
        []
        #endif
    }()
}
