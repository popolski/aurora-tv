import SwiftUI
import LanterneCore

/// Voile des écrans à grande image : la droite garde ses couleurs d'origine, la gauche et le bas
/// s'assombrissent pour le texte, et une lueur d'aurore monte du bas, aux couleurs de l'image.
struct AuroraVeil: View {
    var body: some View {
        ZStack {
            LinearGradient(stops: Self.stops([(0.94, 0), (0.86, 0.14), (0.66, 0.28), (0.36, 0.42), (0.12, 0.54), (0, 0.64)]),
                           startPoint: .leading, endPoint: .trailing)
            LinearGradient(stops: Self.stops([(0, 0.34), (0.14, 0.44), (0.45, 0.54), (0.78, 0.64), (0.95, 0.76), (1, 1)]),
                           startPoint: .top, endPoint: .bottom)
            AuroraGlow(first: UnitPoint(x: 0.12, y: 1.04), second: UnitPoint(x: 0.78, y: 1.08), size: CGSize(width: 1260, height: 590),
                       opacity: 0.42)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private static func stops(_ values: [(opacity: Double, location: Double)]) -> [Gradient.Stop] {
        values.map { .init(color: Theme.backgroundDeep.opacity($0.opacity), location: $0.location) }
    }
}

/// Deux halos elliptiques aux couleurs vives de l'image mise en avant.
struct AuroraGlow: View {
    @Environment(Ambient.self) private var ambient
    let first: UnitPoint
    let second: UnitPoint
    /// Étendue visible de chaque halo, autour de son centre.
    let size: CGSize
    let opacity: Double

    var body: some View {
        GeometryReader { geo in
            ZStack {
                halo(ambient.primary).position(x: geo.size.width * first.x, y: geo.size.height * first.y)
                halo(ambient.secondary).position(x: geo.size.width * second.x, y: geo.size.height * second.y)
            }
        }
        .allowsHitTesting(false)
    }

    private func halo(_ color: Color) -> some View {
        EllipticalGradient(stops: [.init(color: color.opacity(opacity), location: 0),
                                   .init(color: color.opacity(opacity * 0.45), location: 0.45),
                                   .init(color: color.opacity(0), location: 1)],
                           center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
            .frame(width: size.width, height: size.height)
    }
}

/// Fond commun des écrans sans grande image.
struct AmbientBackground: View {
    var body: some View {
        ZStack {
            Theme.backgroundDeep
            AuroraGlow(first: UnitPoint(x: 0.82, y: 0), second: UnitPoint(x: 0.05, y: 1.1), size: CGSize(width: 2100, height: 1300),
                       opacity: 0.6)
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// Fond d'écran commun (couleurs de la dernière image mise en avant).
    func screenBackground() -> some View {
        background(AmbientBackground())
    }

    /// Zone défilante qui s'efface en fondu en haut, et en bas si `bottom` est donné (sinon elle va
    /// jusqu'au bas de l'écran). `hidden` : hauteur entièrement masquée avant le fondu du haut.
    /// Le masque déborde sur les côtés : l'agrandissement et le halo d'une
    /// carte ne sont pas coupés au bord de la zone sûre.
    func edgeFade(top: CGFloat, bottom: CGFloat = 0, hidden: CGFloat = 0) -> some View {
        scrollClipDisabled()
            .mask(
                VStack(spacing: 0) {
                    Color.clear.frame(height: hidden)
                    // Transparent sur la première moitié : la légende de la rangée du dessus ne
                    // laisse pas un liseré de texte coupé sous le résumé.
                    LinearGradient(stops: [.init(color: .clear, location: 0.45), .init(color: .black, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: top)
                    Rectangle().fill(Color.black)
                    if bottom > 0 {
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: bottom)
                    }
                }
                .padding(.horizontal, -240)
                .padding(.bottom, bottom > 0 ? 0 : -200)
            )
    }
}
