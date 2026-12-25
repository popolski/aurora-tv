import Foundation

/// Chargement d'une image en deux essais. Le premier peut venir du cache disque ; si la
/// réponse est mauvaise (erreur HTTP, réseau, image illisible), le second l'ignore : une
/// erreur gardée dans le cache ne prive plus une affiche de son image pendant des jours.
public enum ImageFetch {
    public enum Outcome<Image: Sendable>: Sendable {
        case image(Image)
        /// Le serveur répond qu'il n'a pas cette image (404, 410).
        case missing
        /// Échec, avec une raison sans adresse (journaux).
        case failed(String)
        case cancelled
    }

    public static func run<Image: Sendable>(
        retryDelay: Double = 0.8,
        fetch: @Sendable (_ ignoringCache: Bool) async throws -> (Data, Int),
        decode: @Sendable (Data) -> Image?
    ) async -> Outcome<Image> {
        var outcome = Outcome<Image>.cancelled
        for attempt in 0..<2 {
            if attempt > 0, retryDelay > 0 { try? await Task.sleep(nanoseconds: UInt64(retryDelay * 1_000_000_000)) }
            if Task.isCancelled { return .cancelled }
            do {
                let (data, status) = try await fetch(attempt > 0)
                if (200..<300).contains(status) {
                    if let image = decode(data) { return .image(image) }
                    outcome = .failed("image illisible")
                } else {
                    outcome = status == 404 || status == 410 ? .missing : .failed("HTTP \(status)")
                }
            } catch {
                if Task.isCancelled || error is CancellationError { return .cancelled }
                outcome = .failed(reason(error))
            }
        }
        return outcome
    }

    static func reason(_ error: any Error) -> String {
        if let error = error as? URLError { return "réseau, code \(error.errorCode)" }
        if let error = error as? NetworkError { return error.errorDescription ?? "réseau" }
        return "réseau"
    }
}

extension ImageFetch.Outcome: Equatable where Image: Equatable {}
