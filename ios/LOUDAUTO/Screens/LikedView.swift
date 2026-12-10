// Liked Songs: the count, then the tracks with their covers, which play in the account's
// collection (`spotify:user:<username>:collection`); until the engine says whose they are, rows
// play alone. Every row is liked by definition (crates/app/src/pages/liked.rs).
import SwiftUI

struct LikedView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        PageFrame(req: .liked) { reply in
            if case .liked(let liked) = reply.page {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Liked Songs").font(.largeTitle.bold()).padding(.horizontal, 16)
                        Text(PageText.songs(liked.total))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 16)
                        TrackList(page: .liked, reply: reply, rows: liked.tracks,
                                  context: model.state?.username.map(TrackPlay.likedContext))
                    }
                }
            } else {
                OtherPage()
            }
        }
        .pageBackground()
        .navigationBarTitleDisplayMode(.inline)
    }
}
