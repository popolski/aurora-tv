/// Bouton Retour dans une grille d'affiches : un premier appui remonte en haut de la liste, le
/// suivant montre les onglets.
public enum GridBackButton {
    /// Affiche à rejoindre, ou `nil` si tvOS doit garder la main : focus sur la première rangée,
    /// hors de la grille, ou sur une affiche qui n'est plus dans la liste.
    public static func target(ids: [String], focused: String?, columns: Int) -> String? {
        guard let focused, let index = ids.firstIndex(of: focused), index >= columns else { return nil }
        return ids.first
    }
}
