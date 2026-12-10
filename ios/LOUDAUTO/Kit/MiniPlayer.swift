// The player under the tabs (the tab bar's bottom accessory): cover, title, artists, play/pause,
// and a thin line for where playback has got to. A tap opens `onOpen` (the Now Playing sheet).
// While the engine or Soloist is away it shows the player halted, as the desktop's bar does.
import SwiftUI

struct MiniPlayer: View {
    let onOpen: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        let player = model.shownPlayer
        HStack(spacing: 10) {
            if let track = player?.track {
                CoverImage(track.coverUrl.map { [PageImage(url: $0, width: nil)] } ?? [], points: 32)
                    .square(32)
                VStack(alignment: .leading, spacing: 0) {
                    Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    if placement != .inline {
                        Text(track.artists.joined(separator: ", "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("Nothing playing")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            playPause(player)
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .overlay(alignment: .bottom) {
            if let player, player.track != nil {
                ScrubBar(player: player, thin: true).padding(.horizontal, 16)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .accessibilityAddTraits(.isButton)
    }

    private func playPause(_ player: PlayerState?) -> some View {
        let playing = player?.isPlaying ?? false
        let allowed = model.live && (playing ? player?.actions.pause : player?.actions.play) == true
        return Button {
            playing ? model.send(.pause, "pause") : model.send(.play, "play")
        } label: {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.title3)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!allowed)
        .accessibilityLabel(playing ? "Pause" : "Play")
    }
}
