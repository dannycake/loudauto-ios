import Foundation
import Testing

@testable import LOUDAUTO

/// Each request waits as long as engine-ipc's `timeout_for` (client.rs) says.
@Test func timeoutsMatchTheRustClient() {
    let uri = "spotify:track:t"
    #expect(EngineLink.timeout(for: .page(req: .home, prefetch: false)) == .seconds(20))
    #expect(EngineLink.timeout(for: .lyrics(trackUri: uri)) == .seconds(20))
    #expect(EngineLink.timeout(for: .credits(trackUri: uri)) == .seconds(20))
    #expect(EngineLink.timeout(for: .playContext(contextUri: uri, trackUri: nil, trackUid: nil, shuffle: nil)) == .seconds(25))
    #expect(EngineLink.timeout(for: .startRadio(seedUri: uri)) == .seconds(35))
    #expect(EngineLink.timeout(for: .toggleHeart(uri: nil)) == .seconds(50))
    #expect(EngineLink.timeout(for: .setLiked(uri: uri, liked: true)) == .seconds(50))
    for quick: Request in [.play, .next, .quit, .likedState(uris: [uri]), .playUri(uri: uri)] {
        #expect(EngineLink.timeout(for: quick) == .seconds(10))
    }
}

/// The engine's messages as `EngineLink.drain` passes them on, from these JSON frames.
private func drained(_ frames: [String]) throws -> [ServerMsg] {
    var buffer = frames.reduce(Data()) { $0 + Framing.encode(Data($1.utf8)) }
    var got: [ServerMsg] = []
    try EngineLink.drain(&buffer) { got.append($0) }
    #expect(buffer.isEmpty)
    return got
}

/// An event this build doesn't know is skipped, and the link goes on to the next one.
@Test func anUndecodableEventIsSkipped() throws {
    let got = try drained([
        #"{"t":"Event","c":{"t":"SomethingNew","c":{"x":1}}}"#,
        #"{"t":"Event","c":{"t":"LikedSetReady"}}"#,
    ])
    #expect(got == [.event(.likedSetReady)])
}

/// A reply that doesn't decode fails its request at once, instead of leaving it to time out.
@Test func anUndecodableReplyFailsItsRequest() throws {
    let got = try drained([
        #"{"t":"Reply","c":{"id":7,"result":{"Ok":{"t":"SomethingNew"}}}}"#,
        #"{"t":"Event","c":{"t":"LikedSetReady"}}"#,
    ])
    #expect(got.count == 2)
    guard case .reply(7, .err) = got.first else {
        Issue.record("not an error reply to request 7: \(String(describing: got.first))")
        return
    }
}

/// Without its Welcome's state the connection is no use: that one still ends it.
@Test func anUndecodableWelcomeEndsTheConnection() {
    var buffer = Framing.encode(Data(#"{"t":"Welcome","c":{"version":2,"state":{}}}"#.utf8))
    #expect(throws: EngineLink.Undecodable.self) { try EngineLink.drain(&buffer) { _ in } }
}
