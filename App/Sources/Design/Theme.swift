import SwiftUI
import LanterneCore
import Observation

/// Identité visuelle « Aurore » : l'image d'abord. L'affiche du contenu mis en
/// avant teinte tout l'écran ; surfaces translucides, capsules, Manrope.
enum Theme {
    /// Fond de repli (nuit violacée) quand aucune image ne teinte l'écran.
    static let background = Color(red: 0.071, green: 0.035, blue: 0.110)
    static let backgroundDeep = Color(red: 0.035, green: 0.024, blue: 0.059)
    /// Surfaces « verre » : blanc translucide.
    static let surface = Color.white.opacity(0.10)
    static let surfaceRaised = Color.white.opacity(0.18)
    static let stroke = Color.white.opacity(0.26)
    /// Boutons sans contour, posés sur une image.
    static let button = Color.white.opacity(0.16)
    /// Accent chaud (lueur d'aurore) pour les petits signaux : progression, badges.
    static let accent = Color(red: 1.0, green: 0.698, blue: 0.478)
    static let accentSoft = Color(red: 1.0, green: 0.698, blue: 0.478).opacity(0.2)
    /// Le focus est blanc : contraste maximal sur n'importe quelle image.
    static let focus = Color.white
    static let onFocus = Color(red: 0.102, green: 0.059, blue: 0.157)
    /// Étoile de la note IMDb.
    static let star = Color(red: 1.0, green: 0.812, blue: 0.361)
    static let textPrimary = Color.white
    static let textSecondary = Color.white.opacity(0.82)
    static let textTertiary = Color.white.opacity(0.6)
    static let danger = Color(red: 1.0, green: 0.48, blue: 0.45)
    static let success = Color(red: 0.55, green: 0.92, blue: 0.68)

    /// Marge latérale, en plus de la zone sûre des téléviseurs (80) : 100 points du bord.
    static let horizontalMargin: CGFloat = Platform.isTV ? 20 : 60
    static let rowSpacing: CGFloat = 40
    static let cornerRadius: CGFloat = 18

    enum Poster {
        static let width: CGFloat = 240
        static var height: CGFloat { width * 1.5 }
        /// Affiches sans légende des rangées de l'accueil.
        static let rowSize = CGSize(width: 228, height: 342)
        /// Affiche et sa légende.
        static let captionedSize = CGSize(width: width, height: height + 84)
        /// Grilles : 6 affiches, 1 720 points d'une marge à l'autre.
        static let gridSpacing: CGFloat = 56
        static let gridColumns = Array(repeating: GridItem(.fixed(width), spacing: gridSpacing), count: 6)
    }
}

extension Font {
    /// Manrope embarquée (licence OFL) ; repli sur la police système si absente.
    static func manrope(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        let name: String
        switch weight {
        case .heavy, .black: name = "Manrope-ExtraBold"
        case .bold: name = "Manrope-Bold"
        case .semibold: name = "Manrope-SemiBold"
        default: name = "Manrope-Medium"
        }
        // Taille fixe : sur iPad, le texte système est agrandi (canevas de télévision réduit),
        // la typographie Manrope garde ses tailles de télévision.
        return .custom(name, fixedSize: size)
    }

    /// Typographie lisible à plusieurs mètres (tailles de base tvOS à 1080p).
    static let heroTitle = Font.manrope(104, .heavy)
    static let screenTitle = Font.manrope(56, .heavy)
    static let sectionTitle = Font.manrope(31, .heavy)
    static let cardTitle = Font.manrope(24, .heavy)
    static let bodyLarge = Font.manrope(27, .medium)
    static let meta = Font.manrope(23, .semibold)
    static let badge = Font.manrope(19, .bold)
}

// MARK: - Teinte ambiante

/// Deux couleurs vives de l'image mise en avant, partagées par tous les écrans.
@MainActor
@Observable
final class Ambient {
    private(set) var primary = Color(VividPalette.fallback.primary)
    private(set) var secondary = Color(VividPalette.fallback.secondary)

    func update(from image: UIImage) {
        let palette = image.vividPalette
        withAnimation(.easeInOut(duration: 0.8)) {
            primary = Color(palette.primary)
            secondary = Color(palette.secondary)
        }
    }
}

// MARK: - Boutons

