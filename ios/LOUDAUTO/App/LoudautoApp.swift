// LOUDAUTO for iPhone: hosts Spotify's Soloist and LOUDAUTO's engine in this process and
// shows the engine's state the way the desktop window does.
import SwiftUI

@main
enum Entry {
    static func main() {
        // Soloist starts its crash reporter as a copy of the running executable
        // (`--type=crashpad-handler`). The phone refuses the spawn; where it succeeds (the
        // simulator) that copy is this app, so it quits at once and Soloist goes on without one.
        if CommandLine.arguments.dropFirst().contains(where: { $0.hasPrefix("--type=") }) { exit(0) }
        LoudautoApp.main()
    }
}

struct LoudautoApp: App {
    @State private var boot = Boot()
    @State private var model: AppModel
    /// The lock screen and Control Center, following the model's player.
    @State private var remote: RemoteControl
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let model = AppModel(link: EngineLink())
        _model = State(initialValue: model)
        _remote = State(initialValue: RemoteControl(model: model))
    }

    var body: some Scene {
        WindowGroup {
            RootView(boot: boot, model: model)
                .task {
                    model.start()
                    remote.start()
                    boot.start()
                }
                .onChange(of: boot.phase) { _, phase in
                    if phase == .running { model.link.start() }
                }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { boot.scene(active: true) }
            if phase == .background { boot.scene(active: false) }
        }
    }
}
