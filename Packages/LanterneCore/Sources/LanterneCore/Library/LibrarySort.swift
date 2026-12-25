import Foundation

/// Tri des titres de Ma liste.
public enum LibrarySort: String, Sendable, CaseIterable, Identifiable {
    case recent, rating, duration

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .recent: "Ajout récent"
        case .rating: "Mieux notés"
        case .duration: "Plus courts"
        }
    }

    /// La note et la durée viennent des fiches complètes, pas de la bibliothèque.
    public var needsDetails: Bool { self != .recent }

    /// À valeur égale, l'ordre de la liste est gardé ; une valeur inconnue passe à la fin.
    public func apply(to items: [LibraryItem], details: [String: MetaItem]) -> [LibraryItem] {
        let value: (LibraryItem) -> Double?
        switch self {
        case .recent: return items
        case .rating: value = { details[$0.id]?.imdbRating.flatMap(Double.init).map { -$0 } }
        case .duration: value = { details[$0.id]?.runtimeSeconds }
        }
        return items.enumerated()
            .map { (offset: $0.offset, item: $0.element, key: value($0.element) ?? .infinity) }
            .sorted { ($0.key, $0.offset) < ($1.key, $1.offset) }
            .map(\.item)
    }
}
