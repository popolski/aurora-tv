import SwiftUI
import LanterneCore

/// Affiche focalisable, avec ou sans légende.
struct PosterCard: View {
    let title: String
    let imageURL: URL?
    /// Affiche de secours si celle de l'addon manque ou ne se charge pas.
    var fallbackURL: URL?
    var subtitle: String?
    var shape: PosterShape = .poster
    var progress: Double?
    var badge: String?
    /// Film probablement encore à l'affiche : pastille discrète en haut à droite.
    var inCinema = false
    var width: CGFloat = Theme.Poster.width
    /// Titre et précision sous l'affiche ; inutiles quand le bandeau les montre déjà.
    var captioned = true
    /// Navigation vers une destination (prioritaire sur `action`).
    var route: Route?
    var action: (() -> Void)?
    /// Titre en cours : le clic (`action`) reprend la lecture, la fiche passe dans le menu d'appui long.
    var resuming: MetaItem?
    /// Appelé quand la carte prend le focus (panneau de détails d'Explorer).
    var onFocus: (() -> Void)?

    @FocusState private var focused: Bool
    @State private var glow = CardGlow()

    private var size: CGSize {
        switch shape {
        case .poster: CGSize(width: width, height: width * 1.5)
        case .square: CGSize(width: width * 1.1, height: width * 1.1)
        case .landscape: CGSize(width: width * 1.6, height: width * 0.9)
        }
    }

    @ViewBuilder private var focusable: some View {
        if let route {
            NavigationLink(value: route) { artwork }.buttonStyle(GlassCardButtonStyle(cornerRadius: 16, glow: glow.color))
        } else {
            Button { action?() } label: { artwork }.buttonStyle(GlassCardButtonStyle(cornerRadius: 16, glow: glow.color))
        }
    }

    private var artwork: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteImage(url: imageURL, maxPixel: Int(size.height * 2), fallback: fallbackURL,
                        placeholder: { PosterPlaceholder(title: title) }, onLoaded: { glow.received($0) })
            .frame(width: size.width, height: size.height)
            .clipped()

            CardBadge(text: badge, inCinema: inCinema)
            if let progress, progress > 0 { EdgeProgress(value: progress) }
        }
        .frame(width: size.width, height: size.height)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            focusable
                .focused($focused)
                .onChange(of: focused) { _, isFocused in
                    glow.focusChanged(isFocused)
                    if isFocused { onFocus?() }
                }
                .titleActions(resuming ?? route?.title, inProgress: resuming != nil)
                .accessibilityLabel(Text(title))

            if captioned {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.manrope(22, .bold))
                        .foregroundStyle(focused ? Theme.textPrimary : Theme.textSecondary)
                        .lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.manrope(19, .semibold)).foregroundStyle(Theme.textTertiary).lineLimit(1)
                    }
                }
                .frame(width: size.width, alignment: .leading)
                .offset(y: focused ? 14 : 0)
                .animation(.easeOut(duration: 0.2), value: focused)
            }
        }
    }
}

struct PosterPlaceholder: View {
    let title: String
    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.surfaceRaised, Theme.surface], startPoint: .top, endPoint: .bottom)
            Text(title)
                .font(.manrope(24, .bold))
                .foregroundStyle(Theme.textTertiary)
                .multilineTextAlignment(.center)
                .padding(16)
        }
    }
}

struct ProgressBar: View {
    let value: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.black.opacity(0.55))
                Capsule().fill(Theme.accent).frame(width: max(6, geo.size.width * min(max(value, 0), 1)))
            }
        }
    }
}

/// Rangée horizontale de cartes avec en-tête, chargement et erreurs.
struct ShelfRow<Item: Identifiable, Card: View>: View {
    let title: String
    var subtitle: String?
    let items: [Item]
    var isLoading = false
    var error: String?
    var cardSize = BackdropCard.size
    var spacing: CGFloat = 34
    var onReachEnd: (() -> Void)?
    @ViewBuilder let card: (Item) -> Card

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: title, subtitle: subtitle)
            if let error, items.isEmpty {
                Text(error).font(.meta).foregroundStyle(Theme.textTertiary)
                    .padding(.horizontal, Theme.horizontalMargin)
            } else if isLoading && items.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: spacing) {
                        ForEach(0..<9, id: \.self) { _ in
                            ShimmerBlock().frame(width: cardSize.width, height: cardSize.height)
                        }
                    }
                    .padding(.horizontal, Theme.horizontalMargin)
                    .padding(.vertical, 30)
                }
                .scrollDisabled(true)
                .scrollClipDisabled()
                .frame(height: cardSize.height + 70)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: spacing) {
                        ForEach(items) { item in
                            card(item)
                                .onAppear {
                                    if item.id == items.last?.id { onReachEnd?() }
                                }
                        }
                    }
                    .padding(.horizontal, Theme.horizontalMargin)
                    .padding(.vertical, 30)
                }
                .scrollClipDisabled()
                .frame(height: cardSize.height + 70)
            }
        }
        .focusGroup()
    }
}
