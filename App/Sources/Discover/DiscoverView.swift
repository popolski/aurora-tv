import SwiftUI
import LanterneCore

/// Les façons d'explorer Films et Séries : catalogues Cinemeta, et « Ajoutés dernièrement »
/// (liste M3U lue par le service du NAS, réduite à ce que les addons proposent vraiment).
enum DiscoverKind: String, CaseIterable, Identifiable {
    case popular = "top", new = "year", featured = "imdbRating"
    case recent = "aurora.recent"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .popular: "Populaires"
        case .new: "Nouveautés"
        case .featured: "À la une"
        case .recent: "Ajoutés dernièrement"
        }
    }
}

/// Exploration d'un type (Films ou Séries) : Populaires (filtre par genre),
/// Nouveautés (filtre par année), À la une, Ajoutés dernièrement. Fond immersif : l'image
/// du titre qui a le focus remplit l'écran, son résumé au-dessus d'une grille de 6 colonnes.
/// Les autres catalogues (Trakt, etc.) restent sur l'accueil.
struct DiscoverView: View {
    @Environment(AppModel.self) private var app
    /// Type affiché par l'onglet (Films, Séries).
    var fixedType: String?
    @State private var kind: DiscoverKind = .popular
    /// Genre (Populaires) ou année (Nouveautés) ; `nil` = tous / valeur par défaut.
    @State private var filter: String?
    @State private var row: CatalogRowModel?
    /// Affiche qui a le focus.
    @State private var focused: MetaItem?
    /// « Ajoutés dernièrement » : `nil` tant que le NAS n'a pas répondu qu'il a une liste.
    @State private var recent: [DiscoveryItem]?
    @State private var recentTitles = AvailableTitlesModel()

    private var type: String { fixedType ?? ContentType.movie }

    /// Catalogue d'un des trois choix : Cinemeta d'abord, sinon tout addon qui expose le même identifiant.
    private func catalog(for kind: DiscoverKind) -> CatalogRef? {
        let refs = app.addons.flatMap { addon in
            addon.manifest.catalogs
                .filter { $0.type == type && $0.id == kind.rawValue }
                .map { CatalogRef(addon: addon, catalog: $0) }
        }
        return refs.first { $0.addon.manifest.id == "com.linvo.cinemeta" } ?? refs.first
    }

    private var kinds: [DiscoverKind] {
        DiscoverKind.allCases.filter {
            switch $0 {
            case .recent: recent != nil
            default: catalog(for: $0) != nil
            }
        }
    }
    private var current: CatalogRef? { catalog(for: kind) }

    /// Options du menu déroulant : genres (Populaires) ou années, de la plus récente (Nouveautés).
    private var filterOptions: [String] {
        guard kind == .popular || kind == .new, let options = current?.catalog.genreOptions else { return [] }
        if kind == .new, options.allSatisfy({ Int($0) != nil }) {
            return options.sorted { (Int($0) ?? 0) > (Int($1) ?? 0) }
        }
        return options
    }

    private var filterRequired: Bool {
        current?.catalog.requiredExtras.contains { $0.name == ExtraName.genre } ?? false
    }

    /// Valeur envoyée à l'addon : choix de l'utilisateur, ou première option si le filtre est obligatoire.
    private var effectiveFilter: String? {
        if let filter { return filter }
        return filterRequired ? filterOptions.first : nil
    }

    /// Titre à mettre en avant : celui qui a le focus, sinon le premier de la liste.
    private var candidate: MetaItem? {
        if let focused { return focused }
        if kind == .recent { return app.visibleTitles(recentTitles.titles).first }
        return row.flatMap { app.visibleTitles($0.items).first }
    }

    var body: some View {
        ImmersivePage(candidate: candidate) {
            header
        } content: {
            if kind == .recent {
                recentGrid
            } else if let row {
                CatalogGrid(row: row, columnCount: 6) { meta in focused = meta }
            } else if app.isBootstrapped {
                MessageView(systemImage: "square.grid.2x2", title: "Aucun catalogue à explorer",
                            message: "Le catalogue Cinemeta n'est pas disponible. Vérifiez vos addons dans Réglages.")
            }
        }
        .onAppear {
            if !kinds.contains(kind), let first = kinds.first { kind = first }
            rebuild()
        }
        .task(id: app.settings.trailers.server) {
            guard let server = app.settings.trailers.server else { recent = nil; return }
            let answer = await app.discovery.recent(server: server, type: type)
            guard !Task.isCancelled else { return }
            switch answer {
            case .items(let items): recent = items
            case .notConfigured: recent = nil
            case .unreachable: break // la liste déjà affichée reste
            }
            if kind == .recent, recent == nil { kind = .popular }
            checkRecent()
        }
        .onChange(of: kind) { _, _ in filter = nil; focused = nil; rebuild(); checkRecent() }
        .onChange(of: filter) { _, _ in focused = nil; row?.reload(genre: effectiveFilter) }
        .onChange(of: app.addons) { _, _ in rebuild(); checkRecent() }
        .onChange(of: app.isBootstrapped) { _, _ in checkRecent() }
    }

    /// Vérifie les titres auprès des addons, seulement quand la catégorie est affichée.
    private func checkRecent() {
        guard kind == .recent, let recent, app.isBootstrapped else { return }
        recentTitles.start(recent.map(\.meta), app: app)
    }

    private func rebuild() {
        guard let ref = current else { row = nil; return }
        if row?.ref == ref { return }
        let model = CatalogRowModel(ref: ref, aggregator: app.aggregator, genre: effectiveFilter)
        row = model
        model.loadIfNeeded()
    }

    // MARK: En-tête : titre, sélecteur à trois choix, menu déroulant

