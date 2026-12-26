import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Testing
@testable import LanterneCore

/// Le moteur donne la position d'un sous-titre en image (PGS, DVB, DVD) en fractions de son canevas.
@Suite struct SubtitlePlacementTests {
    private let screen = CGSize(width: 1920, height: 1080)
    /// Une ligne centrée en bas : 40 % de la largeur, 5 % de la hauteur.
    private let line = CGRect(x: 0.3, y: 0.85, width: 0.4, height: 0.05)

    private func expect(_ r: CGRect, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
                        sourceLocation: SourceLocation = #_sourceLocation) {
        let got: [Double] = [Double(r.origin.x), Double(r.origin.y), Double(r.size.width), Double(r.size.height)]
        let gap: Double = zip(got, [x, y, w, h]).map { abs($0 - $1) }.max() ?? 0
        #expect(gap < 0.01, "obtenu \(got)", sourceLocation: sourceLocation)
    }

    @Test func fractionsBecomePointsOnTheScreen() {
        let r = SubtitlePlacement.frame(position: line, canvas: CGSize(width: 1920, height: 1080),
                                        video: CGSize(width: 1920, height: 1080), pixelAspect: 1, screen: screen)
        expect(r, 576, 918, 768, 54)
    }

    @Test func ultraHDDiscLandsAtTheSamePlace() {
        let r = SubtitlePlacement.frame(position: line, canvas: CGSize(width: 3840, height: 2160),
                                        video: CGSize(width: 3840, height: 2160), pixelAspect: 1, screen: screen)
        expect(r, 576, 918, 768, 54)
    }

    /// Film recadré (bandes noires retirées) : le canevas du disque reste en 16:9, la ligne va dans la bande.
    @Test func croppedFilmKeepsLinesInTheLowerBar() {
        let r = SubtitlePlacement.frame(position: line, canvas: CGSize(width: 1920, height: 1080),
                                        video: CGSize(width: 1920, height: 800), pixelAspect: 1, screen: screen)
        expect(r, 576, 918, 768, 54)
    }

    /// Image 4:3 : bandes à gauche et à droite.
    @Test func fourByThreeStaysInsideThePicture() {
        let r = SubtitlePlacement.frame(position: line, canvas: CGSize(width: 1440, height: 1080),
                                        video: CGSize(width: 1440, height: 1080), pixelAspect: 1, screen: screen)
        expect(r, 240 + 432, 918, 576, 54)
    }

    /// DVD 720×576 en 16:9 : pixels non carrés, étirés avec l'image.
    @Test func anamorphicVideoStretchesTheLineWithThePicture() {
        let r = SubtitlePlacement.frame(position: line, canvas: CGSize(width: 720, height: 576),
                                        video: CGSize(width: 720, height: 576), pixelAspect: 64.0 / 45.0, screen: screen)
        expect(r, 576, 918, 768, 54)
    }

    @Test func unknownCanvasIsTheVideo() {
        let r = SubtitlePlacement.frame(position: line, canvas: .zero,
                                        video: CGSize(width: 1920, height: 800), pixelAspect: 1, screen: screen)
        expect(r, 576, 140 + 680, 768, 40)
    }

    @Test func unknownVideoIsTheCanvasThenTheScreen() {
        let canvas = SubtitlePlacement.frame(position: line, canvas: CGSize(width: 1440, height: 1080), video: .zero,
                                             pixelAspect: 0, screen: screen)
        expect(canvas, 672, 918, 576, 54)
        let nothing = SubtitlePlacement.frame(position: line, canvas: .zero, video: .zero, pixelAspect: .nan, screen: screen)
        expect(nothing, 576, 918, 768, 54)
    }
}
