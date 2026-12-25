import Foundation

/// Partie visible d'un logo transparent : ses marges vides le faisaient paraître petit et décalé,
/// et un logo noir disparaissait sur le fond sombre.
public struct LogoShape: Sendable, Equatable {
    /// Rectangle visible, en pixels, origine en haut à gauche.
    public let x, y, width, height: Int
    /// Presque tout noir : à dessiner en blanc.
    public let isTooDark: Bool

    init(x: Int, y: Int, width: Int, height: Int, isTooDark: Bool) {
        self.x = x; self.y = y; self.width = width; self.height = height; self.isTooDark = isTooDark
    }

    /// `rgba` : couleurs prémultipliées par la transparence (format de Core Graphics).
    /// `nil` : image vide ou données incomplètes.
    public static func analyse(rgba: [UInt8], width: Int, height: Int) -> LogoShape? {
        guard width > 0, height > 0, rgba.count >= width * height * 4 else { return nil }
        var minX = width, maxX = -1, minY = height, maxY = -1
        var visible = 0, dark = 0
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                let alpha = Int(rgba[i + 3])
                guard alpha > 20 else { continue }
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
                visible += 1
                if Int(max(rgba[i], rgba[i + 1], rgba[i + 2])) * 255 < 51 * alpha { dark += 1 }
            }
        }
        guard visible > 0 else { return nil }
        // Image pleine (sans transparence) : la blanchir donnerait un rectangle blanc.
        let opaque = Double(visible) >= Double(width * height) * 0.98
        return LogoShape(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1,
                         isTooDark: !opaque && Double(dark) >= Double(visible) * 0.92)
    }
}
