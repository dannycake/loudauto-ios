import Foundation
import Testing

@testable import LOUDAUTO

/// 00:00 UTC on `y-m-d`, plus `seconds`.
private func utc(_ y: Int, _ m: Int, _ d: Int, plus seconds: TimeInterval = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar.date(from: DateComponents(year: y, month: m, day: d))!.addingTimeInterval(seconds)
}

/// Soloist's `--version` line: the build's time (Unix seconds) and its day.
private let line = "soloist 2.0.0.17 build 1796860868 (20261210) (g9ed23c064a) (macos/aarch64)"
private let built = Date(timeIntervalSince1970: 1_796_860_868)
private let lifetime: TimeInterval = 90 * 86_400

/// A build is good for 90 days: from its day at 00:00 UTC when the line has no build time.
@Test func buildDayIs90() {
    #expect(Expiry.days(left: "(20261210)", now: utc(2026, 12, 10)) == 90)
    #expect(Expiry.days(left: "(20261210)", now: utc(2027, 3, 9)) == 1)
    #expect(Expiry.days(left: line, now: built) == 90)
}

@Test func expiredIsZeroOrLess() {
    let at = Expiry.days(left: "(20261210)", now: utc(2027, 3, 10))
    #expect(at != nil)
    #expect((at ?? 1) <= 0)
    let after = Expiry.days(left: "(20261210)", now: utc(2027, 3, 11))
    #expect(after != nil)
    #expect((after ?? 1) <= 0)
}

/// With a build time, the instant is exact: a second before it still plays (and warns), at it
/// the build has expired, whatever the day says.
@Test func buildTimeIsExact() {
    let before = Expiry.days(left: line, now: built.addingTimeInterval(lifetime - 1))
    #expect(before == 1)
    #expect(Expiry.warning(days: before) != nil)
    let at = Expiry.days(left: line, now: built.addingTimeInterval(lifetime))
    #expect(at != nil)
    #expect((at ?? 1) <= 0)
}

@Test func unparsableIsNil() {
    #expect(Expiry.days(left: "", now: utc(2026, 12, 10)) == nil)
    #expect(Expiry.days(left: "Spotify Soloist 1.2.3", now: utc(2026, 12, 10)) == nil)
    #expect(Expiry.days(left: "(2026121)", now: utc(2026, 12, 10)) == nil)
    #expect(Expiry.days(left: "(20261341)", now: utc(2026, 12, 10)) == nil)
}

/// The warning shows 14 days ahead and fewer, as the desktop's banner does; none once expired.
@Test func warningFrom14Days() {
    #expect(Expiry.warning(days: 15) == nil)
    #expect(Expiry.warning(days: 14) == "Soloist expires in 14 days. Rebuild LOUDAUTO on the Mac: scripts/refresh.sh.")
    #expect(Expiry.warning(days: 1) == "Soloist expires in 1 day. Rebuild LOUDAUTO on the Mac: scripts/refresh.sh.")
    #expect(Expiry.warning(days: 0) == nil)
    #expect(Expiry.warning(days: nil) == nil)
}
