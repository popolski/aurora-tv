import SwiftUI
import LanterneCore

/// Carte paysage 16:9 : image de fond, logo ou titre, progression. Signale son focus pour
/// alimenter le bandeau.
struct BackdropCard: View {
    static let size = CGSize(width: 400, height: 225)

    let title: String
    /// Image de fond (préférée) ; à défaut, `fallbackURL` (affiche) est recadrée.
    let imageURL: URL?
    var fallbackURL: URL?
    var logoURL: URL?
    /// Film d'origine en écriture non latine : un logo sans texte reconnu est écarté.
    var nonLatinOrigin = false
    var subtitle: String?
    /// Précision longue (« S02E03 · Aujourd'hui ») : sous le titre plutôt qu'à sa droite.
    var stacksSubtitle = false
    var progress: Double?
    /// Film probablement encore à l'affiche : pastille discrète en haut à droite.
    var inCinema = false
    /// Étiquette en haut à droite (« Nouvel épisode »).
    var badge: String?
    var route: Route?
    var action: (() -> Void)?
    /// Titre en cours : le clic (`action`) reprend la lecture, la fiche passe dans le menu d'appui long.
    var resuming: MetaItem?
    var onFocus: (() -> Void)?

    @FocusState private var focused: Bool
    @State private var glow = CardGlow()

    var body: some View {
        Group {
            if let route {
                NavigationLink(value: route) { artwork }.buttonStyle(GlassCardButtonStyle(glow: glow.color))
            } else {
                Button { action?() } label: { artwork }.buttonStyle(GlassCardButtonStyle(glow: glow.color))
            }
        }
        .focused($focused)
        .onChange(of: focused) { _, isFocused in
            glow.focusChanged(isFocused)
            if isFocused { onFocus?() }
        }
        .titleActions(resuming ?? route?.title, inProgress: resuming != nil)
        .accessibilityLabel(Text([title, subtitle].compactMap { $0 }.joined(separator: ", ")))
    }

    private var artwork: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteImage(url: imageURL ?? fallbackURL, maxPixel: 800, placeholder: {
                ZStack {
                    LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.05)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "film").font(.system(size: 40)).foregroundStyle(Theme.textTertiary)
                }
            }, onLoaded: { glow.received($0) })
            .frame(width: Self.size.width, height: Self.size.height)
            .clipped()

            LinearGradient(stops: [.init(color: .clear, location: 0.42), .init(color: .black.opacity(0.24), location: 0.6),
                                   .init(color: .black.opacity(0.76), location: 1)],
                           startPoint: .top, endPoint: .bottom)

            caption
                .padding(.horizontal, 22)
                .padding(.bottom, 24)

            CardBadge(text: badge, inCinema: inCinema)
            if let progress, progress > 0 { EdgeProgress(value: progress) }
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    @ViewBuilder private var caption: some View {
        let label = subtitle.map { Text($0).font(.manrope(19, .bold)).foregroundStyle(Color.white.opacity(0.88)).lineLimit(1) }
        if stacksSubtitle {
            VStack(alignment: .leading, spacing: 8) {
                logo(width: 260, height: 54)
                label
            }
        } else {
            HStack(alignment: .bottom, spacing: 12) {
                logo(width: subtitle == nil ? 260 : 196, height: 60)
                Spacer(minLength: 0)
                label?.fixedSize()
            }
        }
    }

    private func logo(width: CGFloat, height: CGFloat) -> some View {
        TitleLogo(title: title, url: logoURL, nonLatinOrigin: nonLatinOrigin, maxWidth: width, maxHeight: height, font: .manrope(25, .heavy))
    }
}

/// Étiquette d'une carte, en haut à droite : « Nouvel épisode », « Playlist »… ou « au cinéma ».
struct CardBadge: View {
    let text: String?
    let inCinema: Bool

    var body: some View {
        Group {
            if let text {
                Badge(text: text, tint: Theme.accent, announced: false)
            } else if inCinema {
                CinemaBadge()
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
}

/// Progression sur toute la largeur du bord inférieur d'une carte (coins coupés par la carte).
struct EdgeProgress: View {
    let value: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Color.white.opacity(0.26)
                Theme.accent.frame(width: max(8, geo.size.width * min(max(value, 0), 1)))
            }
        }
        .frame(height: 6)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

/// Fond plein écran : image du titre mis en avant ; ses couleurs éclairent toute l'interface.
struct BillboardBackdrop: View {
    @Environment(Ambient.self) private var ambient
    let meta: MetaItem?
    var trailerURL: URL?
    var onTrailerPlaying: (Bool) -> Void = { _ in }

    var body: some View {
        ZStack {
            Theme.backgroundDeep
            // Même vue d'image d'un titre à l'autre : fondu enchaîné, sans trou ni saut.
            CrossfadeImage(url: meta?.background ?? meta?.poster, maxPixel: 1920, duration: 0.6,
                           onLoaded: { ambient.update(from: $0) })
                .blur(radius: meta?.background == nil ? 40 : 0)
                .backdropFill()
            TrailerBackdrop(url: trailerURL, onPlayingChange: onTrailerPlaying)
                .backdropFill()
            AuroraVeil()
        }
        .ignoresSafeArea()
    }
}

/// Informations du bandeau (non focalisables) : logo ou titre, ligne d'informations, résumé.
struct BillboardInfo: View {
    let meta: MetaItem?
    /// Bande-annonce en cours : le résumé s'efface pour laisser voir l'image.
    var dimmed = false
    /// Version réduite (Films, Séries, Ma liste) : logo plus petit, résumé sur deux lignes, pour
    /// laisser la place à la grille.
    var compact = false

    /// Gabarit fixe (logo ou titre, informations, lignes de résumé réservées) : le bloc ne change
    /// jamais de hauteur d'un titre à l'autre, donc rien ne saute.
    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 14 : 20) {
            TitleLogo(title: meta?.name ?? "", url: meta?.displayLogo, nonLatinOrigin: meta?.nonLatinOrigin ?? false,
                      maxWidth: compact ? 560 : 640, maxHeight: compact ? 126 : 212,
                      font: compact ? .manrope(60, .heavy) : .manrope(88, .heavy))
            ZStack(alignment: .leading) {
                if let meta { FactsRow(meta: meta, genres: compact ? 2 : 1, showsKind: !compact) }
            }
            .frame(height: 34, alignment: .leading)

            Text(meta?.description ?? " ")
                .font(.manrope(26, .medium))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(compact ? 2 : 3, reservesSpace: true)
                .frame(width: compact ? 1040 : 880, alignment: .topLeading)
                .shadow(color: .black.opacity(0.35), radius: 6)
                .contentTransition(.opacity)
                .opacity(dimmed ? 0 : 1)
                .animation(.easeInOut(duration: 0.8), value: dimmed)
        }
        .animation(.easeInOut(duration: 0.35), value: meta?.id)
        .frame(maxWidth: .infinity, alignment: .bottomLeading)
    }
}

/// Position dans le défilement du bandeau : un trait par titre, le titre affiché plus long et plein.
struct RotationDots: View {
    let count: Int
    let index: Int

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(Color.white.opacity(i == index ? 0.95 : 0.3))
                    .frame(width: i == index ? 34 : 16, height: 4)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: index)
        .accessibilityHidden(true)
    }
}
