import SwiftUI

/// Apple TV ou iPad : la même interface sert aux deux. Ces cales gardent le comportement
/// propre à la télécommande sur tvOS (sections de focus, bouton Menu, focus par défaut)
/// et n'ont pas d'effet sur iPad, où tout passe par le toucher.
enum Platform {
    #if os(tvOS)
    static let isTV = true
    #else
    static let isTV = false
    #endif
}

extension View {
    /// Section de focus (tvOS) : déplacement prévisible entre rangées.
    @ViewBuilder func focusGroup() -> some View {
        #if os(tvOS)
        focusSection()
        #else
        self
        #endif
    }

    /// Bouton Menu / Retour de la télécommande (tvOS). `nil` : tvOS garde son comportement.
    @ViewBuilder func onBackCommand(perform action: (() -> Void)?) -> some View {
        #if os(tvOS)
        onExitCommand(perform: action)
        #else
        self
        #endif
    }

    /// Touche Lecture/Pause de la télécommande sur l'élément qui a le focus (tvOS).
    @ViewBuilder func onPlayPauseButton(perform action: @escaping () -> Void) -> some View {
        #if os(tvOS)
        onPlayPauseCommand(perform: action)
        #else
        self
        #endif
    }

    /// Élément qui reçoit le focus par défaut dans une portée (tvOS).
    @ViewBuilder func defaultFocusPreferred(_ prefers: Bool = true, in namespace: Namespace.ID) -> some View {
        #if os(tvOS)
        prefersDefaultFocus(prefers, in: namespace)
        #else
        self
        #endif
    }

    /// Portée de focus (tvOS).
    @ViewBuilder func focusScopeOnTV(_ namespace: Namespace.ID) -> some View {
        #if os(tvOS)
        focusScope(namespace)
        #else
        self
        #endif
    }

    /// Image ou vidéo de fond : elle remplit la zone sans jamais l'élargir (sur un écran
    /// moins allongé que 16:9, comme l'iPad, une image « remplissage » est plus large
    /// que l'écran et décalait toute la page).
    func backdropFill() -> some View {
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay { self }
            .clipped()
    }

    /// Interface conçue pour un écran de 1920 points (téléviseur) : sur iPad, elle est
    /// réduite à la largeur disponible (mêmes proportions, toucher compris).
    func tvCanvas() -> some View { modifier(TVCanvas()) }
}

/// Canevas de 1920 points de large, réduit à la taille de l'écran sur iPad.
struct TVCanvas: ViewModifier {
    static let designWidth: CGFloat = 1920

    func body(content: Content) -> some View {
        #if os(tvOS)
        content
        #else
        GeometryReader { geo in
            let scale = max(0.4, min(1, geo.size.width / Self.designWidth))
            // Canevas plus grand que l'écran, centré, puis réduit autour de son centre :
            // il occupe exactement l'écran (ancré en haut à gauche, le débordement était
            // centré avant la réduction et décalait tout vers la gauche — build 58).
            content
                // Texte système (réglages, listes) à la taille qu'il aurait sur le téléviseur.
                .dynamicTypeSize(.accessibility1)
                .frame(width: geo.size.width / scale, height: geo.size.height / scale)
                .scaleEffect(scale, anchor: .center)
                .frame(width: geo.size.width, height: geo.size.height)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .ignoresSafeArea()
        #endif
    }
}
