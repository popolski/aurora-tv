import Foundation
import Testing
@testable import LanterneCore

@Suite("Couleurs vives d'une image")
struct VividPaletteTests {
    static func pixels(_ colors: [(UInt8, UInt8, UInt8)], each count: Int = 100) -> [UInt8] {
        colors.flatMap { c in (0..<count).flatMap { _ in [c.0, c.1, c.2, 255] } }
    }

    private func gap(_ a: HSB, _ b: HSB) -> Double { min(abs(a.hue - b.hue), 1 - abs(a.hue - b.hue)) }

    @Test func keepsTheTwoStrongestHuesInsteadOfTheirAverage() {
        // Bleu nuit et orange : la moyenne donnerait un brun gris.
        let palette = VividPalette(rgba: Self.pixels([(20, 60, 200), (20, 60, 200), (240, 130, 20)]))
        #expect(gap(palette.primary, HSB(hue: 0.63, saturation: 1, brightness: 1)) < 0.04)
        #expect(gap(palette.secondary, HSB(hue: 0.083, saturation: 1, brightness: 1)) < 0.04)
        #expect(palette.primary.brightness == 0.62)
        #expect(palette.primary.saturation <= 0.85)
    }

    @Test func neighbouringHuesCountAsOne() {
        let palette = VividPalette(rgba: Self.pixels([(200, 40, 20), (205, 55, 20), (200, 40, 40)]))
        #expect(gap(palette.primary, palette.secondary) > 0.07)
    }

    @Test(arguments: [[(90, 90, 90), (200, 200, 200)], [(0, 0, 0)], []] as [[(UInt8, UInt8, UInt8)]])
    func greyImagesGiveSoberColours(_ colors: [(UInt8, UInt8, UInt8)]) {
        let palette = VividPalette(rgba: Self.pixels(colors))
        #expect(palette == .fallback)
        #expect(palette.primary.saturation < 0.45 && palette.primary.brightness > 0.2)
    }

    @Test func incompleteDataIsHarmless() {
        #expect(VividPalette(rgba: [255, 0]) == .fallback)
    }
}

@Suite("Forme d'un logo")
struct LogoShapeTests {
    /// Logo de 20 × 10 : rectangle de couleur au milieu, vide autour.
    static func logo(_ color: (UInt8, UInt8, UInt8), x: Range<Int> = 4..<14, y: Range<Int> = 2..<7, alpha: UInt8 = 255) -> [UInt8] {
        (0..<10).flatMap { row in
            (0..<20).flatMap { column -> [UInt8] in
                guard x.contains(column), y.contains(row) else { return [0, 0, 0, 0] }
                return [color.0, color.1, color.2, alpha]
            }
        }
    }

    @Test func emptyMarginsAreMeasured() throws {
        let shape = try #require(LogoShape.analyse(rgba: Self.logo((255, 255, 255)), width: 20, height: 10))
        #expect(shape == LogoShape(x: 4, y: 2, width: 10, height: 5, isTooDark: false))
    }

    @Test func blackLogoIsTooDarkForANightBackground() throws {
        #expect(try #require(LogoShape.analyse(rgba: Self.logo((12, 12, 14)), width: 20, height: 10)).isTooDark)
        #expect(try #require(LogoShape.analyse(rgba: Self.logo((60, 60, 60)), width: 20, height: 10)).isTooDark == false)
        #expect(try #require(LogoShape.analyse(rgba: Self.logo((200, 20, 20)), width: 20, height: 10)).isTooDark == false)
    }

    @Test func semiTransparentPixelsAreReadWithoutTheirTransparency() throws {
        // Blanc à moitié transparent, tel que Core Graphics le range (couleurs prémultipliées).
        let shape = try #require(LogoShape.analyse(rgba: Self.logo((150, 150, 150), alpha: 150), width: 20, height: 10))
        #expect(!shape.isTooDark)
    }

    @Test func blackLogoWithColouredPartsKeepsItsColours() throws {
        var pixels = Self.logo((10, 10, 10))
        for column in 4..<6 { for row in 2..<7 { pixels.replaceSubrange((row * 20 + column) * 4..<(row * 20 + column) * 4 + 3, with: [230, 40, 40]) } }
        #expect(try #require(LogoShape.analyse(rgba: pixels, width: 20, height: 10)).isTooDark == false)
    }

    @Test func opaqueImageIsLeftAlone() throws {
        let shape = try #require(LogoShape.analyse(rgba: Self.logo((0, 0, 0), x: 0..<20, y: 0..<10), width: 20, height: 10))
        #expect(shape == LogoShape(x: 0, y: 0, width: 20, height: 10, isTooDark: false))
    }

    @Test func nothingToShow() {
        #expect(LogoShape.analyse(rgba: Self.logo((0, 0, 0), alpha: 0), width: 20, height: 10) == nil)
        #expect(LogoShape.analyse(rgba: [], width: 20, height: 10) == nil)
        #expect(LogoShape.analyse(rgba: [], width: 0, height: 0) == nil)
    }
}

@Suite("Ligne d'informations")
struct FactLineTests {
    @Test func durations() {
        #expect(FactLine.duration(166 * 60) == "2 h 46")
        #expect(FactLine.duration(125 * 60) == "2 h 05")
        #expect(FactLine.duration(120 * 60) == "2 h")
        #expect(FactLine.duration(52 * 60 + 40) == "52 min")
        #expect(FactLine.duration(20) == nil)
        #expect(FactLine.duration(nil) == nil)
        #expect(FactLine.duration(.infinity) == nil)
    }

    @Test func onlyWhatIsKnown() {
        let dune = MetaItem(id: "tt15239678", type: "movie", name: "Dune", releaseInfo: "2024", runtime: "166 min",
                            genres: ["Sci-Fi", "Adventure", "Drama"])
        #expect(FactLine.facts(dune, genres: 1) == ["2024", "Science-fiction", "2 h 46"])
        #expect(FactLine.facts(dune, genres: 2) == ["2024", "Science-fiction, aventure", "2 h 46"])
        #expect(FactLine.facts(MetaItem(id: "x", type: "movie", name: "Primetime"), genres: 2).isEmpty)
    }

    @Test func scores() {
        #expect(FactLine.score("7.4") == "7,4")
        #expect(FactLine.score(" 8 ") == "8,0")
        for raw in [nil, "", "0", "0.0", "N/A", "11", "-1", "nan"] { #expect(FactLine.score(raw) == nil, "\(raw ?? "nil")") }
    }

    @Test func remainingTime() {
        #expect(FactLine.remaining(position: 3100, runtime: 164 * 60) == "reste 1 h 52")
        #expect(FactLine.remaining(position: 3100, runtime: nil) == nil)
        #expect(FactLine.remaining(position: 9000, runtime: 9010) == nil)
        #expect(FactLine.remaining(position: 9000, runtime: 60) == nil)
    }
}
