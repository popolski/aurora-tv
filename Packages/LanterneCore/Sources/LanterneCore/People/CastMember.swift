import Foundation

/// Personne d'une fiche : réalisation ou distribution, avec sa photo si le NAS la connaît (TMDB).
public struct CastMember: Sendable, Hashable, Identifiable {
    public var name: String
    public var role: CreditRole
    public var character: String?
    public var photo: URL?
    public var id: String { "\(role.rawValue)|\(name)" }

    public init(name: String, role: CreditRole, character: String? = nil, photo: URL? = nil) {
        self.name = name; self.role = role; self.character = character; self.photo = photo
    }

    /// « LM » pour Léa Martin : affiché à la place de la photo.
    public var initials: String {
        let words = name.split(separator: " ")
        let letters = [words.first, words.count > 1 ? words.last : nil].compactMap { $0?.first }
        return String(letters).uppercased()
    }

    /// Noms donnés par l'addon, sans photo (NAS absent, ancien, ou titre inconnu de TMDB).
    public static func fallback(from meta: MetaItem) -> [CastMember] {
        meta.directors.prefix(2).map { CastMember(name: $0, role: .director) }
            + meta.cast.prefix(12).map { CastMember(name: $0, role: .cast) }
    }

    static func parse(_ data: Data) -> [CastMember] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = object["items"] as? [[String: Any]] else { return [] }
        var seen = Set<String>()
        return items.prefix(40).compactMap { raw in
            guard let name = raw["name"] as? String, !name.isEmpty,
                  let role = (raw["role"] as? String).flatMap(CreditRole.init(rawValue:)) else { return nil }
            let character = (raw["character"] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(80)) }
            let member = CastMember(name: String(name.prefix(120)), role: role, character: character,
                                    photo: DiscoveryClient.image(raw["photo"]))
            return seen.insert(member.id).inserted ? member : nil
        }
    }
}