/// Capsule : principale (blanche) ou « verre ». Au focus : blanche, texte sombre, agrandie.
struct PillButtonStyle: ButtonStyle {
    var prominent = false
    /// Option sélectionnée (onglet, filtre) hors focus : capsule blanche discrète.
    var selected = false
    /// Version réduite (filtres, panneaux).
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, prominent: prominent, selected: selected, compact: compact)
    }

    private struct PillBody: View {
        let configuration: ButtonStyleConfiguration
        let prominent: Bool
        let selected: Bool
        let compact: Bool
        @Environment(\.isFocused) private var isFocused

        /// Le blanc plein est réservé au focus et à l'action principale : un choix actif est
        /// cerclé, sinon il se confond avec le bouton qui a le focus.
        private var filled: Bool { isFocused || (prominent && !selected) }

        var body: some View {
            configuration.label
                .font(.manrope(compact ? 20 : 25, .heavy))
                .lineLimit(1)
                .padding(.horizontal, compact ? 20 : 36)
                .padding(.vertical, compact ? 12 : 20)
                .foregroundStyle(filled ? Theme.onFocus : Theme.textPrimary)
                .background(
                    Capsule().fill(filled ? Theme.focus : (selected ? Theme.surfaceRaised : Theme.button))
                )
                .overlay(Capsule().strokeBorder(Color.white.opacity(selected && !filled ? 0.7 : 0), lineWidth: 2))
                // Ombre portée par le bouton entier, sinon le texte a aussi la sienne sur le blanc.
                .compositingGroup()
                .scaleEffect(isFocused ? 1.05 : (configuration.isPressed ? 0.96 : 1))
                .shadow(color: .black.opacity(isFocused ? 0.45 : 0), radius: 24, y: 12)
                .animation(.spring(response: 0.3, dampingFraction: 0.8), value: isFocused)
        }
    }
}

/// Bouton rond à icône (ajout à la liste, recherche…).
struct CircleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        CircleBody(configuration: configuration)
    }

    private struct CircleBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .font(.system(size: 31, weight: .semibold))
                .frame(width: 84, height: 84)
                .foregroundStyle(isFocused ? Theme.onFocus : Theme.textPrimary)
                .background(Circle().fill(isFocused ? Theme.focus : Theme.button))
                .compositingGroup()
                .scaleEffect(isFocused ? 1.1 : 1)
                .shadow(color: .black.opacity(isFocused ? 0.45 : 0), radius: 20, y: 10)
                .animation(.spring(response: 0.3, dampingFraction: 0.8), value: isFocused)
        }
    }
}

/// Icône et texte rapprochés (l'écart d'origine de tvOS est prévu pour les grands menus).
struct TightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            configuration.icon
            configuration.title
        }
    }
}

/// Conservé pour compatibilité : même rendu que la capsule.
typealias ActionButtonStyle = PillButtonStyle

/// Ligne de liste (sources, journaux) : verre, blanche au focus.
struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        RowBody(configuration: configuration)
    }

    private struct RowBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .padding(.horizontal, 30)
                .padding(.vertical, 22)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(Theme.textPrimary)
                // Le contenu des lignes (sources) garde ses couleurs : le focus
                // éclaircit le verre et ajoute un anneau blanc plutôt qu'un fond plein.
                .background(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(isFocused ? Color.white.opacity(0.26) : Theme.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(isFocused ? Theme.focus : Color.white.opacity(0.14), lineWidth: isFocused ? 4 : 1)
                )
                .compositingGroup()
                .scaleEffect(isFocused ? 1.015 : 1)
                .shadow(color: .black.opacity(isFocused ? 0.35 : 0), radius: 18, y: 8)
                .animation(.easeOut(duration: 0.15), value: isFocused)
        }
    }
}

/// Ligne d'une liste (Réglages, pistes du lecteur) : transparente au repos, blanche au focus.
struct ListRowButtonStyle: ButtonStyle {
    /// Bouton étroit (monter, descendre, retirer) au bout d'une ligne.
    var isIcon = false
    var destructive = false
    /// Ligne plus basse (panneau du lecteur).
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        RowBody(configuration: configuration, isIcon: isIcon, destructive: destructive, compact: compact)
    }

    private struct RowBody: View {
        let configuration: ButtonStyleConfiguration
        let isIcon: Bool
        let destructive: Bool
        let compact: Bool
        @Environment(\.isFocused) private var isFocused
        @Environment(\.isEnabled) private var isEnabled

        private var color: Color {
            if destructive { return isFocused ? Color(red: 0.72, green: 0.1, blue: 0.1) : Theme.danger }
            return isFocused ? Theme.onFocus : Theme.textPrimary
        }

        var body: some View {
            configuration.label
                .font(.manrope(compact ? 24 : 26, .bold))
                .padding(.horizontal, isIcon ? 0 : (compact ? 24 : 34))
                .padding(.vertical, isIcon ? 0 : (compact ? 12 : 18))
                .frame(minWidth: isIcon ? 78 : nil, maxWidth: isIcon ? 78 : .infinity, minHeight: compact ? 62 : 82,
                       alignment: isIcon ? .center : .leading)
                .foregroundStyle(color)
                .background(RoundedRectangle(cornerRadius: compact ? 20 : 26, style: .continuous)
                    .fill(isFocused ? Theme.focus : Color.white.opacity(configuration.isPressed ? 0.12 : 0)))
                .contentShape(Rectangle())
                .opacity(isEnabled ? 1 : 0.4)
                .compositingGroup()
                .scaleEffect(isFocused ? (isIcon ? 1.06 : 1.02) : 1)
                .shadow(color: .black.opacity(isFocused ? 0.4 : 0), radius: 22, y: 10)
                .animation(.easeOut(duration: 0.16), value: isFocused)
                .zIndex(isFocused ? 1 : 0)
        }
    }
}

