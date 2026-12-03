import AppKit
import SwiftUI

/// Small in-memory image cache whose requests go through `ProxyGate`, so cover art served
/// by MA's image proxy loads through the public URL too (AsyncImage can't add headers).
@MainActor
final class ImageLoader {
    static let shared = ImageLoader()
    private let cache = NSCache<NSURL, NSImage>()
    private var inFlight: [URL: Task<NSImage?, Never>] = [:]

    init() { cache.countLimit = 300 }

    func cached(_ url: URL) -> NSImage? { cache.object(forKey: url as NSURL) }

    func load(_ url: URL) async -> NSImage? {
        if let image = cached(url) { return image }
        if let task = inFlight[url] { return await task.value }
        let task = Task<NSImage?, Never> {
            guard let (data, resp) = try? await URLSession.shared.data(for: ProxyGate.request(url)),
                  (resp as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true
            else { return nil }
            return NSImage(data: data)
        }
        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        if let image { cache.setObject(image, forKey: url as NSURL) }
        return image
    }
}

/// Drop-in for `AsyncImage(url:content:placeholder:)` backed by `ImageLoader`.
struct RemoteImage<Content: View, Placeholder: View>: View {
    let url: URL?
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: () -> Placeholder
    @ViewState private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                content(Image(nsImage: image))
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            guard let url else { return image = nil }
            if let cached = ImageLoader.shared.cached(url) { return image = cached }
            image = nil
            image = await ImageLoader.shared.load(url)
        }
    }
}
