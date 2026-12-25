import SwiftUI
import UIKit
import LanterneCore

extension UIImage {
    /// Pixels de l'image réduite à la taille demandée : quatre octets par pixel (couleurs
    /// prémultipliées), première ligne en haut.
    nonisolated func rgba(width: Int, height: Int) -> [UInt8]? {
        guard width > 0, height > 0, let cg = cgImage else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }

    /// Deux couleurs vives de l'image (64 × 36 pixels suffisent).
    nonisolated var vividPalette: VividPalette { rgba(width: 64, height: 36).map(VividPalette.init(rgba:)) ?? .fallback }
}

extension Color {
    init(_ hsb: HSB) { self.init(hue: hsb.hue, saturation: hsb.saturation, brightness: hsb.brightness) }
}

/// Image d'une carte et couleur de son halo. L'image est gardée hors de l'état SwiftUI : la
/// recevoir ne redessine pas la carte ; le halo n'est calculé qu'au premier focus.
@MainActor
@Observable
final class CardGlow {
    private(set) var color: Color?
    @ObservationIgnored private var image: UIImage?
    @ObservationIgnored private var isFocused = false

    func received(_ image: UIImage) {
        self.image = image
        color = nil
        update()
    }

    func focusChanged(_ focused: Bool) {
        isFocused = focused
        update()
    }

    private func update() {
        guard isFocused, color == nil, let image else { return }
        color = Color(image.vividPalette.primary)
    }
}
