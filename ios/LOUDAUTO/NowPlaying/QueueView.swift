// What plays next, as the desktop's side panel lists it: a track list with covers and hearts,
// which plays nothing when tapped (the queue isn't a list to play from).
import SwiftUI

struct QueueView: View {
    static let nothingQueued = "Nothing queued"

    @Environment(AppModel.self) private var model
    @Environment(PageStore.self) private var store

    var body: some View {
        let queue = model.state?.queue ?? []
        if queue.isEmpty {
            Text(QueueView.nothingQueued)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(Array(queue.enumerated()), id: \.offset) { _, track in
                    TrackRowView(row: QueueView.row(track), playing: false, liked: store.liked[track.uri]) {}
                }
            }
            // Once per change of the queue, and again once connected.
            .task(id: Asked(uris: queue.map(\.uri), connected: model.link.connected)) {
                if model.link.connected { store.askLiked(uris: queue.map(\.uri)) }
            }
        }
    }

    private struct Asked: Equatable {
        let uris: [String]
        let connected: Bool
    }

    /// A queued track as a track list's row (side_panel.rs `queue_row`).
    nonisolated static func row(_ track: NowPlaying) -> TrackRow {
        let artists = track.artists.enumerated().map { i, name in
            Named(uri: i < track.artistUris.count ? track.artistUris[i] : "", name: name)
        }
        return TrackRow(uri: track.uri, uid: nil, title: track.title, artists: artists,
                        album: track.album.map { Named(uri: track.albumUri ?? "", name: $0) },
                        durationMs: track.durationMs ?? 0,
                        images: track.coverUrl.map { [PageImage(url: $0, width: nil)] } ?? [], addedAt: nil)
    }
}
