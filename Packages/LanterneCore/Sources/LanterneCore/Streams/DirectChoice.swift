import Foundation

extension StreamItem {
    /// Fichier annoncé (nom et taille) : reste le même quand le lien, lui, change à chaque
    /// recherche (liens temporaires des débrideurs).
    public var fileKey: String? {
        guard let name = behaviorHints.filename?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
        return "\(name)|\(behaviorHints.videoSize.map(String.init) ?? "")"
    }
}

/// Lecture directe : reprise en un clic, touche Lecture/Pause sur une affiche.
extension SourceRanker {
    /// Au-delà, un addon qui tarde ne retient plus la lecture si une source est prête.
    public static let directPatience: TimeInterval = 12

    /// Source à lancer sans passer par la liste : celle de la dernière fois dès qu'elle apparaît
    /// (même lien ou même fichier) ; sinon la meilleure, une fois tous les addons entendus.
    /// `nil` : il faut encore attendre.
    public func directChoice(_ sources: [RankedSource], previousFile: String?, finished: Bool, waited: TimeInterval) -> RankedSource? {
        let ready = sources.filter { $0.playability.isPlayable && !$0.traits.debridUncached }
        if let fingerprint = previouslyUsedFingerprint, let same = ready.first(where: { $0.stream.fingerprint == fingerprint }) {
            return same
        }
        if let previousFile, let same = ready.first(where: { $0.stream.fileKey == previousFile }) { return same }
        guard finished || waited >= Self.directPatience else { return nil }
        return best(sources)
    }
}
