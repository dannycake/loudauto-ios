// What Now Playing's panels show when they have nothing, or failed.
import SwiftUI

/// Words for a panel with nothing to show, secondary.
struct Dim: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
    }
}

/// A failure in its panel: ⚠, the engine's words, and Retry, in the error's red box.
struct Failed: View {
    let message: String
    let retry: () -> Void

    init(_ message: String, retry: @escaping () -> Void) {
        self.message = message
        self.retry = retry
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(message, systemImage: "exclamationmark.triangle")
            Button(PageText.retry, action: retry).buttonStyle(.main)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.18), in: .rect(cornerRadius: 12))
        .padding(16)
    }
}
