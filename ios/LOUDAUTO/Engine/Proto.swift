// The engine's socket protocol: Swift mirrors of crates/engine-ipc/src/proto.rs and the
// types it carries from `playback` (event.rs, command.rs) and `spot-core` (pages, model).
// proto.rs is the source of truth; this file follows its order and serde's shapes exactly,
// and Tests/ProtoTests.swift checks it against JSON serde itself wrote.
//
// serde's shapes, as the Rust types ask for them:
// - `#[serde(tag = "t", content = "c")]`: `{"t": "Variant"}` for a unit variant, else
//   `{"t": "Variant", "c": <fields or value>}`.
// - `#[serde(tag = "t")]`: `{"t": "Variant", <fields beside the tag>}`.
// - no attribute (`Repeat`, `PlayStatus`, `CardKind`, `RootEntry`, `Result`): a unit variant
//   is the string `"Variant"`, any other `{"Variant": <value>}`.
// - a Rust `Option` is `null` when `None`, never left out.
//
// Names follow Rust's, in Swift's casing. Three differ: `Image` and `Section` would hide
// SwiftUI's own in the app, so they are `PageImage` and `HomeSection`; Rust's
// `Result<Reply, String>` is `ReplyResult`.

import Foundation

// MARK: - Coding helpers

/// Any JSON object key.
struct WireKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(_ string: String) { stringValue = string }
    init(stringValue: String) { self.init(stringValue) }
    init?(intValue: Int) { nil }
}

extension KeyedDecodingContainer where K == WireKey {
    fileprivate func get<T: Decodable>(_ key: String) throws -> T {
        try decode(T.self, forKey: WireKey(key))
    }

    /// An `Option`: `null`, or (as serde also accepts) missing, is `nil`.
    fileprivate func opt<T: Decodable>(_ key: String) throws -> T? {
        try decodeIfPresent(T.self, forKey: WireKey(key))
    }

    fileprivate func tag() throws -> String { try get("t") }

    /// The fields of an adjacently tagged struct variant, under `"c"`.
    fileprivate func content() throws -> KeyedDecodingContainer<WireKey> {
        try nestedContainer(keyedBy: WireKey.self, forKey: WireKey("c"))
    }

    fileprivate func unknown(_ tag: String) -> DecodingError {
        .dataCorruptedError(forKey: WireKey("t"), in: self, debugDescription: "unknown variant \(tag)")
    }
}

extension KeyedEncodingContainer where K == WireKey {
    /// Writes `value` at `key`; an optional's `nil` is written `null`, as serde does.
    fileprivate mutating func put<T: Encodable>(_ value: T, _ key: String) throws {
        try encode(value, forKey: WireKey(key))
    }

    fileprivate mutating func tag(_ tag: String) throws { try put(tag, "t") }

    /// Opens `"c"` for an adjacently tagged struct variant's fields.
    fileprivate mutating func content() -> KeyedEncodingContainer<WireKey> {
        nestedContainer(keyedBy: WireKey.self, forKey: WireKey("c"))
    }
}

// MARK: - ClientMsg

enum ClientMsg: Codable, Equatable, Sendable {
    /// The first frame on a connection.
    case hello(version: UInt32, role: Role)
    case request(id: UInt64, req: Request)

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: WireKey.self)
        switch try c.tag() {
        case "Hello": self = .hello(version: try c.get("version"), role: try c.get("role"))
        case "Request": self = .request(id: try c.get("id"), req: try c.get("req"))
        case let t: throw c.unknown(t)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: WireKey.self)
        switch self {
        case let .hello(version, role):
            try c.tag("Hello")
            try c.put(version, "version")
            try c.put(role, "role")
        case let .request(id, req):
            try c.tag("Request")
            try c.put(id, "id")
            try c.put(req, "req")
        }
    }
}

/// Which kind of client is connecting.
enum Role: Codable, Equatable, Sendable {
    case window
    case cli

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: WireKey.self)
        switch try c.tag() {
        case "Window": self = .window
        case "Cli": self = .cli
        case let t: throw c.unknown(t)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: WireKey.self)
        try c.tag(self == .window ? "Window" : "Cli")
    }
}

// MARK: - ServerMsg