    private var header: some View {
        // Titre et choix sur une seule ligne : la place va à l'image et à la grille.
        HStack(spacing: 34) {
            Text(ContentTypeLabel.label(for: type))
                .font(.screenTitle)
                .shadow(color: .black.opacity(0.35), radius: 10)
            if kinds.count > 1 { SegmentBar(choices: kinds, selection: $kind, label: { $0.label }) }
            if !filterOptions.isEmpty { filterMenu }
            Spacer(minLength: 0)
        }
    }

    /// « Ajoutés dernièrement » : titres de la liste M3U que les addons proposent, dans l'ordre
    /// de la liste, affichés à mesure que les addons répondent.
    @ViewBuilder private var recentGrid: some View {
        let titles = app.visibleTitles(recentTitles.titles)
        VStack(alignment: .leading, spacing: 40) {
            if !titles.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(Theme.Poster.width), spacing: 48), count: 6),
                          alignment: .leading, spacing: 60) {
                    ForEach(titles) { meta in
                        MetaPosterLink(meta: meta, onFocus: { focused = $0 })
                            .onAppear {
                                if titles.suffix(12).contains(where: { $0.id == meta.id }) { recentTitles.loadMore(app: app) }
                            }
                    }
                }
            }
            if recentTitles.isChecking {
                HStack(spacing: 16) {
                    ProgressView()
                    Text("Vérification auprès de vos addons… \(recentTitles.checked) sur \(recentTitles.total)")
                        .font(.meta).foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity)
            } else if titles.isEmpty {
                if recentTitles.total == 0 {
                    MessageView(systemImage: "tray", title: "Aucun ajout à afficher",
                                message: "Le NAS n'a pas encore lu votre liste (quelques minutes après son démarrage), ou n'y a pas trouvé d'ajouts récents.")
                } else if recentTitles.unanswered > 0 {
                    MessageView(systemImage: "wifi.exclamationmark", title: "Vos addons ne répondent pas",
                                message: "Impossible de vérifier ce qui est disponible.", actionTitle: "Réessayer") {
                        recentTitles.retry(app: app)
                    }
                } else {
                    MessageView(systemImage: "tray", title: "Rien de disponible pour l'instant",
                                message: "Aucun des \(recentTitles.total) derniers ajouts n'est proposé par vos addons.")
                }
            }
        }
        .padding(.horizontal, Theme.horizontalMargin)
        .focusGroup()
    }

    private var filterMenu: some View {
        let isYear = kind == .new
        let items: [(String, String)] = (filterRequired ? [] : [("", isYear ? "Toutes" : "Tous")])
            + filterOptions.map { ($0, isYear ? $0 : Localize.genre($0)) }
        let selected = effectiveFilter ?? ""
        let selectedLabel = items.first { $0.0 == selected }?.1 ?? (isYear ? "Toutes" : "Tous")
        return Menu {
            ForEach(items, id: \.0) { item in
                Button {
                    filter = item.0.isEmpty ? nil : item.0
                } label: {
                    if item.0 == selected {
                        Label(item.1, systemImage: "checkmark")
                    } else {
                        Text(item.1)
                    }
                }
            }
        } label: {
            HStack(spacing: 14) {
                Text("\(isYear ? "Année" : "Genre") : \(selectedLabel)")
                Image(systemName: "chevron.down").font(.system(size: 20, weight: .bold))
            }
        }
        .buttonStyle(PillButtonStyle())
        .accessibilityIdentifier("discover.filter")
    }
}

/// Grille paginée d'un catalogue.
struct CatalogGrid: View {
    @Environment(AppModel.self) private var model
    let row: CatalogRowModel
    var columnCount = 6
    var leading: CGFloat = Theme.horizontalMargin
    var trailing: CGFloat = Theme.horizontalMargin
    var onFocus: ((MetaItem) -> Void)?
    private var columns: [GridItem] { Array(repeating: GridItem(.fixed(Theme.Poster.width), spacing: 48), count: columnCount) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let error = row.error, row.items.isEmpty {
                MessageView(systemImage: "wifi.exclamationmark", title: "Catalogue indisponible", message: error,
                            actionTitle: "Réessayer") { row.reload(genre: row.genre) }
            } else if row.items.isEmpty && row.isLoading {
                LazyVGrid(columns: columns, spacing: 60) {
                    ForEach(0..<12, id: \.self) { _ in ShimmerBlock().frame(width: Theme.Poster.width, height: Theme.Poster.height) }
                }
            } else if row.items.isEmpty {
                MessageView(systemImage: "tray", title: "Catalogue vide")
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 60) {
                    ForEach(model.visibleTitles(row.items)) { meta in
                        MetaPosterLink(meta: meta, onFocus: onFocus)
                            .onAppear {
                                if let index = row.items.firstIndex(where: { $0.id == meta.id }), index >= row.items.count - 12 {
                                    row.loadNextPage()
                                }
                            }
                    }
                }
                if row.isLoading { ProgressView().frame(maxWidth: .infinity) }
            }
        }
        .padding(.leading, leading)
        .padding(.trailing, trailing)
        .focusGroup()
    }
}

/// Grille plein écran d'un catalogue (depuis « voir tout »).
struct CatalogGridView: View {
    @Environment(AppModel.self) private var app
    let ref: CatalogRef
    @State private var row: CatalogRowModel?

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 30) {
                Text(ref.title).font(.screenTitle).padding(.horizontal, Theme.horizontalMargin)
                if let row { CatalogGrid(row: row) }
            }
            .padding(.vertical, 40)
        }
        .onAppear {
            if row == nil {
                let model = CatalogRowModel(ref: ref, aggregator: app.aggregator)
                row = model
                model.loadIfNeeded()
            }
        }
    }
}
