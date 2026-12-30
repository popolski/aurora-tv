import SwiftUI
import LanterneCore

/// Page à fond immersif (Films, Séries, Ma liste) : l'image du titre qui a le focus remplit
/// l'écran, son résumé au-dessus d'une grille qui s'efface en fondu. Retour, plus bas que la
/// première rangée, remonte en haut de la liste avant de montrer les onglets.
struct ImmersivePage<Header: View, Content: View>: View {
    @Environment(AppModel.self) private var app
    /// Titre à mettre en avant : celui qui a le focus, sinon le premier de la liste.
    let candidate: MetaItem?
    /// Affiches de la grille, dans l'ordre.
    let ids: [String]
    let header: Header
    /// Chaque affiche se signale par `gridFocus`.
    let content: (FocusState<String?>.Binding) -> Content
    @FocusState private var focusedCard: String?
    @State private var scrolledDown = false
    @State private var climb: Task<Void, Never>?
    /// Titre affiché en grand, mis à jour après une courte pause et une fois sa fiche complète
    /// chargée : un seul fondu, sans état intermédiaire.
    @State private var featured: MetaItem?
    @State private var details: [String: MetaItem] = [:]

    init(candidate: MetaItem?, ids: [String], @ViewBuilder header: () -> Header,
         @ViewBuilder content: @escaping (FocusState<String?>.Binding) -> Content) {
        self.candidate = candidate
        self.ids = ids
        self.header = header()
        self.content = content
    }

    private static var topID: String { "immersive.top" }

    private var shown: MetaItem? { featured.map { details[$0.id] ?? $0 } }

    var body: some View {
        ScrollViewReader { proxy in
            let first = GridBackButton.target(ids: ids, focused: focusedCard, columns: Theme.Poster.gridColumns.count,
                                              scrolledDown: scrolledDown)
            // Sur toute la page : pendant un défilement rapide, le focus est sur l'index de tvOS.
            page.onBackCommand(perform: first.map { id in { returnToTop(id, proxy) } })
        }
    }

    private var page: some View {
        ZStack(alignment: .topLeading) {
            BillboardBackdrop(meta: shown)
            VStack(alignment: .leading, spacing: 0) {
                header
                    .padding(.horizontal, Theme.horizontalMargin)
                    .focusGroup()
                BillboardInfo(meta: shown, compact: true)
                    .frame(height: 266, alignment: .bottomLeading)
                    .padding(.horizontal, Theme.horizontalMargin)
                    .padding(.top, 18)
                ScrollView(.vertical) {
                    content($focusedCard)
                        .padding(.top, 40)
                        .padding(.bottom, 120)
                        .id(Self.topID)
                }
                .onScrolledDown { scrolledDown = $0 }
                // Les rangées qui remontent s'effacent en fondu sous le résumé ; la grille va
                // jusqu'au bas de l'écran.
                .edgeFade(top: 26, bottom: 56)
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
        .onDisappear { climb?.cancel() }
    }

    private func returnToTop(_ first: String, _ proxy: ScrollViewProxy) {
        climb?.cancel()
        climb = Task {
            await climbToTop(scroll: { proxy.scrollTo(Self.topID, anchor: .top) }, focus: { _ in focusedCard = first },
                             arrived: { focusedCard == first })
        }
    }
}

/// Bouton Retour : défilement jusqu'en haut, puis focus sur la première carte. Les listes sont
/// paresseuses : cette carte n'existe qu'une fois le défilement arrivé. Le focus lui est donc donné
/// ensuite, avec de nouveaux essais (numérotés) si tvOS l'a placé ailleurs.
func climbToTop(scroll: () -> Void, focus: (Int) -> Void, arrived: () -> Bool) async {
    for (attempt, delay) in [350, 250, 250].enumerated() {
        withAnimation(.easeInOut(duration: 0.3)) { scroll() }
        try? await Task.sleep(for: .milliseconds(delay))
        guard !Task.isCancelled else { return }
        focus(attempt)
        try? await Task.sleep(for: .milliseconds(80))
        if Task.isCancelled || arrived() { return }
    }
}

extension View {
    /// Signale qu'une page a quitté (ou retrouvé) le haut.
    func onScrolledDown(_ action: @escaping (Bool) -> Void) -> some View {
        onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 150 } action: { _, down in action(down) }
    }

    /// Affiche d'une grille : signale le focus à la page, qui peut aussi le lui donner.
    @ViewBuilder func gridFocus(_ focus: FocusState<String?>.Binding?, id: String) -> some View {
        if let focus { focused(focus, equals: id) } else { self }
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
                .compositingGroup()
                .scaleEffect(isFocused ? 1.08 : 1)
                .shadow(color: .black.opacity(isFocused ? 0.4 : 0), radius: 18, y: 8)
                .animation(.spring(response: 0.28, dampingFraction: 0.8), value: isFocused)
        }
    }
}
