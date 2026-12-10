// A page's states and the frame around its body, so a page is never blank: loading (a green
// spinner over `Loading…`), loaded, stale (the engine's cached copy, under a secondary line with
// its age, and a small spinner while its refresh is out) and failed (⚠, the message and a Retry
// button), with the desktop's copy (crates/app/src/page_frame.rs).
import SwiftUI

/// The desktop's words, and its text helpers.
enum PageText {
    static let loading = "Loading…"
    static let retry = "Retry"
    static let noSongs = "No songs"
    static let otherPage = "The engine sent a different page from the one asked for."
    static let justNow = "just now"

    /// The line over a stale page: `Offline copy from 5 min ago`, then ` — <error>` when its
    /// refresh failed.
    static func staleLine(_ reply: PageReply, nowMs: Int64) -> String {
        let age = ageText(nowMs - reply.fetchedAtMs)
        var line = age == justNow ? "Offline copy from \(justNow)" : "Offline copy from \(age) ago"
        if let error = reply.error { line += " — \(error)" }
        return line
    }

    /// Whether `reply` is a stale copy whose refresh is still out: the fresh one replaces it, or
    /// it comes back with why the refresh failed.
    static func refreshing(_ reply: PageReply) -> Bool {
        reply.stale && reply.error == nil
    }

    /// How long ago `ms` milliseconds is, in words: `just now`, `5 min`, `3 h`, `2 days`.
    static func ageText(_ ms: Int64) -> String {
        let min: Int64 = 60_000, hour = 60 * min, day = 24 * hour
        if ms < min { return justNow }
        if ms < hour { return "\(ms / min) min" }
        if ms < day { return "\(ms / hour) h" }
        if ms < 2 * day { return "1 day" }
        return "\(ms / day) days"
    }

    /// `n songs`, or `1 song`.
    static func songs(_ n: UInt32) -> String {
        n == 1 ? "1 song" : "\(n) songs"
    }

    /// `html` as plain text, as descriptions and card subtitles come with tags and entities: tags
    /// dropped (a tag parts words like a space), entities decoded, runs of white space made one.
    static func plainText(_ html: String) -> String {
        var out = ""
        var rest = Substring(html)
        while let at = rest.firstIndex(where: { $0 == "<" || $0 == "&" }) {
            out += rest[..<at]
            rest = rest[at...]
            if rest.first == "<" {
                if let len = tagLength(rest) {
                    out += " "
                    rest = rest.dropFirst(len)
                } else {
                    out += "<"
                    rest = rest.dropFirst()
                }
            } else if let (c, len) = entity(rest) {
                out.append(c)
                rest = rest.dropFirst(len)
            } else {
                out += "&"
                rest = rest.dropFirst()
            }
        }
        out += rest
        return out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The length of the tag `s` starts with (`<` a letter, `/` or `!`, through `>`).
    private static func tagLength(_ s: Substring) -> Int? {
        guard let next = s.dropFirst().first, next.isASCII && next.isLetter || next == "/" || next == "!",
              let end = s.firstIndex(of: ">") else { return nil }
        return s.distance(from: s.startIndex, to: end) + 1
    }

    /// The character the entity `s` starts with stands for, and the entity's length.
    private static func entity(_ s: Substring) -> (Character, Int)? {
        guard let end = s.prefix(12).firstIndex(of: ";") else { return nil }
        let name = s[s.index(after: s.startIndex)..<end]
        let named: [Substring: Character] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " "]
        let c: Character
        if let known = named[name] {
            c = known
        } else {
            guard name.hasPrefix("#") else { return nil }
            let number = name.dropFirst()
            let code = number.first == "x" || number.first == "X"
                ? UInt32(number.dropFirst(), radix: 16) : UInt32(number)
            guard let code, let scalar = Unicode.Scalar(code) else { return nil }
            c = Character(scalar)
        }
        return (c, s.distance(from: s.startIndex, to: end) + 1)
    }
}

/// Now, in Unix milliseconds.
func nowMs() -> Int64 {
    Int64(Date().timeIntervalSince1970 * 1000)
}

/// The page `req` from the store, framed: asked for each time it appears.
struct PageFrame<Content: View>: View {
    let req: PageRequest
    @ViewBuilder let content: (PageReply) -> Content
    @Environment(PageStore.self) private var store

    var body: some View {
        PageStateView(state: store.state(req), retry: { store.retry(req) }, content: content)
            .onAppear { store.appear(req) }
            .onDisappear { store.disappear(req) }
    }
}

/// `state` drawn: `content` for a page, under the stale line when it is a cached copy; a failure
/// as ⚠, its message and Retry. Not for a `List`'s rows: the page is one view here (a list's rows
/// draw the states one row each, as Library does).
struct PageStateView<Content: View>: View {
    let state: PageStore.PageState?
    let retry: () -> Void
    @ViewBuilder let content: (PageReply) -> Content

    var body: some View {
        switch state {
        case nil, .loading:
            LoadingView()
        case .failed(let message):
            FailedBox(message: message, retry: retry)
                .padding(16)
                .frame(maxHeight: .infinity)
        case .ready(let reply):
            VStack(spacing: 0) {
                if reply.stale { StaleLine(reply: reply) }
                content(reply)
            }
        }
    }
}

/// Something loading: a green spinner, large enough to see, over `Loading…`, centred in the space
/// it has.
struct LoadingView: View {
    var body: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.large).tint(Theme.green)
            Text(PageText.loading).foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// A list's loading row: the green spinner, `Loading…` beside it.
struct LoadingRow: View {
    var body: some View {
        HStack(spacing: 12) {
            ProgressView().tint(Theme.green)
            Text(PageText.loading).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

/// A failure: ⚠, its message and Retry, in the error's red box.
struct FailedBox: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(message, systemImage: "exclamationmark.triangle")
            Button(PageText.retry, action: retry).buttonStyle(.main)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.18), in: .rect(cornerRadius: 12))
    }
}

/// The line over a stale copy, with its age (kept current), and a small spinner while its refresh
/// is out.
struct StaleLine: View {
    let reply: PageReply

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            HStack(spacing: 8) {
                if PageText.refreshing(reply) {
                    ProgressView().controlSize(.small).tint(Theme.green)
                }
                Text(PageText.staleLine(reply, nowMs: nowMs()))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
    }
}

/// What a page shows when the engine sent another kind of page than the one asked for.
struct OtherPage: View {
    var body: some View {
        Text(PageText.otherPage).foregroundStyle(.secondary).padding()
    }
}

extension View {
    /// A page's scroll view on Spotify Black.
    func pageBackground() -> some View {
        scrollContentBackground(.hidden).background(Theme.background)
    }
}
