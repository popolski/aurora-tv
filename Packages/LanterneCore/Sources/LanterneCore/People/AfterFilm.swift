import Foundation

/// Que proposer quand un film (ou une série) se termine : la suite de la saga, sinon un titre proche.
public enum AfterFilm {
    public enum Reason: Sendable, Hashable {
        case saga(String)
        case similar

        public var label: String {
            switch self {
            case .saga(let name): "La suite · \(name)"
            case .similar: "Dans le même esprit"
            }
        }
    }

    public struct Suggestion: Sendable, Hashable {
        public var meta: MetaItem
        public var reason: Reason
    }

    /// Propositions par ordre de préférence, sans les titres déjà vus. Une seule suite de saga :
    /// proposer le troisième volet à qui n'a pas vu le deuxième n'aurait pas de sens.
    public static func suggestions(after id: String, saga: Saga?, similar: [DiscoveryItem], watched: Set<String>) -> [Suggestion] {
        var out: [Suggestion] = []
        if let saga, let index = saga.parts.firstIndex(where: { $0.imdbID == id }),
           let next = saga.parts[(index + 1)...].first(where: { !watched.contains($0.imdbID) }) {
            let meta = MetaItem(id: next.imdbID, type: next.type, name: next.title, poster: next.posterURL,
                                releaseInfo: next.year.map(String.init))
            out.append(Suggestion(meta: meta, reason: .saga(saga.name)))
        }
        for item in similar where item.imdbID != id && !watched.contains(item.imdbID) && !out.contains(where: { $0.meta.id == item.imdbID }) {
            out.append(Suggestion(meta: item.meta, reason: .similar))
        }
        return out
    }
}
