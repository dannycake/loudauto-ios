// Cards (crates/app/src/pages/cards.rs): a cover over a title and a dim subtitle. A tap opens the
// card's page on the tab's stack; a track's plays. Kinds with no page here aren't shown. A shelf is
// a titled row of them that scrolls sideways; a grid fills the page (Recently played).
import SwiftUI

enum CardAction {
    /// The page a card opens; `nil` for a track, which plays instead, and for what has no page.
    static func page(_ card: Card) -> PageRequest? {
        if card.uri == TrackPlay.likedSongsUri { return .liked }
        switch card.kind {
        case .album: return .album(uri: card.uri)
        case .playlist: return .playlist(uri: card.uri)
        case .artist: return .artist(uri: card.uri)
        case .track, .other: return nil
        }
    }

    static func isShown(_ card: Card) -> Bool { card.kind != .other }
}

/// A section's title.
struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.title3.bold())
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
    }
}

struct CardShelf: View {
    let title: String
    let cards: [Card]

    var body: some View {
        let shown = cards.filter(CardAction.isShown)
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(title)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(Array(shown.enumerated()), id: \.offset) { _, card in
                            CardView(card: card, side: CardView.side)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, 20)
        }
    }
}

/// Cards in two columns.
struct CardGrid: View {
    let cards: [Card]

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .top),
                            GridItem(.flexible(), spacing: 12, alignment: .top)], spacing: 16) {
            ForEach(Array(cards.filter(CardAction.isShown).enumerated()), id: \.offset) { _, card in
                CardView(card: card, side: nil)
            }
        }
        .padding(.horizontal, 16)
    }
}

struct CardView: View {
    /// A shelf card's cover, in points.
    static let side: CGFloat = 140

    let card: Card
    /// The cover's side; `nil` fills the width given.
    let side: CGFloat?

    @Environment(AppModel.self) private var model

    var body: some View {
        if let page = CardAction.page(card) {
            NavigationLink(value: page) { face }.buttonStyle(.plain)
        } else {
            Button { model.send(.playUri(uri: card.uri), "play") } label: { face }.buttonStyle(.plain)
        }
    }

    private var face: some View {
        VStack(alignment: .leading, spacing: 6) {
            cover
            Text(card.title).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(PageText.plainText(card.subtitle))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
        }
        .frame(width: side)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var cover: some View {
        let round = card.kind == .artist
        let image = CoverImage(card.images, points: side ?? 180)
            .aspectRatio(1, contentMode: .fit)
            .frame(width: side, height: side)
        if round {
            image.clipShape(.circle)
        } else {
            image.clipShape(.rect(cornerRadius: 6))
        }
    }
}
