// The library's login: Spotify's device code, approved in a browser (the desktop's screens.rs
// LogIn, Approve and LoginFailed).
import SwiftUI

struct LoginView: View {
    let step: LoginStep
    /// Starts the device-code login (again).
    let logIn: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 20) {
            Text("LOUDAUTO").font(.largeTitle.bold())
            switch step {
            case .loggedIn:
                EmptyView()
            case .needed:
                Button(Copy.logIn, action: logIn).buttonStyle(.main)
            case .prompt(let url, let code):
                Text("Go to").foregroundStyle(.secondary)
                Text(url).textSelection(.enabled).multilineTextAlignment(.center)
                Text("and enter").foregroundStyle(.secondary)
                Text(code)
                    .font(.system(size: 40, weight: .bold, design: .monospaced))
                    .textSelection(.enabled)
                if let link = URL(string: url) {
                    Button("Open") { openURL(link) }.buttonStyle(.main)
                }
                Text(Copy.waiting).foregroundStyle(.secondary)
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
                    .multilineTextAlignment(.center)
                Button(Copy.tryAgain, action: logIn).buttonStyle(.main)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
