import Testing

@testable import LOUDAUTO

/// The engine's state: logged in, Soloist ready, the session up (its account named).
private func state(
    login: LoginStep = .loggedIn,
    soloist: SoloistHealth = .ready,
    session: SessionHealth = .ready,
    username: String? = "owner"
) -> EngineState {
    let actions = Actions(play: false, pause: false, skipNext: false, skipPrev: false, seek: false,
                          shuffle: false, setRepeat: false, addToQueue: false)
    let player = PlayerState(track: nil, status: .stopped, activeHere: true, contextUri: nil, position: nil,
                             volume: 40, shuffle: false, repeat: .off, actions: actions, liked: nil, quality: nil)
    return EngineState(player: player, queue: [], soloist: soloist, session: session, login: login,
                       settings: Settings(volume: 40, outputDevice: nil, autostart: false),
                       username: username, soloistExpiresInDays: nil)
}

private let prompt = LoginStep.prompt(url: "https://www.spotify.com/pair", code: "ABCD-EFGH")
private let crashed = SoloistHealth.failed(message: "Spotify Soloist keeps stopping (exit code 1).", logTail: "tail")

/// An expired build shows its screen whatever else is true: nothing runs.
@Test func expiredBeatsEverything() {
    let s = Screen.of
    #expect(s(0, nil, nil) == .expired)
    #expect(s(-3, "boot failed", state(login: .needed, soloist: crashed)) == .expired)
    #expect(s(0, nil, state()) == .expired)
    // Days left, or not known: on to the rest.
    #expect(s(1, nil, state()) == .main)
    #expect(s(nil, nil, state()) == .main)
    // Soloist itself saying so is the same screen.
    #expect(s(nil, nil, state(soloist: .expired(path: "/x"))) == .expired)
}

@Test func bootFailureThenStarting() {
    #expect(Screen.of(expiryDays: 90, bootFailed: "No Soloist API key", state: nil) == .bootFailed("No Soloist API key"))
    // No Welcome yet.
    #expect(Screen.of(expiryDays: 90, bootFailed: nil, state: nil) == .starting)
}

/// The login comes before anything Soloist or the session says, as on the desktop.
@Test func loginUnlessLoggedIn() {
    for step in [LoginStep.needed, prompt, .failed("Spotify refused the code.")] {
        #expect(Screen.of(expiryDays: 90, bootFailed: nil, state: state(login: step, soloist: crashed, username: nil)) == .login(step))
        #expect(Screen.of(expiryDays: 90, bootFailed: nil, state: state(login: step, soloist: .notPaired)) == .login(step))
    }
}

/// Soloist needing the owner, then the session before it has ever been up, then pairing.
@Test func statusScreensThenNotPaired() {
    #expect(Screen.of(expiryDays: 90, bootFailed: nil, state: state(soloist: crashed)) == .soloistFailed(message: "Spotify Soloist keeps stopping (exit code 1).", logTail: "tail"))
    #expect(Screen.of(expiryDays: 90, bootFailed: nil, state: state(soloist: .binaryMissing(path: "/p"))) == .soloistMissing(path: "/p"))
    #expect(Screen.of(expiryDays: 90, bootFailed: nil, state: state(soloist: crashed, session: .connecting, username: nil)) == .soloistFailed(message: "Spotify Soloist keeps stopping (exit code 1).", logTail: "tail"))
    let lost = SessionHealth.lost(retryInMs: 5000, reason: "dns")
    #expect(Screen.of(expiryDays: 90, bootFailed: nil, state: state(soloist: .notPaired, session: lost, username: nil)) == .session(lost))
    #expect(Screen.of(expiryDays: 90, bootFailed: nil, state: state(session: .connecting, username: nil)) == .session(.connecting))
    #expect(Screen.of(expiryDays: 90, bootFailed: nil, state: state(soloist: .notPaired)) == .notPaired)
    // Soloist on its way back is not a screen (the desktop's bar says it).
    #expect(Screen.of(expiryDays: 90, bootFailed: nil, state: state(soloist: .starting)) == .main)
    #expect(Screen.of(expiryDays: 90, bootFailed: nil, state: state(soloist: .reconnecting(attempt: 2, retryInMs: 2000))) == .main)
    // Once the session has been up, its going and coming back keeps the library in place.
    #expect(Screen.of(expiryDays: 90, bootFailed: nil, state: state(session: lost)) == .main)
    #expect(Screen.of(expiryDays: 90, bootFailed: nil, state: state(session: .connecting)) == .main)
}

