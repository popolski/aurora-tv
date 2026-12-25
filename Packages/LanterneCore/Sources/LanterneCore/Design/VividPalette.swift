import Foundation

/// Couleur en teinte, saturation, luminosité (0…1).
public struct HSB: Sendable, Equatable {
    public var hue, saturation, brightness: Double

    public init(hue: Double, saturation: Double, brightness: Double) {
        self.hue = hue; self.saturation = saturation; self.brightness = brightness
    }

    init(red: Double, green: Double, blue: Double) {
        let high = max(red, green, blue), delta = high - min(red, green, blue)
        var hue = 0.0
        if delta > 0 {
            switch high {
            case red: hue = ((green - blue) / delta).truncatingRemainder(dividingBy: 6)
            case green: hue = (blue - red) / delta + 2
            default: hue = (red - green) / delta + 4
            }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        self.init(hue: hue, saturation: high > 0 ? delta / high : 0, brightness: high)
    }

    /// Écart de teinte sur le cercle des couleurs (0…0,5).
    func hueGap(_ other: Double) -> Double {
        let gap = abs(hue - other)
        return min(gap, 1 - gap)
    }
}

/// Deux couleurs vives d'une image, pour éclairer l'écran. La moyenne des pixels donnait un brun
/// gris dès qu'une image mélange deux couleurs opposées : on garde ici les teintes les plus présentes.
public struct VividPalette: Sendable, Equatable {
    public let primary: HSB
    public let secondary: HSB

    /// Image en noir et blanc, ou illisible : nuit violacée discrète.
    public static let fallback = VividPalette(primary: HSB(hue: 0.80, saturation: 0.38, brightness: 0.42),
                                              secondary: HSB(hue: 0.69, saturation: 0.38, brightness: 0.36))

    init(primary: HSB, secondary: HSB) {
        self.primary = primary; self.secondary = secondary
    }

    /// `rgba` : quatre octets par pixel ; une image réduite (64 × 36) suffit.
    public init(rgba: [UInt8]) {
        struct Bin { var weight = 0.0, hue = 0.0, saturation = 0.0 }
        let count = 18
        var bins = [Bin](repeating: Bin(), count: count)
        for i in stride(from: 0, to: rgba.count - rgba.count % 4, by: 4) {
            let color = HSB(red: Double(rgba[i]) / 255, green: Double(rgba[i + 1]) / 255, blue: Double(rgba[i + 2]) / 255)
            // Gris et noirs : sans teinte utile.
            guard color.saturation >= 0.18, color.brightness >= 0.18 else { continue }
            let weight = color.saturation * color.saturation * color.brightness
            let bin = min(count - 1, Int(color.hue * Double(count)))
            bins[bin].weight += weight
            bins[bin].hue += color.hue * weight
            bins[bin].saturation += color.saturation * weight
        }
        var colors: [HSB] = []
        for bin in bins.filter({ $0.weight > 0 }).sorted(by: { $0.weight > $1.weight }) where colors.count < 2 {
            let hue = bin.hue / bin.weight
            guard colors.allSatisfy({ $0.hueGap(hue) > 0.07 }) else { continue }
            colors.append(HSB(hue: hue, saturation: min(0.85, bin.saturation / bin.weight * 1.15), brightness: 0.62))
        }
        guard let first = colors.first else { self = .fallback; return }
        self.init(primary: first, secondary: colors.count > 1 ? colors[1]
            : HSB(hue: (first.hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: first.saturation, brightness: 0.5))
    }
}
