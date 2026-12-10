// An album: its cover, name, artists (each opening its page), year and label, then its tracks,
// which play in the album's context. The rows leave their covers out: each would repeat the one
// in the header (crates/app/src/pages/album.rs).
import SwiftUI

struct AlbumView: View {
    let uri: String

    var body: some View {
        let req = PageRequest.album(uri: uri)
        PageFrame(req: req) { reply in
            if case .album(let album) = reply.page {
                ScrollView {
                    VStack(spacing: 0) {
                        PageHeader(images: album.images, kind: "Album", title: album.name) {
                            ArtistLinks(artists: album.artists)
                            let meta = AlbumView.metaLine(album.releaseDate, album.label)
                            if !meta.isEmpty { Text(meta).foregroundStyle(.secondary) }
                        }
                        TrackList(page: req, reply: reply, rows: album.tracks, context: album.uri, covers: false)
                    }
                }
                .navigationTitle(album.name)
            } else {
                OtherPage()
            }
        }
        .pageBackground()
        .navigationBarTitleDisplayMode(.inline)
    }

    /// `2025 · deadAir`: the release's year and its label, either left out when unknown.
    static func metaLine(_ releaseDate: String, _ label: String) -> String {
        [String(releaseDate.prefix(4)), label.trimmingCharacters(in: .whitespaces)]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}

/// An album's artists, each a link to its page (those that are artists).
struct ArtistLinks: View {
    let artists: [Named]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(artists.enumerated()), id: \.offset) { i, artist in
                if i > 0 { Text(", ") }
                if artist.uri.hasPrefix("spotify:artist:") {
                    NavigationLink(value: PageRequest.artist(uri: artist.uri)) {
                        Text(artist.name).fontWeight(.semibold)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(artist.name)
                }
            }
        }
        .lineLimit(1)
    }
}