enum ServerMsg: Codable, Equatable, Sendable {
    /// The answer to `hello`: the engine's protocol version and the state to start from.
    case welcome(version: UInt32, state: EngineState)
    /// The answer to the request with this `id`; `.err` is the engine's message.
    case reply(id: UInt64, result: ReplyResult)
    case event(Event)

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: WireKey.self)
        switch try c.tag() {
        case "Welcome":
            let f = try c.content()
            self = .welcome(version: try f.get("version"), state: try f.get("state"))
        case "Reply":
            let f = try c.content()
            self = .reply(id: try f.get("id"), result: try f.get("result"))
        case "Event": self = .event(try c.get("c"))
        case let t: throw c.unknown(t)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: WireKey.self)
        switch self {
        case let .welcome(version, state):
            try c.tag("Welcome")
            var f = c.content()
            try f.put(version, "version")
            try f.put(state, "state")
        case let .reply(id, result):
            try c.tag("Reply")
            var f = c.content()
            try f.put(id, "id")
            try f.put(result, "result")
        case let .event(event):
            try c.tag("Event")
            try c.put(event, "c")
        }
    }
}

/// Rust's `Result<Reply, String>`: `{"Ok": reply}` or `{"Err": "message"}`.
enum ReplyResult: Codable, Equatable, Sendable {
    case ok(Reply)
    case err(String)

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: WireKey.self)
        if c.contains(WireKey("Ok")) {
            self = .ok(try c.get("Ok"))
        } else if c.contains(WireKey("Err")) {
            self = .err(try c.get("Err"))
        } else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: c.codingPath, debugDescription: "neither Ok nor Err"))
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: WireKey.self)
        switch self {
        case let .ok(reply): try c.put(reply, "Ok")
        case let .err(message): try c.put(message, "Err")
        }
    }
}

// MARK: - Request

enum Request: Codable, Equatable, Sendable {
    case play
    case pause
    case next
    case prev
    case seek(positionMs: UInt64)
    case setVolume(volume: UInt8)
    case setShuffle(on: Bool)
    case setRepeat(mode: Repeat)
    case playUri(uri: String)
    /// Play `contextUri` (a playlist, an album, …) from `trackUri`; `trackUid` tells two
    /// copies of a track in one playlist apart.
    case playContext(contextUri: String, trackUri: String?, trackUid: String?, shuffle: Bool?)
    case addToQueue(uri: String)
    case startRadio(seedUri: String)
    /// Like or unlike `uri`, or the current track when `nil`, whichever it isn't now;
    /// answered `Reply.liked`.
    case toggleHeart(uri: String?)
    /// Make `uri` liked or not, as the heart the owner tapped asked; answered `Reply.liked`.
    case setLiked(uri: String, liked: Bool)
    /// Whether each of `uris` is liked; answered `Reply.likedState`, in the same order.
    case likedState(uris: [String])
    /// A page; a `prefetch` may be answered `Reply.dropped` when the network is busy.
    case page(req: PageRequest, prefetch: Bool)
    case lyrics(trackUri: String)
    case credits(trackUri: String)
    case startLogin
    case setSetting(Setting)
    case forgetSoloistKey
    case restartPlayer
    /// Stop playback, Soloist and the engine.
    case quit

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: WireKey.self)
        switch try c.tag() {
        case "Play": self = .play
        case "Pause": self = .pause
        case "Next": self = .next
        case "Prev": self = .prev
        case "Seek": self = .seek(positionMs: try c.content().get("position_ms"))
        case "SetVolume": self = .setVolume(volume: try c.content().get("volume"))
        case "SetShuffle": self = .setShuffle(on: try c.content().get("on"))
        case "SetRepeat": self = .setRepeat(mode: try c.content().get("mode"))
        case "PlayUri": self = .playUri(uri: try c.content().get("uri"))
        case "PlayContext":
            let f = try c.content()
            self = .playContext(
                contextUri: try f.get("context_uri"), trackUri: try f.opt("track_uri"),
                trackUid: try f.opt("track_uid"), shuffle: try f.opt("shuffle"))
        case "AddToQueue": self = .addToQueue(uri: try c.content().get("uri"))
        case "StartRadio": self = .startRadio(seedUri: try c.content().get("seed_uri"))
        case "ToggleHeart": self = .toggleHeart(uri: try c.content().opt("uri"))
        case "SetLiked":
            let f = try c.content()
            self = .setLiked(uri: try f.get("uri"), liked: try f.get("liked"))
        case "LikedState": self = .likedState(uris: try c.content().get("uris"))
        case "Page":
            let f = try c.content()
            self = .page(req: try f.get("req"), prefetch: try f.get("prefetch"))
        case "Lyrics": self = .lyrics(trackUri: try c.content().get("track_uri"))
        case "Credits": self = .credits(trackUri: try c.content().get("track_uri"))
        case "StartLogin": self = .startLogin
        case "SetSetting": self = .setSetting(try c.get("c"))
        case "ForgetSoloistKey": self = .forgetSoloistKey
        case "RestartPlayer": self = .restartPlayer
        case "Quit": self = .quit
        case let t: throw c.unknown(t)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: WireKey.self)
        switch self {
        case .play: try c.tag("Play")
        case .pause: try c.tag("Pause")
        case .next: try c.tag("Next")
        case .prev: try c.tag("Prev")
        case let .seek(positionMs):
            try c.tag("Seek")
            var f = c.content()
            try f.put(positionMs, "position_ms")
        case let .setVolume(volume):
            try c.tag("SetVolume")
            var f = c.content()
            try f.put(volume, "volume")
        case let .setShuffle(on):
            try c.tag("SetShuffle")
            var f = c.content()
            try f.put(on, "on")
        case let .setRepeat(mode):
            try c.tag("SetRepeat")
            var f = c.content()
            try f.put(mode, "mode")
        case let .playUri(uri):
            try c.tag("PlayUri")
            var f = c.content()
            try f.put(uri, "uri")
        case let .playContext(contextUri, trackUri, trackUid, shuffle):
            try c.tag("PlayContext")
            var f = c.content()
            try f.put(contextUri, "context_uri")
            try f.put(trackUri, "track_uri")
            try f.put(trackUid, "track_uid")
            try f.put(shuffle, "shuffle")
        case let .addToQueue(uri):
            try c.tag("AddToQueue")
            var f = c.content()
            try f.put(uri, "uri")
        case let .startRadio(seedUri):
            try c.tag("StartRadio")
            var f = c.content()
            try f.put(seedUri, "seed_uri")
        case let .toggleHeart(uri):
            try c.tag("ToggleHeart")
            var f = c.content()
            try f.put(uri, "uri")
        case let .setLiked(uri, liked):
            try c.tag("SetLiked")
            var f = c.content()
            try f.put(uri, "uri")
            try f.put(liked, "liked")
        case let .likedState(uris):
            try c.tag("LikedState")
            var f = c.content()
            try f.put(uris, "uris")
        case let .page(req, prefetch):
            try c.tag("Page")
            var f = c.content()
            try f.put(req, "req")
            try f.put(prefetch, "prefetch")
        case let .lyrics(trackUri):
            try c.tag("Lyrics")
            var f = c.content()
            try f.put(trackUri, "track_uri")
        case let .credits(trackUri):
            try c.tag("Credits")
            var f = c.content()
            try f.put(trackUri, "track_uri")
        case .startLogin: try c.tag("StartLogin")
        case let .setSetting(setting):
            try c.tag("SetSetting")
            try c.put(setting, "c")
        case .forgetSoloistKey: try c.tag("ForgetSoloistKey")
        case .restartPlayer: try c.tag("RestartPlayer")
        case .quit: try c.tag("Quit")
        }
    }
}