/// Carte image focalisable. Au focus : liseré fin, agrandissement et halo de la couleur de l'image ;
/// les autres cartes sont légèrement assombries.
struct GlassCardButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = Theme.cornerRadius
    var glow: Color?

    func makeBody(configuration: Configuration) -> some View {
        CardBody(configuration: configuration, cornerRadius: cornerRadius, glow: glow)
    }

    private struct CardBody: View {
        let configuration: ButtonStyleConfiguration
        let cornerRadius: CGFloat
        let glow: Color?
        @Environment(\.isFocused) private var isFocused

        private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: cornerRadius, style: .continuous) }

        var body: some View {
            configuration.label
                .overlay(Color.black.opacity(isFocused || !Platform.isTV ? 0 : 0.14))
                .clipShape(shape)
                .overlay(shape.strokeBorder(Color.white.opacity(isFocused ? 0.95 : 0), lineWidth: 3))
                .background {
                    // Une seule carte a le focus : un seul halo dessiné à la fois.
                    if isFocused, let glow {
                        shape.fill(glow).padding(-8).blur(radius: 38).offset(y: 12).opacity(0.8)
                            .transition(.opacity)
                    }
                }
                .shadow(color: .black.opacity(isFocused ? 0.55 : 0.3), radius: isFocused ? 26 : 11, y: isFocused ? 18 : 7)
                .scaleEffect(isFocused ? 1.09 : (configuration.isPressed ? 0.97 : 1))
                .animation(.spring(response: 0.32, dampingFraction: 0.78), value: isFocused)
        }
    }
}

// MARK: - Éléments

/// Petite étiquette (4K, HDR, VF…). `announced` = information déclarée par
/// l'addon (non vérifiée), en contour ; détectée = pleine.
struct Badge: View {
    let text: String
    var tint: Color = Theme.textSecondary
    var announced = true

    var body: some View {
        Text(text)
            .font(.badge)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .foregroundStyle(announced ? tint : Theme.onFocus)
            .background(Capsule().fill(announced ? Color.white.opacity(0.08) : tint))
            .overlay(Capsule().strokeBorder(tint.opacity(announced ? 0.6 : 0), lineWidth: 1.5))
    }
}

/// Petite pastille « au cinéma » (icône seule) posée sur une miniature.
struct CinemaBadge: View {
    var body: some View {
        Image(systemName: "popcorn.fill")
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Capsule().fill(Theme.backgroundDeep.opacity(0.72)))
            .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.5), lineWidth: 1))
            .accessibilityLabel(Text("Au cinéma"))
    }
}

extension MetaItem {
    /// Probablement encore à l'affiche (estimation, voir `cinemaStatus`).
    var isInCinema: Bool { cinemaStatus() == .inTheaters }

    /// « Au cinéma » (estimation d'après la date de sortie) ou date de sortie en salle à venir.
    var cinemaLabel: String? {
        switch cinemaStatus() {
        case .inTheaters: "Au cinéma"
        case .upcoming(let date): "Au cinéma le \(date.formatted(.dateTime.day().month(.abbreviated)))"
        case nil: nil
        }
    }
}

struct SectionHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(title).font(.sectionTitle).foregroundStyle(Theme.textPrimary)
            if let subtitle {
                Text(subtitle).font(.manrope(20, .semibold)).foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(.horizontal, Theme.horizontalMargin)
        .accessibilityAddTraits(.isHeader)
    }
}

/// État vide ou d'erreur, centré, sur un panneau de verre.
struct MessageView: View {
    let systemImage: String
    let title: String
    var message: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: systemImage)
                .font(.system(size: 60, weight: .light))
                .foregroundStyle(Theme.textPrimary)
            Text(title).font(.manrope(36, .heavy)).foregroundStyle(Theme.textPrimary).multilineTextAlignment(.center)
            if let message {
                Text(message).font(.meta).foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center).frame(maxWidth: 1000)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(PillButtonStyle(prominent: true))
                    .padding(.top, 10)
            }
        }
        .padding(56)
        .background(GlassPanel(cornerRadius: 36))
        .frame(maxWidth: .infinity)
    }
}

/// Panneau de verre (fond translucide + bord clair).
struct GlassPanel: View {
    var cornerRadius: CGFloat = 36

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(.ultraThinMaterial)
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(Theme.backgroundDeep.opacity(0.35)))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
    }
}

/// Bloc de chargement animé (« squelette »).
struct ShimmerBlock: View {
    var cornerRadius: CGFloat = Theme.cornerRadius
    @State private var phase: CGFloat = -1

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Theme.surface)
            .overlay(
                GeometryReader { geo in
                    LinearGradient(colors: [.clear, Color.white.opacity(0.10), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: geo.size.width * 0.6)
                        .offset(x: phase * geo.size.width * 1.4)
                }
                .clipped()
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .onAppear {
                withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { phase = 1 }
            }
    }
}
