import Foundation

/// Titres sans fiche IMDb de la liste de lecture de l'utilisateur. Les addons cherchent par
/// identifiant IMDb : ces titres-là ne peuvent venir que de son abonnement. Le NAS les présente
/// comme un addon Stremio et relaie la vidéo ; l'adresse de l'abonnement reste sur le NAS.
///
/// Cet addon n'est ni enregistré ni envoyé au compte Stremio, et ne répond qu'à ses propres titres.
public enum PlaylistAddon {
    public static let idPrefix = "aurora:"

    public static func descriptor(server: URL) -> AddonDescriptor {
        let types = [ContentType.movie, ContentType.series]
        let resources = ["meta", "stream"].map { ManifestResource(name: $0, types: types, idPrefixes: [idPrefix]) }
        let url = server.appendingPathComponent("playlist").appendingPathComponent("addon").appendingPathComponent("manifest.json")
        return AddonDescriptor(transportURL: url, manifest: AddonManifest(
            id: "io.github.popolski.aurora.playlist", version: "1.0.0", name: "Playlist", types: types,
            resources: resources, idPrefixes: [idPrefix]))
    }

    /// `aurora:m12` (film), `aurora:s12` (série) ou `aurora:s12:1:3` (épisode).
    public static func owns(_ id: String) -> Bool {
        guard id.hasPrefix(idPrefix), id.count <= 40 else { return false }
        let parts = id.dropFirst(idPrefix.count).split(separator: ":", omittingEmptySubsequences: false)
        guard let first = parts.first, first.hasPrefix("m") || first.hasPrefix("s"), parts.count <= 3 else { return false }
        return ([first.dropFirst()] + parts.dropFirst()).allSatisfy { number in
            !number.isEmpty && number.utf8.allSatisfy { (48...57).contains($0) }
        }
    }
}