// MARK: - Reply

enum Reply: Codable, Equatable, Sendable {
    case ok
    case liked(uri: String, liked: Bool)
    /// One answer per uri asked about: `nil` while the engine doesn't know yet (its liked set
    /// is still being read; `Event.likedSetReady` follows).
    case likedState([Bool?])
    case page(PageReply)
    /// `nil` when the track has no lyrics.
    case lyrics(Lyrics?)
    case credits([CreditRole])
    /// A prefetch the engine didn't make.
    case dropped

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: WireKey.self)
        switch try c.tag() {
        case "Ok": self = .ok
        case "Liked":
            let f = try c.content()
            self = .liked(uri: try f.get("uri"), liked: try f.get("liked"))
        case "LikedState": self = .likedState(try c.get("c"))
        case "Page": self = .page(try c.get("c"))
        case "Lyrics": self = .lyrics(try c.opt("c"))
        case "Credits": self = .credits(try c.get("c"))
        case "Dropped": self = .dropped
        case let t: throw c.unknown(t)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: WireKey.self)
        switch self {
        case .ok: try c.tag("Ok")
        case let .liked(uri, liked):
            try c.tag("Liked")
            var f = c.content()
            try f.put(uri, "uri")
            try f.put(liked, "liked")
        case let .likedState(states):
            try c.tag("LikedState")
            try c.put(states, "c")
        case let .page(reply):
            try c.tag("Page")
            try c.put(reply, "c")
        case let .lyrics(lyrics):
            try c.tag("Lyrics")
            try c.put(lyrics, "c")
        case let .credits(roles):
            try c.tag("Credits")
            try c.put(roles, "c")
        case .dropped: try c.tag("Dropped")
        }
    }
}

// MARK: - PageRequest

