// Soloist's builds stop working 90 days after they were built: past that, Soloist exits at
// start (code 10) and would take this app with it. The build is in the line `soloist --version`
// printed when the app was built (`soloist-version.txt`, in the bundle):
// `soloist 2.0.0.17 build 1796860868 (20261210) …`, its time in Unix seconds and its day. The
// app must never think a build good that Soloist thinks expired, so the count is exact, in UTC,
// from the build time where there is one. The fix for an expired build is a new build, never
// the clock.
import Foundation

enum Expiry {
    /// How long a build lasts.
    static let lifetimeDays = 90
    /// The warning shows this many days ahead, and fewer (the desktop's EXPIRY_WARNING_DAYS).
    static let warningDays = 14
    /// What fixes it.
    static let rebuild = "Rebuild LOUDAUTO on the Mac: scripts/refresh.sh."
    static let expired = "This Soloist build has expired. \(rebuild)"

    /// Days until the build in `versionLine` expires, as of `now`: 0 or less once it has (now
    /// at or past the instant), else the days left rounded up, so 1 means under a day. The
    /// instant is the build's own time (`build <unix seconds>`) plus 90 days, exact; without
    /// it, the build's day (`(YYYYMMDD)`) at 00:00 UTC plus 90 days. `nil` with neither.
    static func days(left versionLine: String, now: Date) -> Int? {
        guard let end = expires(versionLine) else { return nil }
        let seconds = end.timeIntervalSince(now)
        return seconds <= 0 ? Int(seconds / 86_400) : Int((seconds / 86_400).rounded(.up))
    }

    /// When the build in `versionLine` stops working.
    static func expires(_ versionLine: String) -> Date? {
        let lifetime = TimeInterval(lifetimeDays * 86_400)
        if let match = versionLine.firstMatch(of: /\bbuild (\d+)\b/), let built = TimeInterval(match.1) {
            return Date(timeIntervalSince1970: built + lifetime)
        }
        guard let match = versionLine.firstMatch(of: /\((\d{4})(\d{2})(\d{2})\)/),
              let y = Int(match.1), let m = Int(match.2), let d = Int(match.3)
        else { return nil }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let parts = DateComponents(year: y, month: m, day: d)
        guard parts.isValidDate(in: utc), let built = utc.date(from: parts) else { return nil }
        return built.addingTimeInterval(lifetime)
    }

    /// The warning banner's words, `days` ahead: none before `warningDays`, nor once expired.
    static func warning(days: Int?) -> String? {
        guard let days, days > 0, days <= warningDays else { return nil }
        return "Soloist expires in \(days) \(days == 1 ? "day" : "days"). \(rebuild)"
    }

    /// The line `soloist --version` printed for this build, from the bundle.
    static func bundledVersion() -> String? {
        guard let url = Bundle.main.url(forResource: "soloist-version", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return nil }
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return line.isEmpty ? nil : line
    }
}
