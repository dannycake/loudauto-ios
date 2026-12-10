// A playlist: its cover, name, description and count, then its tracks with their covers, which
// play in the playlist's context (crates/app/src/pages/playlist.rs).
import SwiftUI

struct PlaylistView: View {
    let uri: String

    var body: some View {
        let req = PageRequest.playlist(uri: uri)
        PageFrame(req: req) { reply in
            if case .playlist(let list) = reply.page {
                ScrollView {
                    VStack(spacing: 0) {
                        PageHeader(images: list.images, kind: "Playlist", title: list.name) {
                            let description = PageText.plainText(list.description)
                            if !description.isEmpty {
                                Text(description).foregroundStyle(.secondary)
                            }
                            Text(PageText.songs(list.total)).foregroundStyle(.secondary)
                        }
                        TrackList(page: req, reply: reply, rows: list.tracks, context: list.uri)
                    }
                }
                .navigationTitle(list.name)
            } else {
                OtherPage()
            }
        }
        .pageBackground()
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A playlist's or album's header: the cover, centred, over its kind, its name and `details`.
struct PageHeader<Details: View>: View {
    let images: [PageImage]
    let kind: String
    let title: String
    @ViewBuilder let details: () -> Details

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverImage(images, points: 220)
                .square(220, corner: 8)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 10)
            Text(kind).font(.footnote).foregroundStyle(.secondary)
            Text(title).font(.title.bold())
            details().font(.subheadline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }
}