enum PageRequest: Codable, Hashable, Sendable {
    case home
    case search(query: String)
    case artist(uri: String)
    case album(uri: String)
    case playlist(uri: String)
    case liked
    case recents
    /// The user's playlists and folders.
    case sidebar

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: WireKey.self)
        switch try c.tag() {
        case "Home": self = .home
        case "Search": self = .search(query: try c.get("query"))
        case "Artist": self = .artist(uri: try c.get("uri"))
        case "Album": self = .album(uri: try c.get("uri"))
        case "Playlist": self = .playlist(uri: try c.get("uri"))
        case "Liked": self = .liked
        case "Recents": self = .recents
        case "Sidebar": self = .sidebar
        case let t: throw c.unknown(t)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: WireKey.self)
        switch self {
        case .home: try c.tag("Home")
        case let .search(query):
            try c.tag("Search")
            try c.put(query, "query")
        case let .artist(uri):
            try c.tag("Artist")
            try c.put(uri, "uri")
        case let .album(uri):
            try c.tag("Album")
            try c.put(uri, "uri")
        case let .playlist(uri):
            try c.tag("Playlist")
            try c.put(uri, "uri")
        case .liked: try c.tag("Liked")
        case .recents: try c.tag("Recents")
        case .sidebar: try c.tag("Sidebar")
        }
    }
}

// MARK: - Page

enum Page: Codable, Equatable, Sendable {
    case home(Home)
    case search(SearchResults)
    case artist(ArtistPage)
    case album(AlbumPage)
    case playlist(PlaylistPage)
    case liked(LikedPage)
    case recents([Card])
    case sidebar([RootEntry])

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: WireKey.self)
        switch try c.tag() {
        case "Home": self = .home(try c.get("c"))
        case "Search": self = .search(try c.get("c"))
        case "Artist": self = .artist(try c.get("c"))
        case "Album": self = .album(try c.get("c"))
        case "Playlist": self = .playlist(try c.get("c"))
        case "Liked": self = .liked(try c.get("c"))
        case "Recents": self = .recents(try c.get("c"))
        case "Sidebar": self = .sidebar(try c.get("c"))
        case let t: throw c.unknown(t)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: WireKey.self)
        switch self {
        case let .home(v): try c.tag("Home"); try c.put(v, "c")
        case let .search(v): try c.tag("Search"); try c.put(v, "c")
        case let .artist(v): try c.tag("Artist"); try c.put(v, "c")
        case let .album(v): try c.tag("Album"); try c.put(v, "c")
        case let .playlist(v): try c.tag("Playlist"); try c.put(v, "c")
        case let .liked(v): try c.tag("Liked"); try c.put(v, "c")
        case let .recents(v): try c.tag("Recents"); try c.put(v, "c")
        case let .sidebar(v): try c.tag("Sidebar"); try c.put(v, "c")
        }
    }
}

/// A page and how fresh it is: `stale` marks a cached copy not (yet) refreshed, and `error`
/// is why the last refresh failed.
struct PageReply: Codable, Equatable, Sendable {
    var page: Page
    /// Unix milliseconds.
    var fetchedAtMs: Int64
    var stale: Bool
    var error: String?

    enum CodingKeys: String, CodingKey {
        case page, stale, error
        case fetchedAtMs = "fetched_at_ms"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(page, forKey: .page)
        try c.encode(fetchedAtMs, forKey: .fetchedAtMs)
        try c.encode(stale, forKey: .stale)
        try c.encode(error, forKey: .error)
    }
}

// MARK: - Event

enum Event: Codable, Equatable, Sendable {
    case player(PlayerState)
    /// What plays next, in order.
    case queue([NowPlaying])
    case soloist(SoloistHealth)
    case session(SessionHealth)
    case pageUpdated(req: PageRequest, reply: PageReply)
    case likedChanged(uri: String, liked: Bool)
    case notice(Notice)
    case login(LoginStep)
    case settings(Settings)
    /// Soloist's build expires in this many days.
    case expiry(days: UInt32)
    /// Close the window (another one is opening).
    case closeWindow
    /// The account's name, once the session has logged in (`EngineState.username`).
    case username(String)
    /// The engine has read Liked Songs whole for the first time: `likedState` answers that
    /// were `nil` are known now, so ask again.
    case likedSetReady

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: WireKey.self)
        switch try c.tag() {
        case "Player": self = .player(try c.get("c"))
        case "Queue": self = .queue(try c.get("c"))
        case "Soloist": self = .soloist(try c.get("c"))
        case "Session": self = .session(try c.get("c"))
        case "PageUpdated":
            let f = try c.content()
            self = .pageUpdated(req: try f.get("req"), reply: try f.get("reply"))
        case "LikedChanged":
            let f = try c.content()
            self = .likedChanged(uri: try f.get("uri"), liked: try f.get("liked"))
        case "Notice": self = .notice(try c.get("c"))
        case "Login": self = .login(try c.get("c"))
        case "Settings": self = .settings(try c.get("c"))
        case "Expiry": self = .expiry(days: try c.content().get("days"))
        case "CloseWindow": self = .closeWindow
        case "Username": self = .username(try c.get("c"))
        case "LikedSetReady": self = .likedSetReady
        case let t: throw c.unknown(t)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: WireKey.self)
        switch self {
        case let .player(v): try c.tag("Player"); try c.put(v, "c")
        case let .queue(v): try c.tag("Queue"); try c.put(v, "c")
        case let .soloist(v): try c.tag("Soloist"); try c.put(v, "c")
        case let .session(v): try c.tag("Session"); try c.put(v, "c")
        case let .pageUpdated(req, reply):
            try c.tag("PageUpdated")
            var f = c.content()
            try f.put(req, "req")
            try f.put(reply, "reply")
        case let .likedChanged(uri, liked):
            try c.tag("LikedChanged")
            var f = c.content()
            try f.put(uri, "uri")
            try f.put(liked, "liked")
        case let .notice(v): try c.tag("Notice"); try c.put(v, "c")
        case let .login(v): try c.tag("Login"); try c.put(v, "c")
        case let .settings(v): try c.tag("Settings"); try c.put(v, "c")
        case let .expiry(days):
            try c.tag("Expiry")
            var f = c.content()
            try f.put(days, "days")
        case .closeWindow: try c.tag("CloseWindow")
        case let .username(v): try c.tag("Username"); try c.put(v, "c")
        case .likedSetReady: try c.tag("LikedSetReady")
        }
    }
}

