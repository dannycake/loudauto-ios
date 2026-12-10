// The current track's lyrics, as the desktop's side panel shows them. Synced ones follow the
// position: the current line in green, the rest secondary, kept centred unless the owner scrolled
// them in the last `ownerHold`; a tap on a line seeks to its start. Unsynced lyrics are plain
// text that just scrolls. Asked for once per track; a failure stays, with Retry.
import SwiftUI

struct LyricsView: View {
    static let noLyrics = "No lyrics"
    /// How long after the owner scrolls the lyrics they are left where the owner put them.
    static let ownerHold: TimeInterval = 5
    /// The lyrics' card: they scroll inside it, the player staying above.
    static let height: CGFloat = 380

    let player: PlayerState?
    /// Seeks to the milliseconds given; `nil` while the player can't.
    let seek: ((UInt64) -> Void)?

    @Environment(AppModel.self) private var model

    /// The line playing at `positionMs`: the last to start at or before it; `nil` before the first
    /// (side_panel.rs `current_line`).
    nonisolated static func currentLine(_ lines: [LyricLine], _ positionMs: UInt64) -> Int? {
        lines.lastIndex { $0.startMs <= positionMs }
    }

    nonisolated static func hasWords(_ line: LyricLine) -> Bool {
        !line.words.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        if let player, let uri = player.track?.uri, TrackExtras.isTrack(uri) {
            content(player, uri)
                .task(id: Asked(uri: uri, connected: model.link.connected)) {
                    if model.link.connected { await model.extras.askLyrics(uri) }
                }
        } else {
            Dim(LyricsView.noLyrics)
        }
    }

    @ViewBuilder private func content(_ player: PlayerState, _ uri: String) -> some View {
        switch model.extras.lyrics[uri] {
        case nil, .loading: LoadingView()
        case .failed(let why):
            Failed(why) { Task { await model.extras.askLyrics(uri, retry: true) } }
        case .ready(let lyrics?) where lyrics.lines.contains(where: LyricsView.hasWords):
            Group {
                if lyrics.synced {
                    SyncedLyrics(lyrics: lyrics, player: player, seek: seek)
                } else {
                    PlainLyrics(lyrics: lyrics)
                }
            }
            .frame(height: LyricsView.height)
            .background(.white.opacity(0.06), in: .rect(cornerRadius: 12))
            .padding(.horizontal, 16)
            .id(uri)
        // None, or only empty lines.
        case .ready: Dim(LyricsView.noLyrics)
        }
    }

    private struct Asked: Equatable {
        let uri: String
        let connected: Bool
    }
}

/// Synced lyrics following the player's position.
private struct SyncedLyrics: View {
    let lyrics: Lyrics
    let player: PlayerState
    let seek: ((UInt64) -> Void)?

    /// The line the scroll view is centred on.
    @State private var centred: Int?
    /// When the owner last scrolled the lyrics.
    @State private var scrolledAt: Date?

    var body: some View {
        // A quarter second: the highlight moves within that of the line's start.
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let current = player.shownPosition(nowMs()).flatMap { LyricsView.currentLine(lyrics.lines, $0) }
            lines(current)
                .onChange(of: current, initial: true) { follow(current) }
        }
    }

    private func lines(_ current: Int?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { i, line in
                    // An instrumental break: nothing to show or tap.
                    if LyricsView.hasWords(line) {
                        Text(line.words)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(i == current ? Theme.green : .secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture { seek?(line.startMs) }
                            .accessibilityAddTraits(i == current ? .isSelected : [])
                            .id(i)
                    }
                }
            }
            .padding(16)
            .scrollTargetLayout()
        }
        .scrollPosition(id: $centred, anchor: .center)
        .onScrollPhaseChange { _, phase in
            if phase == .interacting { scrolledAt = .now }
        }
        // Once the owner's hold is over, back to the current line.
        .task(id: scrolledAt) {
            guard scrolledAt != nil else { return }
            try? await Task.sleep(for: .seconds(LyricsView.ownerHold))
            guard !Task.isCancelled else { return }
            follow(player.shownPosition(nowMs()).flatMap { LyricsView.currentLine(lyrics.lines, $0) })
        }
    }

    /// Centres `line`, unless the owner scrolled within `ownerHold`.
    private func follow(_ line: Int?) {
        if let scrolledAt, Date.now.timeIntervalSince(scrolledAt) < LyricsView.ownerHold { return }
        guard let line, line != centred else { return }
        withAnimation(.easeInOut(duration: 0.3)) { centred = line }
    }
}

/// Unsynced lyrics: plain text, white, that scrolls.
private struct PlainLyrics: View {
    let lyrics: Lyrics

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { _, line in
                    if LyricsView.hasWords(line) {
                        Text(line.words).font(.title3.weight(.semibold))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
    }
}
