// The lock screen, Control Center and the headphones' buttons: what plays (title, artists, album,
// cover, duration and where playback is) in MPNowPlayingInfoCenter, and their commands sent to the
// engine as the app's own buttons send them; and the audio session's interruptions and route
// changes (AudioSessionWatch), as requests too. Only words and commands: never Soloist's audio.
import AVFoundation
import MediaPlayer
import UIKit

@MainActor
final class RemoteControl {
    /// A command from the system's controls.
    enum Command: Equatable, Sendable {
        case play, pause, toggle, next, previous, like
        case seek(UInt64)

        var control: Control {
            switch self {
            case .play: .play
            case .pause: .pause
            case .toggle: .toggle
            case .next: .next
            case .previous: .previous
            case .like: .like
            case .seek: .seek
            }
        }
    }

    /// A control on the lock screen, to be on or off.
    enum Control: Hashable, Sendable, CaseIterable {
        case play, pause, toggle, next, previous, seek, like
    }

    /// How long a command waits for the engine and Soloist to come back before it is dropped.
    static let waitForLive: Duration = .seconds(5)

    private let model: AppModel
    private var started = false
    /// The cover shown, and the URL it came from (or is coming from).
    private var artworkUrl: String?
    private var artwork: MPMediaItemArtwork?
    private var audioPolicy = AudioSessionWatch.Policy()

    init(model: AppModel) {
        self.model = model
    }

    /// Takes the system's commands and follows the shown player from now on. Call once, at launch.
    func start() {
        guard !started else { return }
        started = true
        RemoteControl.register(MPRemoteCommandCenter.shared()) { [weak self] command in
            // The system calls on the main thread; were it not to, the command still goes.
            guard Thread.isMainThread else {
                Task { @MainActor in _ = self?.handle(command) }
                return .success
            }
            return MainActor.assumeIsolated { self?.handle(command) ?? .commandFailed }
        }
        let session = AVAudioSession.sharedInstance()
        for name in [AVAudioSession.interruptionNotification, AVAudioSession.routeChangeNotification] {
            NotificationCenter.default.addObserver(forName: name, object: session, queue: .main) { [weak self] note in
                let event = AudioSessionWatch.event(note.name, note.userInfo)
                MainActor.assumeIsolated { if let event { self?.audioSession(event) } }
            }
        }
        follow()
    }

