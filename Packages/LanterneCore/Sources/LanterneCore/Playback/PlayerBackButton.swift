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
    case dismissStillWatching, closePanel, dismissUpNext, cancelScrub, dismissSkip, hideChrome, closePlayer
}

extension PlayerBackState {
    /// Bouton Menu du lecteur : ferme toujours l'élément le plus proche de l'utilisateur, et le
    /// film seulement quand il ne reste rien d'autre.
    public var backAction: PlayerBackAction {
        if stillWatchingPrompt { return .dismissStillWatching }
        if panelOpen { return .closePanel }
        if upNextVisible { return .dismissUpNext }
        guard screen == .playing else { return .closePlayer }
        if scrubbing { return .cancelScrub }
        if skipVisible { return .dismissSkip }
        return chromeVisible ? .hideChrome : .closePlayer
    }
}
