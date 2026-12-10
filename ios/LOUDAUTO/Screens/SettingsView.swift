// Settings: the account, the Soloist build and how long it has left, and the stream's quality.
// There is no log-out: the engine's protocol has no such request.
import SwiftUI

/// The desktop's quality badge (bottom_bar.rs `quality_badge`): `FLAC 44.1 kHz` for a lossless
/// stream, `VORBIS 160 kbps` for a lossy one.
enum Quality {
    static let lossless: Set<String> = ["flac", "alac", "wav", "pcm", "aiff"]

    static func badge(_ q: StreamQuality) -> String {
        let codec = q.codec.uppercased()
        guard lossless.contains(q.codec.lowercased()) else {
            return "\(codec) \(q.bitrateBps / 1000) kbps"
        }
        var khz = String(format: "%.2f", Double(q.sampleRateHz) / 1000)
        while khz.hasSuffix("0") { khz.removeLast() }
        if khz.hasSuffix(".") { khz.removeLast() }
        return "\(codec) \(khz) kHz"
    }
}

struct SettingsView: View {
    let boot: Boot
    let model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Account") {
                    LabeledContent("Spotify", value: model.state?.username ?? "Not logged in")
                }
                Section("Soloist") {
                    LabeledContent("Version", value: boot.soloistVersion ?? "Unknown")
                    LabeledContent("Expires", value: expires)
                }
                Section("Playing") {
                    LabeledContent("Quality", value: quality)
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var expires: String {
        let days = boot.expiryDays ?? model.state?.soloistExpiresInDays.map(Int.init)
        guard let days else { return "Unknown" }
        if days <= 0 { return "Expired" }
        return days == 1 ? "In 1 day" : "In \(days) days"
    }

    private var quality: String {
        guard let player = model.state?.player, player.activeHere, let q = player.quality else { return "—" }
        return Quality.badge(q)
    }
}
