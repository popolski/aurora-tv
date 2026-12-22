import Foundation

/// Choix d'une autre source quand celle demandée ne s'ouvre pas.
///
/// Prudent : peu d'essais, jamais une langue moins bonne que celle de la source en échec,
/// jamais un lien annoncé hors cache.
public struct SourceFallback: Sendable {
    /// Essais automatiques après la première source.
    public static let maxAttempts = 2
    /// Échecs à partir desquels un service de débridage est écarté (abonnement expiré, panne).
    static let maxFailuresPerService = 2

    public private(set) var attempts = 0
    private let preferredAudioLanguage: String
    private var failedIDs: Set<String> = []
    private var failedURLs: Set<URL> = []
    private var failuresByService: [DebridService: Int] = [:]

    public init(preferredAudioLanguage: String) {
        self.preferredAudioLanguage = preferredAudioLanguage
    }

    /// Source suivante dans l'ordre du tri (puis depuis le début), ou `nil` s'il faut s'arrêter.
    public mutating func next(after failed: RankedSource, in ranked: [RankedSource]) -> RankedSource? {
        if failedIDs.insert(failed.id).inserted, let service = failed.traits.debrid {
            failuresByService[service, default: 0] += 1
        }
        if let url = failed.playability.playable?.url { failedURLs.insert(url) }
        guard attempts < Self.maxAttempts else { return nil }

        let position = ranked.firstIndex { $0.id == failed.id } ?? 0
        let tier = failed.traits.audioTier(preferred: preferredAudioLanguage)
        let found = (ranked[position...] + ranked[..<position]).first { candidate in
            guard let playable = candidate.playability.playable, playable.fit != .unlikely else { return false }
            if failedIDs.contains(candidate.id) || failedURLs.contains(playable.url) { return false }
            if candidate.traits.debridUncached { return false }
            if let service = candidate.traits.debrid, failuresByService[service, default: 0] >= Self.maxFailuresPerService {
                return false
            }
            return candidate.traits.audioTier(preferred: preferredAudioLanguage) >= tier
        }
        if found != nil { attempts += 1 }
        return found
    }

    /// L'utilisateur a choisi une source ou relancé : nouveaux essais permis (les échecs
    /// déjà constatés restent écartés).
    public mutating func userActed() {
        attempts = 0
    }
}
