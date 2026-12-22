import ImageIO
import SwiftUI

/// Loads posters and channel logos small enough for where they are shown, and remembers them while scrolling.
final class Pictures: @unchecked Sendable {
    static let shared = Pictures()
    private let kept = NSCache<NSString, UIImage>()
    private let session: URLSession
    private init() {
        kept.totalCostLimit = 60 * 1024 * 1024
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(memoryCapacity: 4 << 20, diskCapacity: 200 << 20, directory: Disk.caches.appendingPathComponent("pictures"))
        c.requestCachePolicy = .returnCacheDataElseLoad
        c.timeoutIntervalForRequest = 20
        c.httpMaximumConnectionsPerHost = 6
        c.httpShouldSetCookies = false
        session = URLSession(configuration: c)
    }
    private func key(_ a: String, _ px: Int) -> NSString { "\(px) \(a)" as NSString }
    func ready(_ a: String, _ px: Int) -> UIImage? { kept.object(forKey: key(a, px)) }

    func load(_ a: String, _ px: Int) async -> UIImage? {
        if let i = ready(a, px) { return i }
        guard let u = URL(string: a), let (d, r) = try? await session.data(from: u), (r as? HTTPURLResponse)?.statusCode ?? 200 < 300 else { return nil }
        let o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                  kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: px]
        guard let s = CGImageSourceCreateWithData(d as CFData, nil), let c = CGImageSourceCreateThumbnailAtIndex(s, 0, o as CFDictionary) else { return nil }
        let i = UIImage(cgImage: c)
        kept.setObject(i, forKey: key(a, px), cost: c.bytesPerRow * c.height)
        return i
    }
}

struct Picture: View {
    let address: String?
    /// Longest side in points.
    let size: CGFloat
    var fill = true
    let fallback: String
    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let i = image {
                Image(uiImage: i).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
            } else {
                Text(fallback)
                    .font(.footnote.weight(.semibold)).foregroundStyle(Color.quiet)
                    .multilineTextAlignment(.center).lineLimit(4).minimumScaleFactor(0.7).padding(6)
            }
        }
        .accessibilityHidden(true)
        .task(id: address) {
            guard let a = address else { image = nil; return }
            let px = Int(size * scale)
            image = Pictures.shared.ready(a, px)
            if image == nil { image = await Pictures.shared.load(a, px) }
        }
    }
}