    /// The lock screen's words for `player` at `nowMs`: empty with no track. The rate is 0 unless
    /// it plays, so a paused (or halted) player's clock stands still there.
    nonisolated static func nowPlayingInfo(_ player: PlayerState, nowMs: Int64) -> [String: Any] {
        guard let track = player.track else { return [:] }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artists.joined(separator: ", "),
            MPMediaItemPropertyIsExplicit: track.explicit,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyPlaybackRate: player.status == .playing ? (player.position?.speed ?? 1) : 0.0,
        ]
        if let album = track.album { info[MPMediaItemPropertyAlbumTitle] = album }
        if let duration = track.durationMs { info[MPMediaItemPropertyPlaybackDuration] = Double(duration) / 1000 }
        if let at = player.shownPosition(nowMs) { info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = Double(at) / 1000 }
        return info
    }

    /// The controls on for `player`: none with no track shown; play, pause and play/pause whenever
    /// one is, even while the engine or Soloist is away (a command then waits for them, so a
    /// woken app can be told to resume); the rest while the player takes commands and allows them.
    nonisolated static func enabled(_ player: PlayerState?, live: Bool) -> Set<Control> {
        guard let player, let track = player.track else { return [] }
        var on: Set<Control> = [.play, .pause, .toggle]
        guard live else { return on }
        let a = player.actions
        if a.skipNext { on.insert(.next) }
        if a.skipPrev { on.insert(.previous) }
        if a.seek, track.durationMs != nil { on.insert(.seek) }
        on.insert(.like)
        return on
    }

    /// What the system is told of `command` at once: nothing to act on with no track shown, a
    /// failure for a control that is off, else success (the request goes on its own).
    nonisolated static func status(_ command: Command, _ player: PlayerState?, live: Bool) -> MPRemoteCommandHandlerStatus {
        guard player?.track != nil else { return .noActionableNowPlayingItem }
        return enabled(player, live: live).contains(command.control) ? .success : .commandFailed
    }

    /// Sends `request` once `live()` is true: at once if it is; else after `check()` (the link
    /// checked now), as soon as it turns true within `within`. Nothing is sent if it doesn't.
    /// Whether it was sent.
    @discardableResult
    static func sendWhenLive(_ request: Request, live: @escaping @MainActor () -> Bool, check: () -> Void,
                             within: Duration, send: (Request) -> Void) async -> Bool {
        if !live() {
            check()
            guard await waitLive(live, within: within) else { return false }
        }
        send(request)
        return true
    }

    /// Waits until `live()` is true, watching what it reads (no polling), for `bound` at most.
    /// Whether it came true.
    static func waitLive(_ live: @escaping @MainActor () -> Bool, within bound: Duration) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: bound)
        while !live() {
            guard ContinuousClock.now < deadline else { return false }
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                let once = Once(c)
                withObservationTracking { _ = live() } onChange: { once.resume() }
                Task {
                    try? await Task.sleep(until: deadline, clock: .continuous)
                    once.resume()
                }
            }
        }
        return true
    }

    // MARK: -

    /// Keeps the info and the commands up to date with the shown player and whether it takes
    /// commands.
    private func follow() {
        withObservationTracking {
            _ = model.live
            _ = model.shownPlayer
        } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
        enableCommands()
        publish()
    }

    /// Each command on or off as `enabled` says.
    private func enableCommands() {
        let center = MPRemoteCommandCenter.shared()
        let player = model.shownPlayer
        let on = RemoteControl.enabled(player, live: model.live)
        center.playCommand.isEnabled = on.contains(.play)
        center.pauseCommand.isEnabled = on.contains(.pause)
        center.togglePlayPauseCommand.isEnabled = on.contains(.toggle)
        center.nextTrackCommand.isEnabled = on.contains(.next)
        center.previousTrackCommand.isEnabled = on.contains(.previous)
        center.changePlaybackPositionCommand.isEnabled = on.contains(.seek)
        center.likeCommand.isEnabled = on.contains(.like)
        center.likeCommand.isActive = player?.liked == true
    }

    /// The shown player's info, with its cover once it has come.
    private func publish() {
        guard let player = model.shownPlayer, let track = player.track else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        loadArtwork(track.coverUrl)
        var info = RemoteControl.nowPlayingInfo(player, nowMs: nowMs())
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// Fetches the cover at `url` through the app's covers (fetched and decoded off the main
    /// actor), then publishes again with it.
    private func loadArtwork(_ url: String?) {
        guard url != artworkUrl else { return }
        artworkUrl = url
        artwork = nil
        guard let url else { return }
        Task { [weak self] in
            guard let image = await Covers.shared.load(url), let self, self.artworkUrl == url else { return }
            self.artwork = RemoteControl.artwork(image)
            self.publish()
        }
    }

    /// What the system is told of `command`; when it can go, its request is sent, once the
    /// engine and Soloist are back if they are away (the link checked now, `waitForLive` at most).
    private func handle(_ command: Command) -> MPRemoteCommandHandlerStatus {
        let player = model.shownPlayer
        let status = RemoteControl.status(command, player, live: model.live)
        guard status == .success else { return status }
        let (request, what): (Request, String) = switch command {
        case .play: (.play, "play")
        case .pause: (.pause, "pause")
        case .toggle: player?.isPlaying == true ? (.pause, "pause") : (.play, "play")
        case .next: (.next, "skip")
        case .previous: (.prev, "go back")
        case .seek(let ms): (.seek(positionMs: ms), "seek")
        // The track shown, never whatever plays when the engine gets to it.
        case .like: (.toggleHeart(uri: player?.track?.uri), "change the heart")
        }
        // Soloist plays into the session: make sure it is active before asking it to play.
        if case .play = request { RemoteControl.activateAudio() }
        send(request, what, for: "\(command)")
        return .success
    }

    /// Sends `request` once the engine and Soloist are back if they are away (the link checked
    /// now, `waitForLive` at most); `label` names it in the log if it isn't sent.
    private func send(_ request: Request, _ what: String, for label: String) {
        Task { [model] in
            let sent = await RemoteControl.sendWhenLive(
                request, live: { model.live }, check: { model.link.checkNow() },
                within: RemoteControl.waitForLive, send: { model.send($0, what) })
            if !sent { RemoteControl.log("\(label) not sent: the player wasn't back within 5 s") }
        }
    }

    /// An interruption or a route change: paused or resumed as `AudioSessionWatch.Policy` says.
    private func audioSession(_ event: AudioSessionWatch.Event) {
        let player = model.shownPlayer
        let playing = player?.isPlaying == true
        let here = player?.activeHere == true
        guard let action = audioPolicy.action(event, playing: playing, here: here) else { return }
        RemoteControl.log("\(event): \(action)")
        switch action {
        case .pause:
            send(.pause, "pause", for: "\(event)")
        case .resume:
            RemoteControl.activateAudio()
            send(.play, "play", for: "\(event)")
        }
    }

    /// Activates the app's audio session (Soloist's output); cheap when it is already active.
    private static func activateAudio() {
        do {
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            log("couldn't activate the audio session: \(error)")
        }
    }

    nonisolated static func log(_ line: String) {
        FileHandle.standardError.write(Data("RemoteControl: \(line)\n".utf8))
    }

    /// The artwork for `image`. Nonisolated: the system asks for it off the main thread, and a
    /// closure made on the main actor would trap there.
    private nonisolated static func artwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    /// The commands' handlers, made off the main actor for the same reason: each passes its
    /// command on to `send`.
    private nonisolated static func register(_ center: MPRemoteCommandCenter,
                                             send: @escaping @Sendable (Command) -> MPRemoteCommandHandlerStatus) {
        let simple: [(MPRemoteCommand, Command)] = [
            (center.playCommand, .play),
            (center.pauseCommand, .pause),
            (center.togglePlayPauseCommand, .toggle),
            (center.nextTrackCommand, .next),
            (center.previousTrackCommand, .previous),
            (center.likeCommand, .like),
        ]
        for (command, sent) in simple {
            command.addTarget { _ in send(sent) }
        }
        center.changePlaybackPositionCommand.addTarget { event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            return send(.seek(UInt64(max(event.positionTime, 0) * 1000)))
        }
        center.likeCommand.localizedTitle = "Liked Songs"
    }
}

/// Resumes a continuation once, whichever of its wakers comes first.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?

    init(_ continuation: CheckedContinuation<Void, Never>) {
        self.continuation = continuation
    }

    func resume() {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume()
    }
}
