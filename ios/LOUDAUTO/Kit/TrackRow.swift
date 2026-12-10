// A track list's rows, as the desktop's `track_list.rs` has them, lighter: a tap plays the row in
// its list's context; the row playing has a green title; the heart says (and sets) whether it is
// liked. (`TrackRow` itself is the engine's row, in Proto.swift; the view is `TrackRowView`.)
import SwiftUI

/// What plays a row, and which row plays.
enum TrackPlay {
    /// Liked Songs as Home and Recently played name it, and as Spotify names its context.
    static let likedSongsUri = "spotify:collection:tracks"

    /// What plays row `index` of `rows`: its list's context from that row, told apart from another
    /// copy of the track by its uid; with no context (search results), the track alone. `nil` past
    /// the end. (`play_request`.)
    static func request(rows: [TrackRow], context: String?, index: Int) -> Request? {
        guard rows.indices.contains(index) else { return nil }
        let row = rows[index]
        guard let context else { return .playUri(uri: row.uri) }
        return .playContext(contextUri: context, trackUri: row.uri, trackUid: row.uid, shuffle: nil)
    }

    /// The context Liked Songs play in.
    static func likedContext(_ username: String) -> String {
        "spotify:user:\(username):collection"
    }

    /// Whether `row` is what's playing: the same track, and in a list with a context, the same
    /// context. (`is_playing_row`.)
    static func isPlaying(_ row: TrackRow, context: String?, player: PlayerState?) -> Bool {
        guard let player, player.track?.uri == row.uri else { return false }
        return context == nil || player.contextUri == context
    }

    /// A duration as `m:ss`, the seconds rounded down.
    static func duration(_ ms: UInt64) -> String {
        let s = ms / 1000
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// The rows of a page's track list, each playing in `context`. `covers` shows each row's own
/// cover (an album's rows share the header's).
struct TrackList: View {
    let page: PageRequest
    let reply: PageReply
    let rows: [TrackRow]
    let context: String?
    var covers = true

    @Environment(AppModel.self) private var model
    @Environment(PageStore.self) private var store

    var body: some View {
        if rows.isEmpty {
            Text(PageText.noSongs).foregroundStyle(.secondary).padding(16)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    TrackRowView(
                        row: row,
                        cover: covers,
                        playing: TrackPlay.isPlaying(row, context: context, player: player),
                        liked: store.isLiked(row.uri, on: page)
                    ) {
                        if let req = TrackPlay.request(rows: rows, context: context, index: index) {
                            model.send(req, "play")
                        }
                    }
                }
            }
            .onAppear { store.askLiked(page, reply: reply, rows: rows) }
            .onChange(of: reply.fetchedAtMs) { store.askLiked(page, reply: reply, rows: rows) }
        }
    }

    /// The player as this list sees it: Spotify also names Liked Songs' context
    /// `spotify:collection:tracks`, which plays the same rows.
    private var player: PlayerState? {
        guard var player = model.state?.player else { return nil }
        if page == .liked, player.contextUri == TrackPlay.likedSongsUri { player.contextUri = context }
        return player
    }
}

struct TrackRowView: View {
    let row: TrackRow
    var cover = true
    let playing: Bool
    let liked: Bool?
    let play: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: play) {
                HStack(spacing: 12) {
                    if cover {
                        CoverImage(row.images, points: 44).square(44)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title)
                            .foregroundStyle(playing ? Theme.green : .primary)
                            .lineLimit(1)
                        Text(row.artists.map(\.name).joined(separator: ", "))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(playing ? .isSelected : [])
            HeartButton(uri: row.uri, liked: liked)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }
}
