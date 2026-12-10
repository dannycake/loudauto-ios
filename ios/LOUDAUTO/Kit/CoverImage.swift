// Cover art from Spotify's image CDN (i.scdn.co): the smallest size given that is at least as
// wide as it is drawn, fetched through a URLCache (memory and disk) and decoded off the main actor.
import SwiftUI
import UIKit

/// spot-core's `pick_image`.
enum CoverPick {
    /// The smallest of `images` at least `px` wide (an unknown width counts as the widest); else
    /// the widest.
    static func pick(_ images: [PageImage], px: UInt32) -> PageImage? {
        let width = { (i: PageImage) in i.width.map(UInt64.init) ?? .max }
        return images.filter { width($0) >= UInt64(px) }.min { width($0) < width($1) }
            ?? images.max { width($0) < width($1) }
    }
}

/// The covers fetched: decoded ones in memory, the bytes in a URLCache on disk.
final class Covers: @unchecked Sendable {
    static let shared = Covers()

    private let session: URLSession
    /// Decoded covers, so a row scrolled back into view draws at once. NSCache is thread-safe.
    private let decoded = NSCache<NSString, UIImage>()

    private init() {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("covers", isDirectory: true)
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 50 << 20, diskCapacity: 200 << 20, directory: folder)
        // A cover's URL names its bytes: what is cached is good for ever.
        config.requestCachePolicy = .returnCacheDataElseLoad
        session = URLSession(configuration: config)
        decoded.countLimit = 300
    }

    func cached(_ url: String) -> UIImage? {
        decoded.object(forKey: url as NSString)
    }

    /// The cover at `url`, decoded for display; `nil` when it can't be had.
    func load(_ url: String) async -> UIImage? {
        if let hit = cached(url) { return hit }
        guard let u = URL(string: url), u.scheme == "https" else { return nil }
        guard let (data, response) = try? await session.data(from: u),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let image = await UIImage(data: data)?.byPreparingForDisplay() else { return nil }
        decoded.setObject(image, forKey: url as NSString)
        return image
    }
}

/// A cover filling the frame its caller gives it, cropped to fit; a quiet square until it comes.
/// `points` is the width it is drawn at, to pick the size.
struct CoverImage: View {
    let images: [PageImage]
    let points: CGFloat
    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?

    init(_ images: [PageImage], points: CGFloat) {
        self.images = images
        self.points = points
    }

    private var url: String? {
        CoverPick.pick(images, px: UInt32((points * scale).rounded(.up)))?.url
    }

    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "music.note").foregroundStyle(.tertiary)
                }
            }
            .clipped()
            .task(id: url) {
                guard let url else { return image = nil }
                image = Covers.shared.cached(url)
                if image == nil { image = await Covers.shared.load(url) }
            }
            .accessibilityHidden(true)
    }
}

extension CoverImage {
    /// A square cover `side` points wide.
    func square(_ side: CGFloat, corner: CGFloat = 4) -> some View {
        frame(width: side, height: side).clipShape(.rect(cornerRadius: corner))
    }
}