// MARK: - EngineState, PlayerState

/// Everything a client needs to draw before any event arrives.
struct EngineState: Codable, Equatable, Sendable {
    var player: PlayerState
    var queue: [NowPlaying]
    var soloist: SoloistHealth
    var session: SessionHealth
    var login: LoginStep
    var settings: Settings
    var username: String?
    var soloistExpiresInDays: UInt32?

    enum CodingKeys: String, CodingKey {
        case player, queue, soloist, session, login, settings, username
        case soloistExpiresInDays = "soloist_expires_in_days"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(player, forKey: .player)
        try c.encode(queue, forKey: .queue)
        try c.encode(soloist, forKey: .soloist)
        try c.encode(session, forKey: .session)
        try c.encode(login, forKey: .login)
        try c.encode(settings, forKey: .settings)
        try c.encode(username, forKey: .username)
        try c.encode(soloistExpiresInDays, forKey: .soloistExpiresInDays)
    }
}

struct PlayerState: Codable, Equatable, Sendable {
    var track: NowPlaying?
    var status: PlayStatus
    /// Whether this device is the account's active player.
    var activeHere: Bool
    var contextUri: String?
    var position: Position?
    var volume: UInt8
    var shuffle: Bool
    var `repeat`: Repeat
    var actions: Actions
    /// Whether `track` is liked, once known.
    var liked: Bool?
    var quality: StreamQuality?

    enum CodingKeys: String, CodingKey {
        case track, status, position, volume, shuffle, `repeat`, actions, liked, quality
        case activeHere = "active_here"
        case contextUri = "context_uri"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(track, forKey: .track)
        try c.encode(status, forKey: .status)
        try c.encode(activeHere, forKey: .activeHere)
        try c.encode(contextUri, forKey: .contextUri)
        try c.encode(position, forKey: .position)
        try c.encode(volume, forKey: .volume)
        try c.encode(shuffle, forKey: .shuffle)
        try c.encode(`repeat`, forKey: .repeat)
        try c.encode(actions, forKey: .actions)
        try c.encode(liked, forKey: .liked)
        try c.encode(quality, forKey: .quality)
    }
}

// MARK: - Health, login, notices, settings

enum SoloistHealth: Codable, Equatable, Sendable {
    case starting
    case ready
    case notPaired
    case reconnecting(attempt: UInt32, retryInMs: UInt64)
    case failed(message: String, logTail: String)
    case expired(path: String)
    case binaryMissing(path: String)

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: WireKey.self)
        switch try c.tag() {
        case "Starting": self = .starting
        case "Ready": self = .ready
        case "NotPaired": self = .notPaired
        case "Reconnecting":
            self = .reconnecting(attempt: try c.get("attempt"), retryInMs: try c.get("retry_in_ms"))
        case "Failed": self = .failed(message: try c.get("message"), logTail: try c.get("log_tail"))
        case "Expired": self = .expired(path: try c.get("path"))
        case "BinaryMissing": self = .binaryMissing(path: try c.get("path"))
        case let t: throw c.unknown(t)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: WireKey.self)
        switch self {
        case .starting: try c.tag("Starting")
        case .ready: try c.tag("Ready")
        case .notPaired: try c.tag("NotPaired")
        case let .reconnecting(attempt, retryInMs):
            try c.tag("Reconnecting")
            try c.put(attempt, "attempt")
            try c.put(retryInMs, "retry_in_ms")
        case let .failed(message, logTail):
            try c.tag("Failed")
            try c.put(message, "message")
            try c.put(logTail, "log_tail")
        case let .expired(path):
            try c.tag("Expired")
            try c.put(path, "path")
        case let .binaryMissing(path):
            try c.tag("BinaryMissing")
            try c.put(path, "path")
        }
    }
}

