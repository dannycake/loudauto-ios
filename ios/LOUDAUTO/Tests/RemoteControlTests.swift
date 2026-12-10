import MediaPlayer
import Testing

@testable import LOUDAUTO

import Observation

private let none = Actions(play: false, pause: false, skipNext: false, skipPrev: false, seek: false,
                           shuffle: false, setRepeat: false, addToQueue: false)

/// "nerve" by 2hollis, at 61 s when the clock reads `at`, in `status`.
private func player(_ status: PlayStatus, at: Int64 = 1_000_000, actions: Actions = none,
                    explicit: Bool = false) -> PlayerState {
    let track = NowPlaying(uri: "spotify:track:nerve", title: "nerve", artists: ["2hollis"],
                           artistUris: ["spotify:artist:2hollis"], album: "star", albumUri: "spotify:album:star",
                           durationMs: 180_000, coverUrl: nil, explicit: explicit)
    return PlayerState(track: track, status: status, activeHere: true, contextUri: nil,
                       position: Position(positionMs: 61_000, timestampMs: at, speed: 1), volume: 40,
                       shuffle: false, repeat: .off, actions: actions, liked: nil, quality: nil)
}

/// The lock screen's title, artist, album, duration and where playback is, from the player.
@Test func nowPlayingInfoFromPlayer() {
    let info = RemoteControl.nowPlayingInfo(player(.playing), nowMs: 1_000_000)
    #expect(info[MPMediaItemPropertyTitle] as? String == "nerve")
    #expect(info[MPMediaItemPropertyArtist] as? String == "2hollis")
    #expect(info[MPMediaItemPropertyAlbumTitle] as? String == "star")
    #expect(info[MPMediaItemPropertyPlaybackDuration] as? Double == 180.0)
    #expect(info[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double == 61.0)
    #expect(info[MPNowPlayingInfoPropertyPlaybackRate] as? Double == 1.0)
}

/// The lock screen's explicit mark follows the track's rating.
@Test func nowPlayingInfoExplicit() {
    let rated = RemoteControl.nowPlayingInfo(player(.playing, explicit: true), nowMs: 1_000_000)
    #expect(rated[MPMediaItemPropertyIsExplicit] as? Bool == true)
    let clean = RemoteControl.nowPlayingInfo(player(.playing), nowMs: 1_000_000)
    #expect(clean[MPMediaItemPropertyIsExplicit] as? Bool == false)
}

/// Elapsed is where playback has got to now; paused (or halted), the lock screen's clock stands.
@Test func nowPlayingInfoMovesOnAndStops() {
    let later = RemoteControl.nowPlayingInfo(player(.playing), nowMs: 1_002_500)
    #expect(later[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double == 63.5)
    let paused = RemoteControl.nowPlayingInfo(player(.paused), nowMs: 1_002_500)
    #expect(paused[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double == 61.0)
    #expect(paused[MPNowPlayingInfoPropertyPlaybackRate] as? Double == 0.0)
}

private let all = Actions(play: true, pause: true, skipNext: true, skipPrev: true, seek: true,
                          shuffle: true, setRepeat: true, addToQueue: true)

/// Nothing shown: every control off. A track shown while the player is away: play, pause and
/// play/pause stay on (a woken app can be told to resume); the rest wait for it, and its actions.
@Test func enabledControls() {
    #expect(RemoteControl.enabled(nil, live: true).isEmpty)
    var empty = player(.paused, actions: all)
    empty.track = nil
    #expect(RemoteControl.enabled(empty, live: true).isEmpty)
    #expect(RemoteControl.enabled(player(.paused, actions: all), live: false) == [.play, .pause, .toggle])
    #expect(RemoteControl.enabled(player(.paused, actions: none), live: false) == [.play, .pause, .toggle])
    #expect(RemoteControl.enabled(player(.playing, actions: all), live: true) == Set(RemoteControl.Control.allCases))
    #expect(RemoteControl.enabled(player(.playing, actions: none), live: true) == [.play, .pause, .toggle, .like])
}

/// What the system is told at once.
@Test func commandStatus() {
    #expect(RemoteControl.status(.play, nil, live: true) == .noActionableNowPlayingItem)
    #expect(RemoteControl.status(.toggle, player(.paused), live: false) == .success)
    #expect(RemoteControl.status(.next, player(.paused, actions: all), live: false) == .commandFailed)
    #expect(RemoteControl.status(.seek(1000), player(.paused, actions: all), live: true) == .success)
    #expect(RemoteControl.status(.next, player(.paused, actions: none), live: true) == .commandFailed)
}

@MainActor
@Observable
private final class FakeLive {
    var live = false
    var checks = 0
    var sent: [Request] = []
}

/// Not live: the link is checked, and the command goes once the player is back.
@MainActor
@Test func commandWaitsForLive() async {
    let fake = FakeLive()
    Task {
        try? await Task.sleep(for: .milliseconds(100))
        fake.live = true
    }
    let sent = await RemoteControl.sendWhenLive(.play, live: { fake.live }, check: { fake.checks += 1 },
                                                within: .seconds(5), send: { fake.sent.append($0) })
    let (checks, requests) = (fake.checks, fake.sent)
    #expect(sent)
    #expect(checks == 1)
    #expect(requests == [.play])
}

/// Still not live at the bound: nothing is sent.
@MainActor
@Test func commandDroppedIfNeverLive() async {
    let fake = FakeLive()
    let start = ContinuousClock.now
    let sent = await RemoteControl.sendWhenLive(.play, live: { fake.live }, check: { fake.checks += 1 },
                                                within: .milliseconds(200), send: { fake.sent.append($0) })
    let waited = ContinuousClock.now - start
    let (checks, requests) = (fake.checks, fake.sent)
    #expect(!sent)
    #expect(checks == 1)
    #expect(requests.isEmpty)
    #expect(waited >= .milliseconds(200))
    #expect(waited < .seconds(2))
}

/// Live: sent at once, the link left alone.
@MainActor
@Test func commandSentAtOnceWhenLive() async {
    let fake = FakeLive()
    fake.live = true
    let sent = await RemoteControl.sendWhenLive(.next, live: { fake.live }, check: { fake.checks += 1 },
                                                within: .milliseconds(10), send: { fake.sent.append($0) })
    let (checks, requests) = (fake.checks, fake.sent)
    #expect(sent)
    #expect(checks == 0)
    #expect(requests == [.next])
}
