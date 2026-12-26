import Foundation

/// Place à l'écran d'un sous-titre en image (PGS, DVB, DVD).
///
/// Le moteur donne la position en **fractions du canevas** du sous-titre (0 à 1), pas en pixels.
/// Ce canevas a la largeur de l'image et le même centre, mais pas toujours sa hauteur : sur un film
/// dont les bandes noires ont été retirées, il reste en 16:9 et la ligne tombe dans la bande du bas.
public enum SubtitlePlacement {
    /// - Parameters:
    ///   - position: rectangle en fractions du canevas.
    ///   - canvas: canevas en pixels (`.zero` : inconnu, celui de la vidéo).
    ///   - video: image codée en pixels (`.zero` : inconnue, celle du canevas).
    ///   - pixelAspect: largeur d'un pixel affiché divisée par sa hauteur (DVD : ≠ 1).
    ///   - screen: zone où la vidéo est affichée entière et centrée.
    public static func frame(position: CGRect, canvas: CGSize, video: CGSize, pixelAspect: Double, screen: CGSize) -> CGRect {
        func known(_ s: CGSize) -> CGSize? { s.width > 0 && s.height > 0 ? s : nil }
        let picture = known(video) ?? known(canvas) ?? screen
        let plane = known(canvas) ?? picture
        guard let picture = known(picture), known(screen) != nil else { return .zero }
        let aspect = pixelAspect.isFinite && pixelAspect > 0 ? pixelAspect : 1

        // Sur l'image codée : même largeur, centré en hauteur.
        let planeHeight = plane.height * picture.width / plane.width
        let planeTop = (picture.height - planeHeight) / 2

        // De l'image codée à l'écran : entière et centrée, pixels étirés si besoin.
        let scaleY = min(screen.width / (picture.width * aspect), screen.height / picture.height)
        let scaleX = scaleY * aspect
        let left = (screen.width - picture.width * scaleX) / 2
        let top = (screen.height - picture.height * scaleY) / 2
        return CGRect(x: left + position.minX * picture.width * scaleX,
                      y: top + (planeTop + position.minY * planeHeight) * scaleY,
                      width: position.width * picture.width * scaleX,
                      height: position.height * planeHeight * scaleY)
    }
}