/// The librespot session's state.
enum SessionHealth: Codable, Equatable, Sendable {
    case connecting
    case ready
    case lost(retryInMs: UInt64, reason: String)

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: WireKey.self)
        switch try c.tag() {
        case "Connecting": self = .connecting
        case "Ready": self = .ready
        case "Lost": self = .lost(retryInMs: try c.get("retry_in_ms"), reason: try c.get("reason"))
        case let t: throw c.unknown(t)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: WireKey.self)
        switch self {
        case .connecting: try c.tag("Connecting")
        case .ready: try c.tag("Ready")
        case let .lost(retryInMs, reason):
            try c.tag("Lost")
            try c.put(retryInMs, "retry_in_ms")
            try c.put(reason, "reason")
        }
    }
}

enum LoginStep: Codable, Equatable, Sendable {
    case loggedIn
    case needed
    /// Open `url` and enter `code`.
    case prompt(url: String, code: String)
    case failed(String)

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: WireKey.self)
        switch try c.tag() {
        case "LoggedIn": self = .loggedIn
        case "Needed": self = .needed
        case "Prompt":
            let f = try c.content()
            self = .prompt(url: try f.get("url"), code: try f.get("code"))
        case "Failed": self = .failed(try c.get("c"))
        case let t: throw c.unknown(t)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: WireKey.self)
        switch self {
        case .loggedIn: try c.tag("LoggedIn")
        case .needed: try c.tag("Needed")
        case let .prompt(url, code):
            try c.tag("Prompt")
            var f = c.content()
            try f.put(url, "url")
            try f.put(code, "code")
        case let .failed(message):
            try c.tag("Failed")
            try c.put(message, "c")
        }
    }
}

/// A message for the user.
struct Notice: Codable, Equatable, Sendable {
    var id: UInt64
    var level: Level
    var text: String
}

enum Level: Codable, Equatable, Sendable {
    case info
    case error

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: WireKey.self)
        switch try c.tag() {
        case "Info": self = .info
        case "Error": self = .error
        case let t: throw c.unknown(t)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: WireKey.self)
        try c.tag(self == .info ? "Info" : "Error")
    }
}

struct Settings: Codable, Equatable, Sendable {
    var volume: UInt8
    /// `nil` is the system default.
    var outputDevice: String?
    var autostart: Bool

    enum CodingKeys: String, CodingKey {
        case volume, autostart
        case outputDevice = "output_device"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(volume, forKey: .volume)
        try c.encode(outputDevice, forKey: .outputDevice)
        try c.encode(autostart, forKey: .autostart)
    }
}

/// One setting to change.
enum Setting: Codable, Equatable, Sendable {
    case outputDevice(String?)
    case autostart(Bool)

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: WireKey.self)
        switch try c.tag() {
        case "OutputDevice": self = .outputDevice(try c.opt("c"))
        case "Autostart": self = .autostart(try c.get("c"))
        case let t: throw c.unknown(t)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: WireKey.self)
        switch self {
        case let .outputDevice(device):
            try c.tag("OutputDevice")
            try c.put(device, "c")
        case let .autostart(on):
            try c.tag("Autostart")
            try c.put(on, "c")
        }
    }
}

// MARK: - From playback (event.rs, command.rs)

struct NowPlaying: Codable, Equatable, Sendable {
    var uri: String
    var title: String
    var artists: [String]
    /// The uri of each of `artists`, in the same order.
    var artistUris: [String]
    var album: String?
    /// The item's `parent`: the album, for a track.
    var albumUri: String?
    var durationMs: UInt64?
    var coverUrl: String?
    /// Rated explicit; false from an older engine, which doesn't say.
    var explicit: Bool = false

    enum CodingKeys: String, CodingKey {
        case uri, title, artists, album, explicit
        case artistUris = "artist_uris"
        case albumUri = "album_uri"
        case durationMs = "duration_ms"
        case coverUrl = "cover_url"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(uri, forKey: .uri)
        try c.encode(title, forKey: .title)
        try c.encode(artists, forKey: .artists)
        try c.encode(artistUris, forKey: .artistUris)
        try c.encode(album, forKey: .album)
        try c.encode(albumUri, forKey: .albumUri)
        try c.encode(durationMs, forKey: .durationMs)
        try c.encode(coverUrl, forKey: .coverUrl)
        try c.encode(explicit, forKey: .explicit)
    }
}

