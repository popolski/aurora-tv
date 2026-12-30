/// Bouton Retour dans une grille d'affiches : un premier appui remonte en haut de la liste, le
/// suivant montre les onglets.
public enum GridBackButton {
    /// Affiche à rejoindre, ou `nil` si tvOS doit garder la main : focus sur la première rangée,
    /// au-dessus de la grille, ou sur une affiche qui n'est plus dans la liste.
    ///
    /// `focused` vaut aussi `nil` pendant un défilement rapide : tvOS affiche alors un index, qui
    /// prend le focus. `scrolledDown` distingue ce cas du sélecteur placé au-dessus de la grille.
    public static func target(ids: [String], focused: String?, columns: Int, scrolledDown: Bool) -> String? {
        guard let focused else { return scrolledDown ? ids.first : nil }
        guard let index = ids.firstIndex(of: focused), index >= columns else { return nil }
        return ids.first
    }
}
