import SwiftUI
import LanterneCore

/// Page à fond immersif (Films, Séries, Ma liste) : l'image du titre qui a le focus remplit
/// l'écran, son résumé au-dessus d'une grille qui s'efface en fondu.
struct ImmersivePage<Header: View, Content: View>: View {
    @Environment(AppModel.self) private var app
    /// Titre à mettre en avant : celui qui a le focus, sinon le premier de la liste.
    let candidate: MetaItem?
    let header: Header
    let content: Content
    /// Titre affiché en grand, mis à jour après une courte pause et une fois sa fiche complète
    /// chargée : un seul fondu, sans état intermédiaire.
    @State private var featured: MetaItem?
    @State private var details: [String: MetaItem] = [:]

    init(candidate: MetaItem?, @ViewBuilder header: () -> Header, @ViewBuilder content: () -> Content) {
        self.candidate = candidate
        self.header = header()
        self.content = content()
    }

    private var shown: MetaItem? { featured.map { details[$0.id] ?? $0 } }

    var body: some View {
        ZStack(alignment: .topLeading) {
            BillboardBackdrop(meta: shown)
            VStack(alignment: .leading, spacing: 0) {
                header
                    .padding(.horizontal, Theme.horizontalMargin)
                    .focusGroup()
                BillboardInfo(meta: shown, compact: true)
                    .frame(height: 262, alignment: .bottomLeading)
                    .padding(.horizontal, Theme.horizontalMargin)
                    .padding(.top, 20)
                ScrollView(.vertical) {
                    content
                        .padding(.top, 34)
                        .padding(.bottom, 120)
                }
                // Les rangées qui remontent s'effacent en fondu sous le résumé ; la grille va
                // jusqu'au bas de l'écran.
                .mask(
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.07),
                                           .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                )
                .ignoresSafeArea(edges: .bottom)
            }
            .padding(.top, 40)
        }
        .task(id: candidate?.id) {
            guard let meta = candidate else {
                // Liste en cours de chargement : l'image reste un instant ; liste vide : elle s'efface.
                try? await Task.sleep(nanoseconds: 800_000_000)
                if !Task.isCancelled { featured = nil }
                return
            }
            if featured != nil { try? await Task.sleep(nanoseconds: 300_000_000) }
            guard !Task.isCancelled else { return }
            let sheets = app.sheets
            if details[meta.id] == nil {
                let sheet = await sheets.sheet(for: meta, within: 3)
                guard !Task.isCancelled else { return }
                if let sheet { details[meta.id] = sheet }
            }
            featured = meta
            // Addons trop lents : l'aperçu est affiché, la fiche le remplace dès qu'elle arrive.
            if details[meta.id] == nil, let sheet = await sheets.sheet(for: meta, within: 20), !Task.isCancelled {
                details[meta.id] = sheet
            }
        }
    }
}

/// Sélecteur segmenté : un seul choix actif.
struct SegmentBar<Choice: Identifiable & Equatable>: View {
    let choices: [Choice]
    @Binding var selection: Choice
    let label: (Choice) -> String

    var body: some View {
        HStack(spacing: 6) {
            ForEach(choices) { choice in
                Button { selection = choice } label: { Text(label(choice)) }
                    .buttonStyle(SegmentButtonStyle(selected: choice == selection))
                    .accessibilityAddTraits(choice == selection ? .isSelected : [])
            }
        }
        .padding(8)
        .background(
            Capsule().fill(.ultraThinMaterial)
                .overlay(Capsule().fill(Theme.backgroundDeep.opacity(0.3)))
                .overlay(Capsule().strokeBorder(Theme.stroke, lineWidth: 1))
        )
    }
}

/// Élément du sélecteur : seul le focus est blanc plein ; le choix actif est cerclé, pour ne
/// jamais confondre les deux.
struct SegmentButtonStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        SegmentBody(configuration: configuration, selected: selected)
    }

    private struct SegmentBody: View {
        let configuration: ButtonStyleConfiguration
        let selected: Bool
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .font(.manrope(26, .heavy))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 34)
                .padding(.vertical, 18)
                .foregroundStyle(isFocused ? Theme.onFocus : (selected ? Theme.textPrimary : Theme.textSecondary))
                .background(Capsule().fill(isFocused ? Theme.focus : (selected ? Color.white.opacity(0.24) : Color.clear)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(selected && !isFocused ? 0.75 : 0), lineWidth: 2))
                .scaleEffect(isFocused ? 1.08 : 1)
                .shadow(color: .black.opacity(isFocused ? 0.4 : 0), radius: 18, y: 8)
                .animation(.spring(response: 0.28, dampingFraction: 0.8), value: isFocused)
        }
    }
}
