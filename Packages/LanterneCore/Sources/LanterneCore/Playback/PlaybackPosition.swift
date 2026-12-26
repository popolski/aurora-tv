import Foundation

/// Où en est la vidéo, quoi que fassent la source et le moteur.
///
/// Le moteur n'est pas une mémoire fiable : son horloge revient à zéro pendant une ouverture ou
/// après une panne, et certaines sources commencent au début quelle que soit la position demandée.
/// Cette valeur ne recule donc que si l'utilisateur l'a voulu (`userMoved`). Tant que la position
/// attendue n'est pas atteinte, rien n'est à enregistrer (`recordable` vaut `nil`).
public struct PlaybackPosition: Sendable {
    /// Ce que le lecteur doit faire après un relevé.
    public enum Advice: Equatable, Sendable {
        case none
        /// La lecture n'est pas où elle devrait être : y aller.
        case seek(TimeInterval)
        /// Cette source ne sait pas y aller (signalé une fois).
        case unreachable(TimeInterval)
    }

    private enum Expectation {
        case nothing
        /// Position à retrouver : ouverture d'une source, ou recul que personne n'a demandé.
        case restoring(TimeInterval)
        /// Déplacement demandé par l'utilisateur.
        case moving(TimeInterval)
    }

    /// En deçà, autant commencer au début.
    static let significant: TimeInterval = 5
    /// Écart admis : le moteur se cale sur l'image clé la plus proche.
    static let tolerance: TimeInterval = 30
    /// Lecture au mauvais endroit tolérée avant d'agir (le temps qu'un saut aboutisse).
    static let patience: TimeInterval = 3
    static let maxSeeks = 2
    /// Lecture au bon endroit après laquelle un nouvel écart est un nouvel incident.
    static let settled: TimeInterval = 60
    /// Temps laissé au moteur pour rejoindre un point choisi par l'utilisateur.
    static let moveWindow: TimeInterval = 10

    private var current: TimeInterval
    private var expectation: Expectation = .nothing
    private var waited: TimeInterval = 0
    private var attempts = 0
    private var lastMove: TimeInterval?

    public init(startingAt start: TimeInterval? = nil) {
        current = max(0, start ?? 0)
        reopen()
    }

    /// Départ à demander à la source (`nil` : début).
    public var start: TimeInterval? { current > Self.significant ? current : nil }

    /// Position à enregistrer, ou `nil` si la lecture n'est pas encore où elle devrait être.
    public var recordable: TimeInterval? {
        if case .restoring = expectation { return nil }
        return current > 0 ? current : nil
    }

    /// Même vidéo, nouvelle ouverture (autre source, nouvel essai, autre moteur).
    public mutating func reopen() {
        waited = 0
        attempts = 0
        lastMove = nil
        expectation = start.map { .restoring($0) } ?? .nothing
    }

    public mutating func userMoved(to target: TimeInterval) {
        current = max(0, target)
        lastMove = current
        waited = 0
        expectation = .moving(current)
    }

    /// Relevé du moteur, une fois la source ouverte. `elapsed` : temps écoulé depuis le précédent.
    public mutating func observe(_ position: TimeInterval, duration: TimeInterval, playing: Bool,
                                 elapsed: TimeInterval) -> Advice {
        guard position.isFinite, position > 0 else { return .none }
        if playing { waited += min(max(0, elapsed), 1) }
        switch expectation {
        case .restoring(let target):
            if position >= target - min(Self.tolerance, target / 2) {
                current = position
                expectation = .nothing
                waited = 0
                return .none
            }
            guard playing, duration > 0, attempts <= Self.maxSeeks, waited >= Self.patience else { return .none }
            waited = 0
            // Vidéo plus courte que la position : un saut mènerait à la fin (extrait, message d'erreur).
            attempts = target < duration ? attempts + 1 : Self.maxSeeks + 1
            return attempts <= Self.maxSeeks ? .seek(target) : .unreachable(target)
        case .moving(let target):
            if abs(position - target) <= Self.tolerance || waited > Self.moveWindow { current = position }
            if waited > Self.moveWindow { expectation = .nothing }
            return .none
        case .nothing:
            let wanted = lastMove.map { abs(position - $0) <= Self.tolerance } ?? false
            if duration > 0, position < current - Self.tolerance, !wanted {
                // Une source qui revient aussitôt en arrière n'est pas poursuivie sans fin.
                if waited > Self.settled { attempts = 0 }
                waited = 0
                expectation = .restoring(current)
            } else {
                current = position
            }
            return .none
        }
    }

    /// Le moteur annonce la fin : est-ce bien celle de la vidéo, ou une source qui s'interrompt ?
    public func reachedEnd(duration: TimeInterval) -> Bool {
        if case .restoring = expectation { return false }
        return duration <= 0 || Self.isFinished(position: current, duration: duration) || duration - current < 60
    }

    /// Vidéo terminée, générique compris : 90 % vus (règle de Stremio) et moins de dix minutes
    /// restantes. Sans cette seconde condition, un film de trois heures quitté vingt minutes
    /// avant la fin repartait du début.
    public static func isFinished(position: TimeInterval, duration: TimeInterval) -> Bool {
        duration > 0 && position > duration * 0.9 && duration - position < 600
    }
}
