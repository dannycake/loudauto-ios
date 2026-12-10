// The heart: green and filled when the track is liked. A tap never toggles blind: it asks for the
// state it didn't show (`SetLiked`), and the engine's answer is what the store keeps.
import SwiftUI

struct HeartButton: View {
    let uri: String
    /// `nil` while unknown, drawn as not liked.
    let liked: Bool?
    var size: Font = .body

    @Environment(AppModel.self) private var model
    @Environment(PageStore.self) private var store
    @State private var asking = false

    var body: some View {
        let on = liked ?? false
        Button {
            asking = true
            Task {
                defer { asking = false }
                do {
                    try await store.setLiked(uri, !on)
                } catch {
                    model.failed("change the heart", error)
                }
            }
        } label: {
            Image(systemName: on ? "heart.fill" : "heart")
                .font(size)
                .foregroundStyle(on ? Theme.green : .secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(asking)
        .accessibilityLabel(on ? "Remove from Liked Songs" : "Save to Liked Songs")
    }
}
