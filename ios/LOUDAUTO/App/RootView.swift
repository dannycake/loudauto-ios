// The window: the screen the state calls for (`Screen.of`), under the banners for the engine's
// connection, Soloist's expiry and the latest notice.
import SwiftUI

enum Theme {
    /// Spotify Green.
    static let green = Color(red: 0x1E / 255, green: 0xD7 / 255, blue: 0x60 / 255)
    /// Spotify Black: the words on green buttons.
    static let black = Color(red: 0x19 / 255, green: 0x14 / 255, blue: 0x14 / 255)
    /// Every screen's background: true black, so an OLED screen's pixels are off (the owner:
    /// "I want it to be OLED friendly by default").
    static let background = Color.black
}

/// The action asked for on a screen: green, its words black.
struct MainButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) { configuration.label }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .tint(Theme.green)
            .foregroundStyle(Theme.black)
            .fontWeight(.semibold)
    }
}

extension PrimitiveButtonStyle where Self == MainButtonStyle {
    static var main: MainButtonStyle { MainButtonStyle() }
}

struct RootView: View {
    let boot: Boot
    let model: AppModel
    @State private var settingsShown = false

    private var screen: Screen {
        let failed: String? = if case .failed(let why) = boot.phase { why } else { nil }
        let screen = Screen.of(expiryDays: boot.expiryDays, bootFailed: failed, state: model.state)
        #if DEBUG
        // `-showMain YES`: the library's tabs whatever the login, to look at them without one.
        if UserDefaults.standard.bool(forKey: "showMain"), case .login = screen { return .main }
        #endif
        return screen
    }

    var body: some View {
        VStack(spacing: 0) {
            banners
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.background)
        .tint(Theme.green)
        .environment(model)
        .environment(model.pages)
        .sheet(isPresented: $settingsShown) {
            SettingsView(boot: boot, model: model)
                .presentationBackground(Theme.background)
                .preferredColorScheme(.dark)
        }
        // Spotify Green on true black, always: the app is dark whatever the system's appearance.
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private var banners: some View {
        if model.state != nil, !model.link.connected, boot.phase == .running {
            banner(Copy.reconnectingEngine, systemImage: "bolt.horizontal")
        }
        if let warning = Expiry.warning(days: boot.expiryDays) {
            banner(warning, systemImage: "exclamationmark.triangle")
        }
        if let toast = model.toast {
            banner(toast.text, systemImage: toast.level == .error ? "exclamationmark.triangle" : "info.circle")
                .onTapGesture { model.dismissToast() }
        }
    }

    private func banner(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(.quaternary, in: .rect(cornerRadius: 10))
            .padding(.horizontal, 12)
            .padding(.top, 4)
    }

    @ViewBuilder private var content: some View {
        switch screen {
        case .login(let step):
            LoginView(step: step) { model.send(.startLogin, "log in") }
        case .main:
            MainTabs { settingsShown = true }
        default:
            StatusView(screen: screen) { model.send(.restartPlayer, "restart the player") }
        }
    }
}
