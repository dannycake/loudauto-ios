// Home: the greeting, then Spotify's sections (Jump back in, Made For you, …), each a shelf of
// cards (crates/app/src/pages/home.rs).
import SwiftUI

struct HomeView: View {
    let openSettings: () -> Void

    var body: some View {
        PageFrame(req: .home) { reply in
            if case .home(let home) = reply.page {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(home.greeting)
                            .font(.largeTitle.bold())
                            .padding(.horizontal, 16)
                            .padding(.bottom, 16)
                        ForEach(Array(home.sections.enumerated()), id: \.offset) { _, section in
                            CardShelf(title: section.title, cards: section.cards)
                        }
                    }
                }
            } else {
                OtherPage()
            }
        }
        .pageBackground()
        .toolbar { SettingsButton(open: openSettings) }
    }
}