/// No stored Spotify login, or no network at launch: the engine's own events at launch lead to
/// the login and the lost-session screens, neither a spinner.
@Test func launchWithoutLoginOrNetwork() {
    // The engine's Welcome at launch: LoggedIn until tried, the session connecting, no name.
    var launch = state(soloist: .starting, session: .connecting, username: nil)
    #expect(Screen.of(expiryDays: 90, bootFailed: nil, state: launch) == .session(.connecting))
    var noLogin = launch
    AppModel.apply(.login(.needed), to: &noLogin)
    #expect(Screen.of(expiryDays: 90, bootFailed: nil, state: noLogin) == .login(.needed))
    AppModel.apply(.session(.lost(retryInMs: 1000, reason: "connect timed out")), to: &launch)
    #expect(Screen.of(expiryDays: 90, bootFailed: nil, state: launch) == .session(.lost(retryInMs: 1000, reason: "connect timed out")))
    // The network comes: the session is ready and named.
    AppModel.apply(.session(.ready), to: &launch)
    AppModel.apply(.username("owner"), to: &launch)
    AppModel.apply(.soloist(.ready), to: &launch)
    #expect(Screen.of(expiryDays: 90, bootFailed: nil, state: launch) == .main)
}

/// Each event lands in the state as the desktop's `Shell::on_link` puts it.
@Test func eventsApply() {
    var s = state(username: nil)
    AppModel.apply(.login(prompt), to: &s)
    #expect(s.login == prompt)
    AppModel.apply(.soloist(.notPaired), to: &s)
    #expect(s.soloist == .notPaired)
    AppModel.apply(.session(.connecting), to: &s)
    #expect(s.session == .connecting)
    AppModel.apply(.username("owner"), to: &s)
    #expect(s.username == "owner")
    AppModel.apply(.expiry(days: 12), to: &s)
    #expect(s.soloistExpiresInDays == 12)
    AppModel.apply(.settings(Settings(volume: 70, outputDevice: nil, autostart: true)), to: &s)
    #expect(s.settings.volume == 70)
    var player = s.player
    player.volume = 10
    AppModel.apply(.player(player), to: &s)
    #expect(s.player.volume == 10)
    let before = s
    AppModel.apply(.likedSetReady, to: &s)
    AppModel.apply(.closeWindow, to: &s)
    #expect(s == before)
}

/// The desktop's badge (bottom_bar.rs `quality_badge`).
@Test func qualityBadge() {
    #expect(Quality.badge(StreamQuality(codec: "flac", bitrateBps: 900_000, sampleRateHz: 44_100)) == "FLAC 44.1 kHz")
    #expect(Quality.badge(StreamQuality(codec: "flac", bitrateBps: 900_000, sampleRateHz: 48_000)) == "FLAC 48 kHz")
    #expect(Quality.badge(StreamQuality(codec: "vorbis", bitrateBps: 160_000, sampleRateHz: 44_100)) == "VORBIS 160 kbps")
}

/// The session coming up, or the login completing, is what asks failing pages again; staying up isn't.
@Test func comeBackIsSessionReadyOrLoggedIn() {
    let lost = SessionHealth.lost(retryInMs: 5000, reason: "dns")
    #expect(AppModel.isComeBack(from: state(session: lost), to: state(session: .ready)))
    #expect(AppModel.isComeBack(from: state(login: .needed), to: state(login: .loggedIn)))
    #expect(!AppModel.isComeBack(from: state(), to: state()))
    #expect(!AppModel.isComeBack(from: state(), to: state(session: lost)))
    #expect(!AppModel.isComeBack(from: state(session: .connecting), to: state(session: lost)))
}
