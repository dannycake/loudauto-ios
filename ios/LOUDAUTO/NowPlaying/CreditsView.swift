// The current track's credits, as the desktop's side panel shows them: each role, the names under
// it. Asked for once per track; a failure stays, with Retry.
import SwiftUI

struct CreditsView: View {
    static let noCredits = "No credits"

    let player: PlayerState?

    @Environment(AppModel.self) private var model

    var body: some View {
        if let uri = player?.track?.uri, TrackExtras.isTrack(uri) {
            content(uri)
                .task(id: Asked(uri: uri, connected: model.link.connected)) {
                    if model.link.connected { await model.extras.askCredits(uri) }
                }
        } else {
            Dim(CreditsView.noCredits)
        }
    }

    @ViewBuilder private func content(_ uri: String) -> some View {
        switch model.extras.credits[uri] {
        case nil, .loading: LoadingView()
        case .failed(let why):
            Failed(why) { Task { await model.extras.askCredits(uri, retry: true) } }
        case .ready(let roles):
            let shown = CreditsView.shown(roles)
            if shown.isEmpty {
                Dim(CreditsView.noCredits)
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { _, role in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(role.role).font(.headline)
                            ForEach(Array(role.names.enumerated()), id: \.offset) { _, name in
                                Text(name).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
        }
    }

    /// The roles with a name and at least one named person, each with only its named people.
    nonisolated static func shown(_ roles: [CreditRole]) -> [CreditRole] {
        roles.compactMap { role in
            let names = role.names.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            guard !role.role.trimmingCharacters(in: .whitespaces).isEmpty, !names.isEmpty else { return nil }
            return CreditRole(role: role.role, names: names)
        }
    }

    private struct Asked: Equatable {
        let uri: String
        let connected: Bool
    }
}
