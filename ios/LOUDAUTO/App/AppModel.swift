// The app's view of the engine: the Welcome's state, kept up to date with the engine's events
// as the desktop window's `Shell::on_link` (crates/app/src/main.rs) keeps its own, and the
// screen that state calls for. It is the one reader of the link's events, from launch on.
import Foundation
import Observation

/// What fills the window, in order of precedence (see `of`).
enum Screen: Equatable {
    /// The Soloist build has expired: nothing runs until a new build.
    case expired
    /// Soloist or the engine couldn't start, for this reason.
    case bootFailed(String)
    /// Starting, or waiting for the engine's Welcome.
    case starting
    /// The library's login, at this step (never `.loggedIn`).
    case login(LoginStep)
    case soloistFailed(message: String, logTail: String)
    case soloistMissing(path: String)
    /// The Spotify session, connecting or lost, before it has been up this run.
    case session(SessionHealth)
    /// Soloist has never been paired with the account.
    case notPaired
    /// The library.
    case main

    /// The screen for Soloist's build expiry (`expiryDays`, from the bundle), a failed start, and
    /// the engine's state (`nil` before its Welcome). The expired build beats everything; the
    /// login comes next, since nothing can be browsed without it; then what Soloist needs of the
    /// owner, the session before it has first been up (its account then has a name: once up,
    /// its coming and going leaves the library in place), and pairing. Soloist starting or
    /// reconnecting is no screen, as on the desktop.
    static func of(expiryDays: Int?, bootFailed: String?, state: EngineState?) -> Screen {
        if let expiryDays, expiryDays <= 0 { return .expired }
        if let bootFailed { return .bootFailed(bootFailed) }
        guard let state else { return .starting }
        if state.login != .loggedIn { return .login(state.login) }
        switch state.soloist {
        case .expired: return .expired
        case .failed(let message, let logTail): return .soloistFailed(message: message, logTail: logTail)
        case .binaryMissing(let path): return .soloistMissing(path: path)
        case .starting, .ready, .reconnecting, .notPaired: break
        }
        if state.username == nil, state.session != .ready { return .session(state.session) }
        if state.soloist == .notPaired { return .notPaired }
        return .main
    }
}

@MainActor
@Observable
final class AppModel {
    /// A line for the owner: the engine's notice, or a request of the app's that failed.
    struct Toast: Equatable {
        let id: Int
        let level: Level
        let text: String
    }

    static let toastFor: Duration = .seconds(5)

    let link: EngineLink
    /// The library's pages, kept up to date with the engine's page and like events.
    let pages: PageStore
    /// The lyrics and credits Now Playing asked for, kept for the session.
    let extras: TrackExtras
    /// The engine's state: its last Welcome, and every event since. `nil` until the first.
    private(set) var state: EngineState?
    /// The player as the app shows it: `state`'s, halted where it had got to while the engine or
    /// Soloist is away (as the desktop's `LinkMsg::Disconnected`), so nothing claims to play.
    private(set) var shownPlayer: PlayerState?
    private(set) var toast: Toast?

    /// The Welcomes taken into `state`.
    @ObservationIgnored private var taken = 0
    @ObservationIgnored private var started = false
    @ObservationIgnored private var toasts = 0

    init(link: EngineLink) {
        self.link = link
        pages = PageStore(fetch: { [link] in try await link.request($0) })
        extras = TrackExtras(fetch: { [link] in try await link.request($0) })
    }

    /// Whether the player can take commands: the engine connected, and Soloist ready.
    var live: Bool {
        link.connected && state?.soloist == .ready
    }

    /// Starts reading the link's events and following its Welcomes. Call once, at launch.
    func start() {
        guard !started else { return }
        started = true
        followWelcomes()
        followConnection()
        Task { [weak self, events = link.events] in
            for await event in events {
                guard let self else { return }
                self.receive(event)
            }
        }
    }

    /// Sends `request`; a failure is said as "Couldn't `what`: why".
    func send(_ request: Request, _ what: String) {
        Task {
            do {
                _ = try await link.request(request)
            } catch {
                failed(what, error)
            }
        }
    }

    /// Says that `what` failed, and why: "Couldn't `what`: why".
    func failed(_ what: String, _ error: Error) {
        say(.error, "Couldn't \(what): \(AppModel.describe(error))")
    }

    func dismissToast() {
        toast = nil
    }

    /// `event` applied to `state` as the desktop applies it to its own. The library's events
    /// (pages, likes) are the library's; a notice is said, not kept; closing the window is the
    /// desktop's alone.
    nonisolated static func apply(_ event: Event, to state: inout EngineState) {
        switch event {
        case .player(let player): state.player = player
        case .queue(let queue): state.queue = queue
        case .soloist(let health): state.soloist = health
        case .session(let health): state.session = health
        case .login(let step): state.login = step
        case .settings(let settings): state.settings = settings
        case .expiry(let days): state.soloistExpiresInDays = days
        case .username(let name): state.username = name
        case .pageUpdated, .likedChanged, .likedSetReady, .notice, .closeWindow: break
        }
    }

    /// Whether going from `before` to `after` brings back what pages need, so the failing ones are
    /// asked for again (the desktop's `Event::Session` → Ready and `Event::Login` → LoggedIn).
    nonisolated static func isComeBack(from before: EngineState?, to after: EngineState) -> Bool {
        (after.session == .ready && before?.session != .ready)
            || (after.login == .loggedIn && before?.login != .loggedIn)
    }

    // MARK: -

    private func receive(_ event: Event) {
        takeWelcome()
        if case .notice(let notice) = event { say(notice.level, notice.text) }
        switch event {
        case .pageUpdated, .likedChanged, .likedSetReady: pages.receive(event)
        default: break
        }
        guard var next = state else { return }
        AppModel.apply(event, to: &next)
        let back = AppModel.isComeBack(from: state, to: next)
        state = next
        showPlayer()
        if back { pages.refreshFailing() }
    }

    /// `shownPlayer` after a change of the state or the connection.
    private func showPlayer() {
        guard let player = state?.player else { return shownPlayer = nil }
        shownPlayer = live ? player : player.halted(nowMs())
    }

    /// A new Welcome replaces the state whole (as `LinkMsg::Connected` does on the desktop).
    private func takeWelcome() {
        guard link.welcomes != taken, let welcome = link.state else { return }
        taken = link.welcomes
        state = welcome
        showPlayer()
        pages.connected()
        extras.connected()
    }

    /// Takes each Welcome as it comes, events or none after it.
    private func followWelcomes() {
        withObservationTracking { _ = link.welcomes } onChange: { [weak self] in
            Task { @MainActor in
                self?.takeWelcome()
                self?.followWelcomes()
            }
        }
    }

    /// Follows the link's coming and going: the player halts while it is down.
    private func followConnection() {
        withObservationTracking { _ = link.connected } onChange: { [weak self] in
            Task { @MainActor in
                self?.showPlayer()
                self?.followConnection()
            }
        }
    }

    private func say(_ level: Level, _ text: String) {
        toasts += 1
        let id = toasts
        toast = Toast(id: id, level: level, text: text)
        Task { [weak self] in
            try? await Task.sleep(for: AppModel.toastFor)
            if self?.toast?.id == id { self?.toast = nil }
        }
    }

    private static func describe(_ error: Error) -> String {
        switch error as? EngineLink.Failure {
        case .engine(let why): why
        case .notConnected: "the engine isn't connected."
        case .timedOut: "the engine didn't answer."
        case .closed: "the connection to the engine went."
        case nil: String(describing: error)
        }
    }
}
