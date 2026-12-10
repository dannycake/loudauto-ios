// The screens that take the library's place while Soloist or the session can't do without the
// owner, in the desktop's words (crates/app/src/screens.rs), and what fixes each on a phone.
import SwiftUI

/// The words the screens say; the desktop's where it has them.
enum Copy {
    /// The button that starts the device-code login.
    static let logIn = "Log in"
    /// Under the login's URL and code.
    static let waiting = "Waiting for you to approve…"
    /// The button that tries again: the login, or Soloist.
    static let tryAgain = "Try again"
    static let notInstalled = "Spotify Soloist isn't installed."
    static let starting = "Starting LOUDAUTO…"
    static let connecting = "Connecting to Spotify…"
    static let reconnectingEngine = "Reconnecting to the LOUDAUTO engine…"

    /// Soloist has never been paired: Spotify's own app does it.
    static func notPaired(device: String) -> String {
        "Open the Spotify app, tap the devices button (the speaker), and pick \(device) in the device list."
    }

    /// The session is lost; the engine tries again by itself.
    static func lost(reason: String, retryInMs: UInt64) -> String {
        let seconds = max(1, Int((retryInMs + 999) / 1000))
        return "Can't reach Spotify (\(reason)). Trying again in \(seconds) s."
    }
}

/// One of the status screens (`Screen`'s others are the login's and the library's).
struct StatusView: View {
    let screen: Screen
    /// Has the engine start Soloist again.
    let tryAgain: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .defaultScrollAnchor(.center)
    }

    @ViewBuilder private var content: some View {
        switch screen {
        case .expired:
            problem(Expiry.expired)
        case .bootFailed(let why):
            problem(why)
        case .soloistFailed(let message, let logTail):
            problem(message)
            if !logTail.isEmpty {
                Text(logTail)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(.quaternary, in: .rect(cornerRadius: 8))
            }
            tryAgainButton
        case .soloistMissing(let path):
            problem(Copy.notInstalled)
            Text(path).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            Text(Expiry.rebuild).foregroundStyle(.secondary)
            tryAgainButton
        case .session(.lost(let retryInMs, let reason)):
            problem(Copy.lost(reason: reason, retryInMs: retryInMs))
        case .session:
            waiting(Copy.connecting)
        case .starting:
            waiting(Copy.starting)
        case .notPaired:
            Text(Copy.notPaired(device: Boot.deviceName))
        case .login, .main:
            EmptyView()
        }
    }

    private func problem(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .symbolRenderingMode(.multicolor)
            .textSelection(.enabled)
    }

    private func waiting(_ text: String) -> some View {
        HStack(spacing: 12) {
            ProgressView()
            Text(text).foregroundStyle(.secondary)
        }
    }

    private var tryAgainButton: some View {
        Button(Copy.tryAgain, action: tryAgain).buttonStyle(.main)
    }
}
