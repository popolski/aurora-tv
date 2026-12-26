import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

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
        let zone = Size(screen)
        guard zone.isKnown else { return CGRect(x: 0, y: 0, width: 0, height: 0) }
        let picture = [Size(video), Size(canvas)].first(where: \.isKnown) ?? zone
        let plane = Size(canvas).isKnown ? Size(canvas) : picture
        let aspect: Double = pixelAspect.isFinite && pixelAspect > 0 ? pixelAspect : 1

        // Sur l'image codée : même largeur, centré en hauteur.
        let planeHeight: Double = plane.height * picture.width / plane.width
        let planeTop: Double = (picture.height - planeHeight) / 2

        // De l'image codée à l'écran : entière et centrée, pixels étirés si besoin.
        let scaleY: Double = min(zone.width / (picture.width * aspect), zone.height / picture.height)
        let shownWidth: Double = picture.width * aspect * scaleY
        let left: Double = (zone.width - shownWidth) / 2
        let top: Double = (zone.height - picture.height * scaleY) / 2

        let x: Double = left + Double(position.origin.x) * shownWidth
        let y: Double = top + (planeTop + Double(position.origin.y) * planeHeight) * scaleY
        let width: Double = Double(position.size.width) * shownWidth
        let height: Double = Double(position.size.height) * planeHeight * scaleY
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// Dimensions en `Double` : les mélanges avec `CGFloat` ralentissent trop le compilateur.
    private struct Size {
        var width: Double
        var height: Double
        init(_ size: CGSize) { width = Double(size.width); height = Double(size.height) }
        var isKnown: Bool { width > 0 && height > 0 }
    }
}