// In an extension, so the memberwise initializer stays.
extension NowPlaying {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uri = try c.decode(String.self, forKey: .uri)
        title = try c.decode(String.self, forKey: .title)
        artists = try c.decode([String].self, forKey: .artists)
        artistUris = try c.decode([String].self, forKey: .artistUris)
        album = try c.decodeIfPresent(String.self, forKey: .album)
        albumUri = try c.decodeIfPresent(String.self, forKey: .albumUri)
        durationMs = try c.decodeIfPresent(UInt64.self, forKey: .durationMs)
        coverUrl = try c.decodeIfPresent(String.self, forKey: .coverUrl)
        explicit = try c.decodeIfPresent(Bool.self, forKey: .explicit) ?? false
    }
}

/// Externally tagged: `"Playing"`, …, or `{"Other": "<Soloist's word>"}`.
enum PlayStatus: Codable, Equatable, Sendable {
    case playing
    case paused
    case buffering
    case stopped
    case other(String)

    init(from decoder: Decoder) throws {
        if let c = try? decoder.container(keyedBy: WireKey.self) {
            self = .other(try c.get("Other"))
            return
        }
        let name = try decoder.singleValueContainer().decode(String.self)
        switch name {
        case "Playing": self = .playing
        case "Paused": self = .paused
        case "Buffering": self = .buffering
        case "Stopped": self = .stopped
        default:
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "unknown variant \(name)"))
        }
    }

    func encode(to encoder: Encoder) throws {
        if case let .other(word) = self {
            var c = encoder.container(keyedBy: WireKey.self)
            try c.put(word, "Other")
            return
        }
        var c = encoder.singleValueContainer()
        switch self {
        case .playing: try c.encode("Playing")
        case .paused: try c.encode("Paused")
        case .buffering: try c.encode("Buffering")
        case .stopped: try c.encode("Stopped")
        case .other: break
        }
    }
}

/// A position anchor: `positionMs` was true at server time `timestampMs`.
struct Position: Codable, Equatable, Sendable {
    var positionMs: UInt64
    var timestampMs: Int64
    var speed: Double

    enum CodingKeys: String, CodingKey {
        case speed
        case positionMs = "position_ms"
        case timestampMs = "timestamp_ms"
    }
}

/// Codec details Soloist logs when it opens a track.
struct StreamQuality: Codable, Equatable, Sendable {
    var codec: String
    var bitrateBps: UInt32
    var sampleRateHz: UInt32

    enum CodingKeys: String, CodingKey {
        case codec
        case bitrateBps = "bitrate_bps"
        case sampleRateHz = "sample_rate_hz"
    }
}

/// What the player allows now.
struct Actions: Codable, Equatable, Sendable {
    var play: Bool
    var pause: Bool
    var skipNext: Bool
    var skipPrev: Bool
    var seek: Bool
    var shuffle: Bool
    var setRepeat: Bool
    var addToQueue: Bool

    enum CodingKeys: String, CodingKey {
        case play, pause, seek, shuffle
        case skipNext = "skip_next"
        case skipPrev = "skip_prev"
        case setRepeat = "set_repeat"
        case addToQueue = "add_to_queue"
    }
}

enum Repeat: String, Codable, Equatable, Sendable {
    case off = "Off"
    case context = "Context"
    case track = "Track"
}

// MARK: - From spot-core (pages, model)

/// Rust's `pages::Image` (renamed: `Image` would hide SwiftUI's). `width` is `nil` when
/// Spotify doesn't say.
struct PageImage: Codable, Equatable, Sendable {
    var url: String
    var width: UInt32?

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(url, forKey: .url)
        try c.encode(width, forKey: .width)
    }
}

/// Something with a URI and a name: an artist or an album on a track row.
struct Named: Codable, Equatable, Sendable {
    var uri: String
    var name: String
}

/// One row of a track list. `uid` tells two copies of a track in one playlist apart;
/// `images` are the row's own cover (empty on album rows, which share the album's).
struct TrackRow: Codable, Equatable, Sendable {
    var uri: String
    var uid: String?
    var title: String
    var artists: [Named]
    var album: Named?
    var durationMs: UInt64
    var images: [PageImage]
    var addedAt: String?

