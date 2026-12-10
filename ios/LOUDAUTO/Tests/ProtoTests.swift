import Foundation
import Testing

@testable import LOUDAUTO

/// The fixtures are JSON the engine's own serde wrote (loudauto/crates/engine-ipc/fixtures, kept
/// current by `protocol_fixtures_are_current` in its proto.rs), one file per value, named
/// `<RustType>-<NN>.json`.
private final class Marker {}

private func fixtures(_ prefix: String? = nil) throws -> [URL] {
    let dir = try #require(Bundle(for: Marker.self).url(forResource: "fixtures", withExtension: nil))
    let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "json" }
        .filter { prefix == nil || typeName($0) == prefix }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    #expect(!files.isEmpty, "no fixtures\(prefix.map { " for \($0)" } ?? "")")
    return files
}

private func typeName(_ url: URL) -> String {
    String(url.deletingPathExtension().lastPathComponent.split(separator: "-")[0])
}

/// Decodes `data` as `T` and encodes it back: the JSON must equal what Rust wrote, as
/// objects, so a field Swift misnames (decoded as nil, or dropped) fails too.
private func roundTrips<T: Codable>(_: T.Type, _ data: Data, _ name: String) throws {
    let value: T
    do {
        value = try JSONDecoder().decode(T.self, from: data)
    } catch {
        Issue.record("\(name) doesn't decode as \(T.self): \(error)")
        return
    }
    let back = try JSONEncoder().encode(value)
    let want = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) as! NSObject
    let got = try JSONSerialization.jsonObject(with: back, options: .fragmentsAllowed) as! NSObject
    let same = want.isEqual(got)
    #expect(same, "\(name) re-encodes as \(String(decoding: back, as: UTF8.self))")
}

private let types: [String: @Sendable (Data, String) throws -> Void] = [
    "ClientMsg": { try roundTrips(ClientMsg.self, $0, $1) },
    "ServerMsg": { try roundTrips(ServerMsg.self, $0, $1) },
    "Request": { try roundTrips(Request.self, $0, $1) },
    "Reply": { try roundTrips(Reply.self, $0, $1) },
    "PageRequest": { try roundTrips(PageRequest.self, $0, $1) },
    "Page": { try roundTrips(Page.self, $0, $1) },
    "PageReply": { try roundTrips(PageReply.self, $0, $1) },
    "Event": { try roundTrips(Event.self, $0, $1) },
    "EngineState": { try roundTrips(EngineState.self, $0, $1) },
    "PlayerState": { try roundTrips(PlayerState.self, $0, $1) },
    "NowPlaying": { try roundTrips(NowPlaying.self, $0, $1) },
    "SoloistHealth": { try roundTrips(SoloistHealth.self, $0, $1) },
    "SessionHealth": { try roundTrips(SessionHealth.self, $0, $1) },
    "LoginStep": { try roundTrips(LoginStep.self, $0, $1) },
    "Notice": { try roundTrips(Notice.self, $0, $1) },
    "Settings": { try roundTrips(Settings.self, $0, $1) },
]

@Test func decodesEveryFixture() throws {
    let files = try fixtures()
    #expect(Set(files.map(typeName)) == Set(types.keys), "a type has no fixture, or no mirror")
    for file in files {
        let check = try #require(types[typeName(file)], "\(file.lastPathComponent): unknown type")
        try check(Data(contentsOf: file), file.lastPathComponent)
    }
}

/// What the app sends must be what the engine reads: every request, and the frames that
/// carry them, encode to the JSON serde wrote.
@Test func requestsRoundTrip() throws {
    for file in try fixtures("Request") + fixtures("ClientMsg") {
        try types[typeName(file)]!(Data(contentsOf: file), file.lastPathComponent)
    }
}

/// An older engine's track, without `explicit`, decodes as not explicit.
@Test func trackWithoutExplicitDecodes() throws {
    let json = #"{"uri":"spotify:track:t","title":"","artists":[],"artist_uris":[],"album":null,"album_uri":null,"duration_ms":null,"cover_url":null}"#
    let track = try JSONDecoder().decode(NowPlaying.self, from: Data(json.utf8))
    #expect(track.explicit == false)
}
