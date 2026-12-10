// Recently played: the albums, playlists, artists and tracks played lately, as cards
// (crates/app/src/pages/recents.rs).
import SwiftUI

struct RecentsView: View {
    static let nothingPlayed = "Nothing played lately."

    var body: some View {
        PageFrame(req: .recents) { reply in
            if case .recents(let cards) = reply.page {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Recently played").font(.largeTitle.bold()).padding(.horizontal, 16)
                        if cards.isEmpty {
                            Text(RecentsView.nothingPlayed).foregroundStyle(.secondary).padding(.horizontal, 16)
                        }
                        CardGrid(cards: cards)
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