    enum CodingKeys: String, CodingKey {
        case uri, uid, title, artists, album, images
        case durationMs = "duration_ms"
        case addedAt = "added_at"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(uri, forKey: .uri)
        try c.encode(uid, forKey: .uid)
        try c.encode(title, forKey: .title)
        try c.encode(artists, forKey: .artists)
        try c.encode(album, forKey: .album)
        try c.encode(durationMs, forKey: .durationMs)
        try c.encode(images, forKey: .images)
        try c.encode(addedAt, forKey: .addedAt)
    }
}

struct AlbumPage: Codable, Equatable, Sendable {
    var uri: String
    var name: String
    var artists: [Named]
    var releaseDate: String
    var label: String
    var images: [PageImage]
    var total: UInt32
    var tracks: [TrackRow]

    enum CodingKeys: String, CodingKey {
        case uri, name, artists, label, images, total, tracks
        case releaseDate = "release_date"
    }
}

struct PlaylistPage: Codable, Equatable, Sendable {
    var uri: String
    var name: String
    var description: String
    var images: [PageImage]
    var total: UInt32
    var tracks: [TrackRow]
}

struct LikedPage: Codable, Equatable, Sendable {
    var total: UInt32
    var tracks: [TrackRow]
}

enum CardKind: String, Codable, Equatable, Sendable {
    case album = "Album"
    case playlist = "Playlist"
    case artist = "Artist"
    case track = "Track"
    /// A kind this client has no page for.
    case other = "Other"
}

/// A tile on Home, in search results, on an artist page or in Recently played.
struct Card: Codable, Equatable, Sendable {
    var uri: String
    var kind: CardKind
    var title: String
    /// The line under the title: artists, a playlist's description, "Artist" or a year.
    var subtitle: String
    var images: [PageImage]
}

/// Spotify's Home, Music facet only.
struct Home: Codable, Equatable, Sendable {
    var greeting: String
    var sections: [HomeSection]
}

/// Rust's `pages::Section` (renamed: `Section` would hide SwiftUI's).
struct HomeSection: Codable, Equatable, Sendable {
    var title: String
    var cards: [Card]
}

struct SearchResults: Codable, Equatable, Sendable {
    var tracks: [TrackRow]
    var artists: [Card]
    var albums: [Card]
    var playlists: [Card]
}

struct ArtistPage: Codable, Equatable, Sendable {
    var uri: String
    var name: String
    var header: [PageImage]
    var avatar: [PageImage]
    var topTracks: [TrackRow]
    var albums: [Card]
    var singles: [Card]
    var related: [Card]

    enum CodingKeys: String, CodingKey {
        case uri, name, header, avatar, albums, singles, related
        case topTracks = "top_tracks"
    }
}

struct Lyrics: Codable, Equatable, Sendable {
    var synced: Bool
    var provider: String
    var lines: [LyricLine]
}

struct LyricLine: Codable, Equatable, Sendable {
    var startMs: UInt64
    var words: String

    enum CodingKeys: String, CodingKey {
        case words
        case startMs = "start_ms"
    }
}

struct CreditRole: Codable, Equatable, Sendable {
    var role: String
    var names: [String]
}

struct PlaylistRef: Codable, Equatable, Sendable {
    var uri: String
    var name: String
}

/// One row of the user's playlist sidebar. Externally tagged: `{"Playlist": {…}}`.
enum RootEntry: Codable, Equatable, Sendable {
    case playlist(PlaylistRef)
    case folderStart(id: String, name: String)
    case folderEnd(id: String)
    case other(uri: String)

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: WireKey.self)
        guard c.allKeys.count == 1, let key = c.allKeys.first?.stringValue else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: c.codingPath, debugDescription: "not one variant"))
        }
        if key == "Playlist" {
            self = .playlist(try c.get(key))
            return
        }
        let f = try c.nestedContainer(keyedBy: WireKey.self, forKey: WireKey(key))
        switch key {
        case "FolderStart": self = .folderStart(id: try f.get("id"), name: try f.get("name"))
        case "FolderEnd": self = .folderEnd(id: try f.get("id"))
        case "Other": self = .other(uri: try f.get("uri"))
        default:
            throw DecodingError.dataCorrupted(
                .init(codingPath: c.codingPath, debugDescription: "unknown variant \(key)"))
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: WireKey.self)
        switch self {
        case let .playlist(ref): try c.put(ref, "Playlist")
        case let .folderStart(id, name):
            var f = c.nestedContainer(keyedBy: WireKey.self, forKey: WireKey("FolderStart"))
            try f.put(id, "id")
            try f.put(name, "name")
        case let .folderEnd(id):
            var f = c.nestedContainer(keyedBy: WireKey.self, forKey: WireKey("FolderEnd"))
            try f.put(id, "id")
        case let .other(uri):
            var f = c.nestedContainer(keyedBy: WireKey.self, forKey: WireKey("Other"))
            try f.put(uri, "uri")
        }
    }
}
