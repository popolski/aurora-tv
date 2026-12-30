import SwiftUI
import LanterneCore

/// Ma liste : même fond immersif que Films et Séries, tri par ajout, note ou durée.
struct LibraryView: View {
    @Environment(AppModel.self) private var app
    @State private var section: LibrarySection = .continueWatching
    @AppStorage("library.sort") private var sort: LibrarySort = .recent
    @State private var details = LibraryDetailsModel()
    /// Titres affichés, déjà triés (le tri n'est pas refait à chaque mouvement du focus).
    @State private var items: [LibraryItem] = []
    @State private var focused: MetaItem?

    enum LibrarySection: String, CaseIterable, Identifiable {
        case continueWatching, movies, series, history
        var id: String { rawValue }
        var label: String {
            switch self {
            case .continueWatching: "En cours"
            case .movies: "Films"
            case .series: "Séries"
            case .history: "Historique"
            }
        }
        /// « En cours » et l'historique suivent la date de visionnage.
        var isSortable: Bool { self == .movies || self == .series }
    }

    private var unsorted: [LibraryItem] {
        switch section {
        case .continueWatching: app.continueWatching
        case .movies: app.libraryItems.filter { $0.type == ContentType.movie }
        case .series: app.libraryItems.filter { $0.type == ContentType.series }
        case .history: app.history
        }
    }

    var body: some View {
        ImmersivePage(candidate: focused ?? items.first?.previewMeta, ids: items.map(\.id)) {
            header
        } content: { card in
            Group {
                if items.isEmpty {
                    MessageView(systemImage: "books.vertical", title: emptyTitle, message: emptyMessage)
                } else {
                    LazyVGrid(columns: Theme.Poster.gridColumns, alignment: .leading, spacing: 60) {
                        ForEach(items) { item in
                            Group {
                                if section == .continueWatching {
                                    ContinueWatchingCard(item: item) { focused = $0 }
                                } else {
                                    LibraryPosterCard(item: item) { focused = $0 }
                                }
                            }
                            .gridFocus(card, id: item.id)
                        }
                    }
                }
            }
            .padding(.horizontal, Theme.horizontalMargin)
            .focusGroup()
        }
        .onAppear { refresh() }
        .onChange(of: section) { _, _ in focused = nil; refresh() }
        .onChange(of: sort) { _, _ in focused = nil; refresh() }
        .onChange(of: app.libraryRevision) { _, _ in refresh() }
        .onChange(of: details.isLoading) { _, loading in if !loading { refresh() } }
    }

    private func refresh() {
        let list = unsorted
        if section.isSortable, sort.needsDetails {
            details.load(list, app: app)
            // Premier tri : l'ordre d'ajout reste affiché tant que les fiches arrivent, pour que
            // rien ne bouge sous le focus. Un titre ajouté ensuite ne remet pas tout en cause.
            items = details.missing(in: list) > 3 ? list : sort.apply(to: list, details: details.known)
        } else {
            items = list
        }
        if let id = focused?.id, !items.contains(where: { $0.id == id }) { focused = nil }
    }

    private var header: some View {
        HStack(spacing: 22) {
            SegmentBar(choices: LibrarySection.allCases, selection: $section, label: { $0.label })
            if section.isSortable, !items.isEmpty { sortMenu }
            if app.libraryItems.contains(where: \.isInLibrary) {
                NavigationLink(value: Route.surprise) {
                    Label("Au hasard", systemImage: "dice")
                }
                .buttonStyle(PillButtonStyle())
                .accessibilityIdentifier("library.surprise")
            }
            Spacer(minLength: 0)
            statusLabel
        }
    }

    private var sortMenu: some View {
        Menu {
            ForEach(LibrarySort.allCases) { choice in
                Button { sort = choice } label: {
                    if choice == sort { Label(choice.label, systemImage: "checkmark") } else { Text(choice.label) }
                }
            }
        } label: {
            Label(sort.label, systemImage: "arrow.up.arrow.down")
        }
        .buttonStyle(PillButtonStyle())
        .accessibilityIdentifier("library.sort")
    }

    /// Tri en préparation, sinon état de la synchronisation.
    @ViewBuilder private var statusLabel: some View {
        if details.isLoading, section.isSortable, sort.needsDetails {
            HStack(spacing: 12) {
                ProgressView()
                Text("Tri… \(details.done) sur \(details.total)").font(.meta).foregroundStyle(Theme.textSecondary)
            }
        } else {
            syncLabel
        }
    }

    @ViewBuilder private var syncLabel: some View {
        switch app.syncState {
        case .syncing:
            Label("Synchronisation…", systemImage: "arrow.triangle.2.circlepath").font(.meta).foregroundStyle(Theme.textTertiary)
        case .succeeded(let date):
            Text("Synchronisé \(date.formatted(date: .omitted, time: .shortened))").font(.meta).foregroundStyle(Theme.textTertiary)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.icloud").font(.meta).foregroundStyle(Theme.danger).lineLimit(1)
        case .idle:
            Text(app.session == nil ? "Non connecté" : "").font(.meta).foregroundStyle(Theme.textTertiary)
        }
    }

    private var emptyTitle: String {
        switch section {
        case .continueWatching: "Rien en cours"
        case .movies: "Aucun film"
        case .series: "Aucune série"
        case .history: "Historique vide"
        }
    }

    private var emptyMessage: String {
        switch section {
        case .continueWatching, .history: "Les contenus que vous regardez apparaîtront ici."
        case .movies, .series: "Ajoutez des titres depuis leur fiche, ou par un appui long sur une affiche."
        }
    }
}
