// Now Playing, the sheet the mini player opens: the cover, the title (to its album) over the
// artists (to their pages), the heart, the scrubber, shuffle / previous / play-pause / next /
// repeat, the quality badge (or what the player is up to) and the output picker, as the desktop's
// bottom bar has them; under that, the side panel's Queue, Lyrics and Credits. Pages open inside
// the sheet. While the engine or Soloist is away it shows the player halted, its controls off.
import SwiftUI

struct NowPlayingView: View {
    enum Panel: String, CaseIterable, Identifiable {
        case queue = "Queue"
        case lyrics = "Lyrics"
        case credits = "Credits"
        var id: Self { self }
    }

    static let nothingPlaying = "Nothing playing"
    /// The panels' place in the scroll view.
    static let panels = "panels"
    /// What says Soloist is on its way back, or another device plays (bottom_bar.rs).
    static let reconnectingPlayer = "Reconnecting player…"
    static let elsewhere = "Playing on another device"

    @Environment(AppModel.self) private var model
    @Environment(PageStore.self) private var store
    @State private var path: [PageRequest] = []
    @State private var panel = Launch.panel ?? .queue

    var body: some View {
        let player = model.shownPlayer
        NavigationStack(path: $path) {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 20) {
                        VStack(spacing: 18) {
                            cover(player?.track)
                            titles(player)
                            if let player, player.track != nil {
                                ScrubBar(player: player, onSeek: seek(player))
                            }
                            transport(player)
                            statusRow(player)
                        }
                        .padding(.horizontal, 24)
                        Picker("Panel", selection: $panel) {
                            ForEach(Panel.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, 16)
                        .id(NowPlayingView.panels)
                        switch panel {
                        case .queue: QueueView()
                        case .lyrics: LyricsView(player: player, seek: player.flatMap(seek))
                        case .credits: CreditsView(player: player)
                        }
                    }
                    .padding(.bottom, 24)
                }
                .task {
                    #if DEBUG
                    // `-nowPlayingPanel`: the panel in view, for screenshots without taps.
                    if Launch.panel != nil {
                        try? await Task.sleep(for: .seconds(1))
                        scroll.scrollTo(NowPlayingView.panels, anchor: .top)
                    }
                    #endif
                }
            }
            // No close button: the sheet's drag indicator and a swipe down close it (a toolbar
            // button sat on the content scrolled under the bar).
            .pageBackground()
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: PageRequest.self) { PageDestination(req: $0) }
        }
    }

    /// Whether the player takes commands.
    private var live: Bool { model.live }

    private func seek(_ player: PlayerState) -> ((UInt64) -> Void)? {
        guard live, player.actions.seek, player.track?.durationMs != nil else { return nil }
        return { model.send(.seek(positionMs: $0), "seek") }
    }

    private func cover(_ track: NowPlaying?) -> some View {
        CoverImage(track?.coverUrl.map { [PageImage(url: $0, width: nil)] } ?? [], points: 360)
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .clipShape(.rect(cornerRadius: 8))
            .shadow(color: .black.opacity(0.4), radius: 16, y: 8)
            .padding(.top, 20)  // Clear of the sheet's drag indicator.
    }

    @ViewBuilder private func titles(_ player: PlayerState?) -> some View {
        if let player, let track = player.track {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    link(Text(track.title).font(.title2.weight(.bold)), to: track.albumUri.flatMap(album))
                    artists(track)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HeartButton(uri: track.uri, liked: store.liked[track.uri] ?? player.liked, size: .title2)
            }
        } else {
            Text(NowPlayingView.nothingPlaying)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The artists, each to its page: one is a link, several a menu of them.
    @ViewBuilder private func artists(_ track: NowPlaying) -> some View {
        let names = Text(track.artists.joined(separator: ", ")).font(.body).foregroundStyle(.secondary)
        let pages = track.artists.enumerated().compactMap { i, name -> (name: String, uri: String)? in
            guard i < track.artistUris.count, track.artistUris[i].hasPrefix("spotify:artist:") else { return nil }
            return (name, track.artistUris[i])
        }
        if pages.count > 1 {
            Menu {
                ForEach(pages, id: \.uri) { page in
                    Button(page.name) { path.append(.artist(uri: page.uri)) }
                }
            } label: {
                names.lineLimit(1)
            }
            .buttonStyle(.plain)
        } else {
            link(names, to: pages.first.map { .artist(uri: $0.uri) })
        }
    }

    private func album(_ uri: String) -> PageRequest? {
        uri.hasPrefix("spotify:album:") ? .album(uri: uri) : nil
    }

    @ViewBuilder private func link(_ text: Text, to page: PageRequest?) -> some View {
        if let page {
            Button { path.append(page) } label: { text.lineLimit(1) }.buttonStyle(.plain)
        } else {
            text.lineLimit(1)
        }
    }

    private func transport(_ player: PlayerState?) -> some View {
        let actions = player?.actions
        let on = live && player?.track != nil
        let playing = player?.isPlaying ?? false
        let shuffle = player?.shuffle ?? false
        let mode = player?.repeat ?? .off
        return HStack {
            control("Shuffle", "shuffle", tint: shuffle ? Theme.green : .primary,
                    enabled: on && actions?.shuffle == true) {
                model.send(.setShuffle(on: !shuffle), "change shuffle")
            }
            Spacer()
            control("Previous", "backward.fill", size: .title, enabled: on && actions?.skipPrev == true) {
                model.send(.prev, "go back")
            }
            Spacer()
            control(playing ? "Pause" : "Play", playing ? "pause.circle.fill" : "play.circle.fill",
                    size: .system(size: 68), enabled: on && (actions?.play == true || actions?.pause == true)) {
                playing ? model.send(.pause, "pause") : model.send(.play, "play")
            }
            Spacer()
            control("Next", "forward.fill", size: .title, enabled: on && actions?.skipNext == true) {
                model.send(.next, "skip")
            }
            Spacer()
            control("Repeat", mode == .track ? "repeat.1" : "repeat", tint: mode == .off ? .primary : Theme.green,
                    enabled: on && actions?.setRepeat == true) {
                model.send(.setRepeat(mode: NowPlayingView.next(mode)), "change repeat")
            }
        }
    }

    /// Repeat's next mode on a tap: off, the list, the track (bottom_bar.rs `next_repeat`).
    nonisolated static func next(_ mode: Repeat) -> Repeat {
        switch mode {
        case .off: .context
        case .context: .track
        case .track: .off
        }
    }

    private func control(_ label: String, _ symbol: String, size: Font = .title3, tint: Color = .primary,
                         enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(size)
                .foregroundStyle(enabled ? tint : Color.secondary.opacity(0.5))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    /// The quality badge, or what the player is up to, and the output picker.
    private func statusRow(_ player: PlayerState?) -> some View {
        HStack {
            if let text = status(player) {
                Text(text).font(.footnote).foregroundStyle(.secondary)
            } else if let quality = player?.quality, player?.activeHere == true {
                Text(Quality.badge(quality))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(.secondary.opacity(0.5)))
            }
            Spacer()
            RoutePicker().frame(width: 44, height: 44)
        }
    }

    /// Soloist on its way back, or another device playing (bottom_bar.rs `status_line`).
    private func status(_ player: PlayerState?) -> String? {
        switch model.state?.soloist {
        case .starting, .reconnecting: return NowPlayingView.reconnectingPlayer
        default: break
        }
        guard let player, !player.activeHere, player.status == .playing || player.status == .paused else { return nil }
        return NowPlayingView.elsewhere
    }
}
