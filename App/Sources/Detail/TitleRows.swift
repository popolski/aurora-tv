import SwiftUI
import LanterneCore

/// Réalisation et distribution, avec photos (TMDB par le NAS ; initiales sinon). Un clic ouvre
/// la filmographie.
struct CastRow: View {
    let people: [CastMember]
    let route: (CastMember) -> Route?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader(title: "Distribution")
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 24) {
                    ForEach(people) { person in
                        if let destination = route(person) {
                            NavigationLink(value: destination) { PersonCard(person: person) }
                                .buttonStyle(PersonButtonStyle())
                        } else {
                            PersonCard(person: person)
                        }
                    }
                }
                .padding(.horizontal, Theme.horizontalMargin)
                .padding(.vertical, 24)
            }
            .scrollClipDisabled()
        }
        .focusGroup()
    }
}

private struct PersonCard: View {
    let person: CastMember
    @Environment(\.isFocused) private var isFocused

    private static let size: CGFloat = 150

    private var caption: String? { person.role == .director ? "Réalisation" : person.character }

    var body: some View {
        VStack(spacing: 10) {
            RemoteImage(url: person.photo, maxPixel: 400) {
                ZStack {
                    Theme.surfaceRaised
                    Text(person.initials).font(.manrope(40, .heavy)).foregroundStyle(Theme.textSecondary)
                }
            }
            // Portrait 2:3 : on garde le haut (le visage) dans le rond.
            .frame(width: Self.size, height: person.photo == nil ? Self.size : Self.size * 1.5)
            .frame(width: Self.size, height: Self.size, alignment: .top)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(Color.white.opacity(isFocused ? 0.95 : 0), lineWidth: 3))
            .scaleEffect(isFocused ? 1.08 : 1)
            .shadow(color: .black.opacity(isFocused ? 0.5 : 0.2), radius: isFocused ? 22 : 8, y: 8)
            VStack(spacing: 3) {
                Text(person.name).font(.manrope(20, .bold)).foregroundStyle(isFocused ? Theme.textPrimary : Theme.textSecondary)
                    .lineLimit(2).multilineTextAlignment(.center)
                if let caption {
                    Text(caption).font(.manrope(17, .semibold)).foregroundStyle(Theme.textTertiary).lineLimit(1)
                }
            }
        }
        .frame(width: 190)
        .animation(.easeOut(duration: 0.18), value: isFocused)
        .accessibilityElement(children: .combine)
    }
}

/// Le focus est dessiné par la carte (anneau autour de la photo).
private struct PersonButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Titres proches de celui de la fiche (TMDB par le NAS) ; ceux déjà vus sont estompés.
struct SimilarRow: View {
    let items: [DiscoveryItem]
    let watched: Set<String>

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader(title: "Titres similaires")
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 34) {
                    ForEach(items) { item in
                        PosterCard(title: item.title, imageURL: item.poster,
                                   fallbackURL: PosterFallback.url(id: item.imdbID, poster: item.poster),
                                   subtitle: [item.type == ContentType.series ? "Série" : nil, item.year.map(String.init)]
                                    .compactMap { $0 }.joined(separator: " · "),
                                   width: 180, route: .meta(item.meta))
                            .opacity(watched.contains(item.imdbID) ? 0.55 : 1)
                    }
                }
                .padding(.horizontal, Theme.horizontalMargin)
                .padding(.vertical, 30)
            }
            .scrollClipDisabled()
        }
        .focusGroup()
    }
}

/// Rangée « Saga » d'une fiche de film : les œuvres dans l'ordre, celle de la fiche
/// signalée, celles déjà vues estompées.
struct SagaRow: View {
    let saga: Saga
    let currentID: String
    let watched: Set<String>

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader(title: "Saga · \(saga.name)", subtitle: "\(saga.parts.count) œuvres")
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 34) {
                    ForEach(saga.parts) { part in
                        let isCurrent = part.imdbID == currentID
                        PosterCard(title: part.title, imageURL: part.posterURL, subtitle: caption(part),
                                   badge: isCurrent ? "Cette fiche" : nil, width: 180,
                                   route: isCurrent ? nil : .meta(MetaItem(id: part.imdbID, type: part.type,
                                                                           name: part.title, poster: part.posterURL)))
                            .opacity(!isCurrent && watched.contains(part.imdbID) ? 0.55 : 1)
                    }
                }
                .padding(.horizontal, Theme.horizontalMargin)
                .padding(.vertical, 30)
            }
            .scrollClipDisabled()
        }
        .focusGroup()
    }

    private func caption(_ part: SagaPart) -> String {
        var parts: [String] = []
        if let ordinal = part.ordinal, Double(ordinal) != nil { parts.append("n° \(ordinal)") }
        if let year = part.year { parts.append(String(year)) }
        if watched.contains(part.imdbID) { parts.append("vu") }
        return parts.joined(separator: " · ")
    }
}
