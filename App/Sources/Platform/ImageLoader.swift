import SwiftUI
import UIKit
import ImageIO
import LanterneCore

/// Chargement d'images distant : cache mémoire (images décodées et réduites à
/// la taille d'affichage), cache disque HTTP dans `Library/Caches`,
/// dédoublonnage des requêtes simultanées, annulation.
actor ImageLoader {
    static let shared = ImageLoader()

    private let memory = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private let session: URLSession
    private var reported = 0

    init() {
        memory.totalCostLimit = 160 * 1024 * 1024
        let config = URLSessionConfiguration.default
        let cacheDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Images", isDirectory: true)
        config.urlCache = URLCache(memoryCapacity: 8 * 1024 * 1024, diskCapacity: 150 * 1024 * 1024, directory: cacheDir)
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.timeoutIntervalForRequest = 20
        config.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: config)
    }

    /// Image réduite pour un côté maximal de `maxPixel` pixels.
    func image(for url: URL, maxPixel: Int) async -> UIImage? {
        let key = "\(url.absoluteString)#\(maxPixel)"
        if let cached = memory.object(forKey: key as NSString) { return cached }
        if let task = inFlight[key] { return await task.value }
        let session = self.session
        let task = Task<UIImage?, Never>.detached(priority: .utility) {
            let outcome = await ImageFetch.run(fetch: { ignoringCache in
                var request = URLRequest(url: url)
                request.cachePolicy = ignoringCache ? .reloadIgnoringLocalCacheData : .returnCacheDataElseLoad
                let (data, response) = try await session.data(for: request)
                return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
            }, decode: { data in
                data.count < 25 * 1024 * 1024 ? Self.downsample(data, maxPixel: maxPixel) : nil
            })
            switch outcome {
            case .image(let image): return image
            case .failed(let reason): await self.report(host: url.host ?? "?", reason: reason)
            case .missing, .cancelled: break
            }
            return nil
        }
        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil
        if let image {
            let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
            memory.setObject(image, forKey: key as NSString, cost: cost)
        }
        return image
    }

    nonisolated static func downsample(_ data: Data, maxPixel: Int) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return nil }
        let thumbOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ] as [CFString: Any] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// Échecs dans les journaux (serveur et raison), 40 au plus par lancement.
    private func report(host: String, reason: String) {
        guard reported < 40 else { return }
        reported += 1
        LogStore.shared.log(.warning, "images", "\(host) : \(reason)")
    }

    /// Vide les images en mémoire et sur le disque.
    func clear() {
        memory.removeAllObjects()
        session.configuration.urlCache?.removeAllCachedResponses()
    }
}

/// Image distante avec fondu d'apparition et emplacement de remplacement.
struct RemoteImage<Placeholder: View>: View {
    let url: URL?
    let maxPixel: Int
    var contentMode: ContentMode = .fill
    @ViewBuilder var placeholder: () -> Placeholder
    /// Appelé avec l'image chargée (teinte ambiante, etc.).
    var onLoaded: ((UIImage) -> Void)?

    @State private var image: UIImage?
    @State private var loadedURL: URL?

    var body: some View {
        ZStack {
            // Le remplaçant disparaît une fois l'image chargée : indispensable pour
            // les logos transparents (sinon le titre texte reste visible dessous).
            if image == nil {
                placeholder()
            }
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            }
        }
        .task(id: url) {
            guard let url else { image = nil; return }
            // L'image en place reste affichée jusqu'à ce que la nouvelle soit prête
            // (ex. affiche remplacée par l'image de fond préchargée) : pas de flash.
            let loaded = await ImageLoader.shared.image(for: url, maxPixel: maxPixel)
            guard !Task.isCancelled else { return }
            if loaded == nil, image != nil, loadedURL != nil, loadedURL != url { return }
            withAnimation(.easeOut(duration: 0.25)) {
                image = loaded
                loadedURL = url
            }
            if let loaded { onLoaded?(loaded) }
        }
    }
}

/// Image qui garde l'image affichée tant que la suivante n'est pas prête, puis
/// enchaîne en fondu : aucun « trou » ni saut quand l'adresse change.
struct CrossfadeImage: View {
    let url: URL?
    let maxPixel: Int
    var contentMode: ContentMode = .fill
    var alignment: Alignment = .center
    var duration: Double = 0.45
    var onLoaded: ((UIImage) -> Void)?

    @State private var current: UIImage?
    @State private var currentURL: URL?

    var body: some View {
        ZStack(alignment: alignment) {
            if let current {
                Image(uiImage: current)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
                    .id(currentURL)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: duration), value: currentURL)
        .task(id: url) {
            guard let url else {
                current = nil
                currentURL = nil
                return
            }
            guard url != currentURL else { return }
            guard let image = await ImageLoader.shared.image(for: url, maxPixel: maxPixel), !Task.isCancelled else { return }
            current = image
            currentURL = url
            onLoaded?(image)
        }
    }
}
