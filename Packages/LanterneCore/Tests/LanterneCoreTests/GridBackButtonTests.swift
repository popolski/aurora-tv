import Testing
@testable import LanterneCore

/// Bouton Retour dans une grille d'affiches (Films, Séries, Ma liste).
@Suite("Retour en haut de la liste")
struct GridBackButtonTests {
    private let ids = (1...40).map { "film\($0)" }

    private func target(from focused: String?, in ids: [String]? = nil, scrolledDown: Bool = false) -> String? {
        GridBackButton.target(ids: ids ?? self.ids, focused: focused, columns: 6, scrolledDown: scrolledDown)
    }

    @Test func farDownTheListItGoesToTheFirstPoster() {
        #expect(target(from: "film40") == "film1")
        #expect(target(from: "film20") == "film1")
    }

    @Test func theSecondRowAlreadyCounts() {
        #expect(target(from: "film7") == "film1")
    }

    /// Déjà en haut : tvOS garde la main et montre les onglets.
    @Test func onTheFirstRowTheSystemShowsTheTabs() {
        #expect(target(from: "film1") == nil)
        #expect(target(from: "film6") == nil)
    }

    /// Focus sur le sélecteur ou le menu des genres, au-dessus de la grille.
    @Test func outsideTheGridTheSystemShowsTheTabs() {
        #expect(target(from: nil) == nil)
    }

    /// Défilement rapide : tvOS donne le focus à son index, aucune affiche ne l'a.
    @Test func duringAFastScrollItGoesToTheFirstPoster() {
        #expect(target(from: nil, scrolledDown: true) == "film1")
        #expect(target(from: nil, in: [], scrolledDown: true) == nil)
    }

    /// Une affiche retirée de la liste entre-temps ne doit jamais bloquer la sortie.
    @Test func anUnknownPosterNeverTrapsTheUser() {
        #expect(target(from: "autre") == nil)
        #expect(target(from: "autre", scrolledDown: true) == nil)
        #expect(target(from: "film1", in: []) == nil)
    }
}
