import SwiftUI
import UIKit
import LanterneCore

/// Logo prêt à afficher : marges vides rognées, passé en blanc s'il est trop sombre.
struct PreparedLogo {
    let image: UIImage
    let whiten: Bool
}

/// Prépare les logos hors du fil principal et garde le résultat.
actor LogoStore {
    static let shared = LogoStore()

    private final class Entry {
        let logo: PreparedLogo
        init(_ logo: PreparedLogo) { self.logo = logo }
    }
    private let cache = NSCache<NSString, Entry>()

    init() { cache.countLimit = 150 }

    /// `nil` : adresse sans image (certains addons annoncent un logo qui n'existe pas).
    func logo(for url: URL, maxPixel: Int) async -> PreparedLogo? {
        let key = "\(url.absoluteString)#\(maxPixel)" as NSString
        if let entry = cache.object(forKey: key) { return entry.logo }
        guard let image = await ImageLoader.shared.image(for: url, maxPixel: maxPixel), let logo = Self.prepare(image) else { return nil }
        cache.setObject(Entry(logo), forKey: key)
        return logo
    }

    /// Mesure sur une version réduite, puis découpe dans l'image d'origine.
    private nonisolated static func prepare(_ image: UIImage) -> PreparedLogo? {
        guard let cg = image.cgImage, cg.width > 0, cg.height > 0 else { return nil }
        let reduction = min(1, 400 / Double(max(cg.width, cg.height)))
        let width = max(1, Int(Double(cg.width) * reduction)), height = max(1, Int(Double(cg.height) * reduction))
        guard let pixels = image.rgba(width: width, height: height) else { return PreparedLogo(image: image, whiten: false) }
        guard let shape = LogoShape.analyse(rgba: pixels, width: width, height: height) else { return nil }
        let scaleX = Double(cg.width) / Double(width), scaleY = Double(cg.height) / Double(height)
        // Un pixel de plus de chaque côté : la réduction arrondit les bords.
        let visible = CGRect(x: Double(shape.x - 1) * scaleX, y: Double(shape.y - 1) * scaleY,
                             width: Double(shape.width + 2) * scaleX, height: Double(shape.height + 2) * scaleY)
            .integral.intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        guard let trimmed = cg.cropping(to: visible) else { return PreparedLogo(image: image, whiten: shape.isTooDark) }
        return PreparedLogo(image: UIImage(cgImage: trimmed), whiten: shape.isTooDark)
    }
}

/// Titre d'un film ou d'une série : son logo, sinon son nom. Le nom prend la place d'un logo
/// absent, introuvable ou écrit dans un alphabet non latin.
struct TitleLogo: View {
    let title: String
    let url: URL?
    /// Film d'origine en écriture non latine : un logo sans texte reconnu est écarté.
    var nonLatinOrigin = false
    let maxWidth: CGFloat
    let maxHeight: CGFloat
    let font: Font
    var lineLimit = 2

    private enum Phase { case waiting, text, logo(PreparedLogo) }
    @State private var phase: Phase = .waiting
    /// Adresse dont l'affichage est décidé : revenir sur l'écran ne recommence pas.
    @State private var settled: URL?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            switch phase {
            case .waiting:
                Color.clear
            case .text:
                Text(title)
                    .font(font)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(lineLimit)
                    .minimumScaleFactor(0.5)
                    .multilineTextAlignment(.leading)
                    .transition(.opacity)
            case .logo(let logo):
                let size = fitted(logo.image)
                Image(uiImage: logo.image)
                    .renderingMode(logo.whiten ? .template : .original)
                    .resizable()
                    .foregroundStyle(.white)
                    .frame(width: size.width, height: size.height)
                    .id(settled)
                    .transition(.opacity)
            }
        }
        .frame(width: maxWidth, height: maxHeight, alignment: .bottomLeading)
        .shadow(color: .black.opacity(0.45), radius: 14, y: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .task(id: url) { await load() }
    }

    private func load() async {
        guard let url else {
            settled = nil
            show(.text)
            return
        }
        guard url != settled else { return }
        // Le logo du titre précédent s'efface tout de suite, sinon il côtoierait les informations
        // du nouveau. Au bout d'une seconde, le nom s'affiche en attendant.
        settled = nil
        show(.waiting)
        let patience = Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if !Task.isCancelled, case .waiting = phase { show(.text) }
        }
        // Titre changé entre-temps : cette attente ne doit pas toucher au suivant.
        let logo = await withTaskCancellationHandler {
            await LogoStore.shared.logo(for: url, maxPixel: Int(min(1400, maxWidth * 2)))
        } onCancel: { patience.cancel() }
        patience.cancel()
        guard !Task.isCancelled else { return }
        settled = url
        guard let logo else { show(.text); return }
        show(.logo(logo))
        let readable = await LogoCheck.shared.isReadable(url, nonLatinOrigin: nonLatinOrigin)
        if !Task.isCancelled, !readable { show(.text) }
    }

    private func show(_ next: Phase) {
        withAnimation(.easeInOut(duration: 0.3)) { phase = next }
    }

    /// Plus grande taille qui tient dans le cadre, sans trop agrandir une petite image.
    private func fitted(_ image: UIImage) -> CGSize {
        let width = max(1, image.size.width), height = max(1, image.size.height)
        let scale = min(maxWidth / width, maxHeight / height, 1.6)
        return CGSize(width: width * scale, height: height * scale)
    }
}
