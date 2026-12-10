// An artist: the header image (dimmed) with the name over it, Start radio, the popular tracks
// (playing in the artist's context), then albums, singles and the artists fans also like, as
// shelves (crates/app/src/pages/artist.rs).
import SwiftUI

struct ArtistView: View {
    let uri: String
    @Environment(AppModel.self) private var model

    var body: some View {
        let req = PageRequest.artist(uri: uri)
        PageFrame(req: req) { reply in
            if case .artist(let artist) = reply.page {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        banner(artist)
                        Button("Start radio") {
                            model.send(.startRadio(seedUri: artist.uri), "start the radio")
                        }
                        .buttonStyle(.main)
                        .padding(16)
                        if !artist.topTracks.isEmpty {
                            SectionTitle("Popular")
                            TrackList(page: req, reply: reply, rows: artist.topTracks, context: artist.uri)
                                .padding(.bottom, 20)
                        }
                        CardShelf(title: "Albums", cards: artist.albums)
                        CardShelf(title: "Singles", cards: artist.singles)
                        CardShelf(title: "Fans also like", cards: artist.related)
                    }
                }
                .navigationTitle(artist.name)
            } else {
                OtherPage()
            }
        }
        .pageBackground()
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The header image across the page, dimmed, with the name over its lower left; with none,
    /// the avatar over the name.
    @ViewBuilder private func banner(_ artist: ArtistPage) -> some View {
        if artist.header.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                CoverImage(artist.avatar, points: 160).frame(width: 160, height: 160).clipShape(.circle)
                    .frame(maxWidth: .infinity)
                Text(artist.name).font(.largeTitle.bold())
            }
            .padding(.horizontal, 16)
        } else {
            CoverImage(artist.header, points: 440)
                .frame(height: 240)
                .overlay(Color.black.opacity(0.35))
                .overlay(alignment: .bottomLeading) {
                    Text(artist.name).font(.largeTitle.bold()).lineLimit(2).padding(16)
                }
        }
    }
}
