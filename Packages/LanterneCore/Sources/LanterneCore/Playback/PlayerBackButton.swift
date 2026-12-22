import Foundation

/// Ce qui est affiché dans le lecteur au moment d'un appui sur Menu.
public struct PlayerBackState: Sendable, Equatable {
    public enum Screen: Sendable {
        /// Ouverture d'une source (rien à l'écran).
        case starting
        /// Vidéo ouverte : en lecture, en pause ou en train de se remplir.
        case playing
        /// Erreur, absence d'image ou fin de lecture.
        case problem
    }

    public var screen: Screen
    public var stillWatchingPrompt: Bool
    public var panelOpen: Bool
    public var upNextVisible: Bool
    public var scrubbing: Bool
    public var skipVisible: Bool
    public var chromeVisible: Bool

    public init(screen: Screen, stillWatchingPrompt: Bool = false, panelOpen: Bool = false, upNextVisible: Bool = false,
                scrubbing: Bool = false, skipVisible: Bool = false, chromeVisible: Bool = false) {
        self.screen = screen; self.stillWatchingPrompt = stillWatchingPrompt; self.panelOpen = panelOpen
        self.upNextVisible = upNextVisible; self.scrubbing = scrubbing; self.skipVisible = skipVisible
        self.chromeVisible = chromeVisible
    }
}

public enum PlayerBackAction: String, Sendable {
    /// Même appui déjà traité par l'autre voie.
    case none
    case dismissStillWatching, closePanel, dismissUpNext, cancelScrub, dismissSkip, hideChrome, closePlayer
}

/// Voie par laquelle tvOS livre l'appui.
public enum PlayerBackRoute: String, Sendable {
    /// Commande de sortie SwiftUI (surcouche).
    case overlay
    /// Contrôleur UIKit du lecteur.
    case remote
}

/// Bouton Menu du lecteur : ferme toujours l'élément le plus proche de l'utilisateur, et le
/// film seulement quand il ne reste rien d'autre.
///
/// tvOS peut livrer un même appui par les deux voies. Le second passage voyait alors un écran
/// déjà changé et fermait le film : il est ignoré.
public struct PlayerBackButton: Sendable {
    /// Au-delà, un appui venu de l'autre voie est un nouvel appui.
    static let duplicateDelay: TimeInterval = 0.6

    private var last: (route: PlayerBackRoute, date: Date)?

    public init() {}

    public mutating func press(from route: PlayerBackRoute, state: PlayerBackState, at date: Date = Date()) -> PlayerBackAction {
        if let last, last.route != route, date.timeIntervalSince(last.date) < Self.duplicateDelay {
            self.last = nil  // un seul doublon par appui
            return .none
        }
        last = (route, date)
        return Self.action(for: state)
    }

    private static func action(for state: PlayerBackState) -> PlayerBackAction {
        if state.stillWatchingPrompt { return .dismissStillWatching }
        if state.panelOpen { return .closePanel }
        if state.upNextVisible { return .dismissUpNext }
        guard state.screen == .playing else { return .closePlayer }
        if state.scrubbing { return .cancelScrub }
        if state.skipVisible { return .dismissSkip }
        return state.chromeVisible ? .hideChrome : .closePlayer
    }
}
