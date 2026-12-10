// Where playback has got to, as a bar: a thin line (the mini player's), or a scrubber with the
// times either side that seeks where it is let go, and stays there until the engine's next
// position (or `ScrubBar.hold`), as the desktop's bar does.
import SwiftUI

extension Position {
    /// Where playback is at `nowMs`, going on from the anchor at its speed (playback's `Position::at`).
    func at(_ nowMs: Int64) -> UInt64 {
        let elapsed = Double(max(nowMs - timestampMs, 0))
        return positionMs + UInt64(elapsed * max(speed, 0))
    }
}

extension PlayerState {
    var isPlaying: Bool { status == .playing || status == .buffering }

    /// Where the bar shows playback at `nowMs`: moving while playing, held otherwise.
    func shownPosition(_ nowMs: Int64) -> UInt64? {
        guard let position else { return nil }
        return status == .playing ? position.at(nowMs) : position.positionMs
    }

    /// This player stopped where it had got to at `nowMs` (engine-ipc's `PlayerState::halted`):
    /// what the app shows while the engine or Soloist is away, so nothing claims to play.
    func halted(_ nowMs: Int64) -> PlayerState {
        guard isPlaying else { return self }
        var halted = self
        halted.status = .paused
        halted.position = position.map { Position(positionMs: $0.at(nowMs), timestampMs: nowMs, speed: $0.speed) }
        return halted
    }
}

struct ScrubBar: View {
    /// How long a seek is shown before the engine has said where playback is (bottom_bar.rs `HOLD`).
    static let hold: TimeInterval = 3
    let player: PlayerState
    /// A thin line, not to be dragged.
    var thin = false
    /// Seeks to the milliseconds given; `nil` for a bar that can't.
    var onSeek: ((UInt64) -> Void)?

    /// Where the finger holds the bar, 0…1, while it drags.
    @State private var dragging: Double?
    /// Where the bar was let go, 0…1, and when: shown until the engine's position moves.
    @State private var held: (fraction: Double, at: Date)?

    private var duration: UInt64 { player.track?.durationMs ?? 0 }

    var body: some View {
        TimelineView(.periodic(from: .now, by: thin ? 1 : 0.5)) { _ in
            let at = player.shownPosition(nowMs()) ?? 0
            let fraction = duration > 0 ? min(Double(at) / Double(duration), 1) : 0
            if thin {
                line(fraction)
            } else {
                scrubber(fraction, at: at)
            }
        }
    }

    private func line(_ fraction: Double) -> some View {
        GeometryReader { g in
            Capsule().fill(.white.opacity(0.2))
                .overlay(alignment: .leading) {
                    Capsule().fill(.white).frame(width: g.size.width * fraction)
                }
        }
        .frame(height: 2)
        .accessibilityHidden(true)
    }

    private func scrubber(_ fraction: Double, at: UInt64) -> some View {
        let hold = held.flatMap { Date.now.timeIntervalSince($0.at) < ScrubBar.hold ? $0.fraction : nil }
        let shown = dragging ?? hold ?? fraction
        let at = hold.map { UInt64($0 * Double(duration)) } ?? at
        return VStack(spacing: 4) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.2)).frame(height: 4)
                    Capsule().fill(.white).frame(width: g.size.width * shown, height: 4)
                    Circle().fill(.white).frame(width: 12, height: 12)
                        .offset(x: g.size.width * shown - 6)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        guard onSeek != nil, duration > 0 else { return }
                        dragging = min(max(v.location.x / g.size.width, 0), 1)
                    }
                    .onEnded { _ in
                        if let d = dragging, let onSeek {
                            held = (d, .now)
                            onSeek(UInt64(d * Double(duration)))
                        }
                        dragging = nil
                    })
            }
            .frame(height: 20)
            HStack {
                Text(TrackPlay.duration(dragging.map { UInt64($0 * Double(duration)) } ?? at))
                Spacer()
                Text(TrackPlay.duration(duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .onChange(of: player.position) { held = nil }
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue(TrackPlay.duration(at))
    }
}
