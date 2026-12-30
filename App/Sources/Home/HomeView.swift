import SwiftUI
import LanterneCore

@MainActor
@Observable
final class HomeModel {
    private(set) var rows: [CatalogRowModel] = []
    /// Fiches complètes des éléments de bibliothèque (qui n'ont que nom + affiche).
    private(set) var enriched: [String: MetaItem] = [:]
    @ObservationIgnored private var cache: [String: CatalogRowModel] = [:]
    @ObservationIgnored private var pending: Set<String> = []
    @ObservationIgnored private var prefetchTask: Task<Void, Never>?

    private static func isRich(_ meta: MetaItem) -> Bool { meta.background != nil && meta.description != nil }

    /// Précharge les fiches complètes (4 en parallèle) pour que le bandeau n'ait
    /// jamais à afficher un état intermédiaire.
    func prefetch(_ items: [MetaItem], sheets: SheetLoader) {
        let todo = items.filter { !Self.isRich($0) && enriched[$0.id] == nil && !pending.contains($0.id) }
        guard !todo.isEmpty else { return }
        todo.forEach { pending.insert($0.id) }
        prefetchTask = Task { [weak self] in
            for start in stride(from: 0, to: todo.count, by: 4) {
                let batch = Array(todo[start..<min(start + 4, todo.count)])
                let results = await withTaskGroup(of: (String, MetaItem?).self) { group in
                    for meta in batch {
                        group.addTask { (meta.id, await sheets.sheet(for: meta, within: 8)) }
                    }
                    var out: [(String, MetaItem?)] = []
                    for await r in group { out.append(r) }
                    return out
                }
                guard let self, !Task.isCancelled else { return }
                for (id, meta) in results {
                    self.pending.remove(id)
                    if let meta { self.enriched[id] = meta }
                }
            }
        }
    }

    @ObservationIgnored private var trailerChecked: Set<String> = []

    /// Fiche avec ses bandes-annonces (les catalogues ne les donnent pas toujours).
    func withTrailer(_ meta: MetaItem, aggregator: AddonAggregator, addons: [AddonDescriptor]) async -> MetaItem {
        if TrailerLink.firstValidID(in: meta) != nil { return meta }
        if let rich = enriched[meta.id], TrailerLink.firstValidID(in: rich) != nil { return rich }
        guard !trailerChecked.contains(meta.id) else { return meta }
        trailerChecked.insert(meta.id)
        let detail = try? await withDeadline(seconds: 6) {
            try await aggregator.meta(type: meta.type, id: meta.id, addons: addons)
        }
        guard let detail = detail.flatMap({ $0 }) else { return meta }
        let merged = (enriched[meta.id] ?? meta).merged(withDetail: detail)
        enriched[meta.id] = merged
        return merged
    }

    /// Version complète d'un contenu ; l'aperçu tel quel si les addons sont trop lents.
    func resolve(_ meta: MetaItem, sheets: SheetLoader, within seconds: TimeInterval = 3) async -> MetaItem {
        if Self.isRich(meta) { return meta }
        if let rich = enriched[meta.id] { return rich }
        guard let sheet = await sheets.sheet(for: meta, within: seconds) else { return meta }
        enriched[meta.id] = sheet
        return sheet
    }

    /// Reste-t-il une fiche à attendre après `resolve` ?
    func isWaiting(for meta: MetaItem) -> Bool { !Self.isRich(meta) && enriched[meta.id] == nil }

    /// Reconstruit les rangées quand les addons ou les réglages changent,
    /// en réutilisant les rangées déjà chargées.
    func configure(addons: [AddonDescriptor], settings: AppSettings, aggregator: AddonAggregator) {
        var refs = aggregator.browsableCatalogs(addons)
            .filter { !settings.hiddenHomeCatalogs.contains($0.id) }
        if !settings.homeCatalogOrder.isEmpty {
            let order = Dictionary(settings.homeCatalogOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            refs = refs.enumerated().sorted { a, b in
                (order[a.element.id] ?? 10_000 + a.offset) < (order[b.element.id] ?? 10_000 + b.offset)
            }.map(\.element)
        }
        let newRows = refs.map { ref in
            if let existing = cache[ref.id], existing.ref == ref { return existing }
            let row = CatalogRowModel(ref: ref, aggregator: aggregator)
            cache[ref.id] = row
            return row
        }
        if newRows.map(\.id) != rows.map(\.id) { rows = newRows }
    }

    /// Élément mis en avant : premier contenu avec image de fond.
    var hero: MetaItem? {
        for row in rows {
            if let m = row.items.first(where: { $0.background != nil }) { return m }
        }
        return rows.first?.items.first
    }
}

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var home = HomeModel()
    /// Contenu affiché dans le bandeau (celui qui a le focus, après un court délai).
    @State private var featured: MetaItem?
    @State private var candidate: MetaItem?
    @State private var trailerURL: URL?
    @State private var trailerPlaying = false
    /// Titre dont la bande-annonce vient de se terminer d'elle-même (pas interrompue).
    @State private var trailerEndedFor: String?
    /// Carte qui a le focus, et la dernière, pour la retrouver en revenant sur l'onglet.
    @FocusState private var focusedCard: HomeCard?
    @State private var lastFocusedCard: HomeCard?
    /// Dernière carte choisie dans chaque rangée.
    @State private var lastInRow: [String: HomeCard] = [:]
    @State private var scrolledDown = false
    @State private var climb: Task<Void, Never>?
    @State private var appearedAt = Date()
    /// « Parce que vous avez regardé… » (TMDB via le NAS).
    @State private var because: [DiscoveryItem] = []
    /// « Ajoutés dernièrement » : titres de la playlist que les addons proposent. Petits lots :
    /// chaque titre demande une réponse à tous les addons, dès l'ouverture de l'app.
    @State private var recentMovies = AvailableTitlesModel(step: 10, parallel: 3)
    @State private var recentSeries = AvailableTitlesModel(step: 10, parallel: 3)

    private var shown: MetaItem? { (featured ?? home.hero).map { home.enriched[$0.id] ?? $0 } }

    var body: some View {
        ScrollViewReader { proxy in
            // Retour, plus bas que la première rangée : y remonter avant de montrer les onglets.
            page(proxy).onBackCommand(perform: cardToReturnTo.map { first in { returnToTop(first, proxy) } })
        }
    }

    /// La zone des rangées monte d'autant sous le bandeau, masquée : la rangée du dessus reste
    /// chargée. Sinon tvOS la remplace par un emplacement vide, et une remontée rapide y perdait
    /// la sélection (journal du simulateur, 30/12/2026).
    private static let keptAbove: CGFloat = Platform.isTV ? 240 : 0

    private func page(_ proxy: ScrollViewProxy) -> some View {
        ZStack(alignment: .topLeading) {
            BillboardBackdrop(meta: shown, trailerURL: trailerURL, onTrailerPlaying: { playing in
                // Fin naturelle : la vidéo s'arrête alors que son adresse est toujours en place
                // (un changement de titre, lui, retire d'abord l'adresse).
                if trailerPlaying, !playing, trailerURL != nil { trailerEndedFor = shown?.id }
                trailerPlaying = playing
            })
            VStack(alignment: .leading, spacing: 0) {
                BillboardInfo(meta: shown, dimmed: trailerPlaying)
                    // Une affiche entière (342 points) tient sous le bandeau.
                    .frame(height: 430, alignment: .bottomLeading)
                    .overlay(alignment: .bottomTrailing) {
                        let pool = rotationPool
                        if model.settings.homeBillboardRotation, pool.count > 1,
                           let index = pool.firstIndex(where: { $0.id == shown?.id }) {
                            RotationDots(count: pool.count, index: index)
                                .padding(.bottom, 12)
                        }
                    }
                    .padding(.horizontal, Theme.horizontalMargin)
                    .padding(.bottom, 18)
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        rows
                    }
                    // Chaque rangée s'aligne en haut de la zone : position constante, pas de saut.
                    .scrollTargetLayout()
                    .padding(.bottom, 60)
                }
                .scrollTargetBehavior(.viewAligned)
                .contentMargins(.top, Self.keptAbove, for: .scrollContent)
                .onScrolledDown { scrolledDown = $0 }
                // En revenant sur l'onglet : le focus reprend sur la dernière carte choisie.
                .defaultFocus($focusedCard, lastFocusedCard)
                // Les rangées qui remontent disparaissent en fondu au lieu de passer sous le
                // résumé du bandeau (constaté sur l'appareil, build 10).
                .edgeFade(top: 24, hidden: Self.keptAbove)
                .ignoresSafeArea(edges: .bottom)
                .padding(.top, -Self.keptAbove)
                // La rangée qui prend le focus vient en haut. L'alignement automatique ne suffit
                // pas : une rangée d'affiches, plus haute, restait sous l'écran avec le focus
                // dessus (captures du 25/12/2026). Second appel : le défilement propre au focus,
                // lancé au même moment, peut annuler le premier.
                .task(id: focusedCard?.row) {
                    guard Platform.isTV, let row = focusedCard?.row else { return }
                    for delay in [0, 450] {
                        try? await Task.sleep(for: .milliseconds(delay))
                        guard !Task.isCancelled else { return }
                        withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(row, anchor: .top) }
                    }
                }
            }
        }
        .onAppear { appearedAt = Date(); configure(); prefetch() }
        .onChange(of: focusedCard) { _, card in
            guard let card else { return }
            lastFocusedCard = card
            lastInRow[card.row] = card
        }
        .onChange(of: model.addons) { _, _ in configure(); prefetch() }
        .onChange(of: model.settings) { _, _ in configure() }
        .onChange(of: model.libraryRevision) { _, _ in prefetch() }
        // Le bandeau suit le focus après une courte pause, et ne change qu'une fois la
        // fiche complète disponible : un seul fondu, jamais d'état intermédiaire.
        .task(id: candidate?.id) {
            guard let candidate else { return }
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            let full = await home.resolve(candidate, sheets: model.sheets)
            guard !Task.isCancelled else { return }
            featured = full
            // Addons trop lents : l'aperçu est affiché, la fiche le remplace dès qu'elle arrive.
            if home.isWaiting(for: candidate) { _ = await home.resolve(candidate, sheets: model.sheets, within: 20) }
        }
        // Bande-annonce du titre mis en avant, après quelques secondes d'arrêt dessus.
        .task(id: trailerKey) {
            trailerURL = nil
            guard trailerKey != nil, let meta = shown else { return }
            try? await Task.sleep(nanoseconds: UInt64(max(1, model.settings.trailers.delay) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            let full = await home.withTrailer(meta, aggregator: model.aggregator, addons: model.addons)
            guard !Task.isCancelled else { return }
            // Bandeau qui défile : extrait de 30 s ; sinon bande-annonce entière.
            trailerURL = model.settings.homeBillboardRotation
                ? TrailerService.previewURL(for: full, settings: model.settings)
                : TrailerService.url(for: full, settings: model.settings)
        }
        // Au repos, le bandeau passe au titre suivant (fin de l'extrait, ou 15 s sans vidéo).
        // Tout mouvement de l'utilisateur change `candidate` et relance l'attente.
        .task(id: rotationKey) {
            guard model.settings.homeBillboardRotation, model.playback == nil, !trailerPlaying, shown != nil else { return }
            let wait: Double
            if let ended = trailerEndedFor, ended == shown?.id {
                wait = 2
            } else if trailerURL != nil {
                wait = 30   // bande-annonce en préparation sur le NAS : on lui laisse le temps
            } else {
                wait = 15
            }
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled, !trailerPlaying else { return }
            await advanceBillboard()
        }
        .task(id: trailerPrefetchKey) { prefetchTrailers() }
        .task(id: "\(becauseSeed?.id ?? "")|\(model.settings.trailers.serverURL)") { await loadBecause() }
        .task(id: "\(model.isBootstrapped)|\(model.settings.trailers.serverURL)|\(model.installedAddons.count)") { await loadRecent() }
        .onDisappear { trailerURL = nil; climb?.cancel() }
    }

    /// Première carte de la page (même ordre que `rows`).
    private var firstCard: HomeCard? {
        if let item = model.continueWatching.first { return HomeCard(row: "cw", item: item.id) }
        if let entry = thisWeek.first { return HomeCard(row: "week", item: entry.id) }
        if let item = model.libraryItems.first { return HomeCard(row: "list", item: item.id) }
        for (list, key) in [(recentMovies, "recent-films"), (recentSeries, "recent-series")] {
            if let meta = model.visibleTitles(list.titles).first { return HomeCard(row: key, item: meta.id) }
        }
        if let item = becauseItems.first { return HomeCard(row: "because", item: item.id) }
        for row in home.rows {
            if let meta = model.visibleTitles(row.items).first { return HomeCard(row: row.id, item: meta.id) }
        }
        return nil
    }

    /// Carte à rejoindre avec Retour ; `nil` sur la première rangée : tvOS montre les onglets.
    /// Pendant un défilement rapide, aucune carte n'a le focus (index de tvOS).
    private var cardToReturnTo: HomeCard? {
        guard let firstCard, focusedCard.map({ $0.row != firstCard.row }) ?? scrolledDown else { return nil }
        return firstCard
    }

    private func returnToTop(_ first: HomeCard, _ proxy: ScrollViewProxy) {
        climb?.cancel()
        climb = Task {
            await climbToTop(scroll: { proxy.scrollTo(first.row, anchor: .top) }, focus: { attempt in
                // Rangée restée défilée vers la droite : sa première carte n'existe pas, la dernière
                // choisie oui.
                focusedCard = attempt == 1 ? lastInRow[first.row] ?? first : first
            }, arrived: { focusedCard?.row == first.row })
        }
    }

    @ViewBuilder private var rows: some View {
        if home.rows.isEmpty && model.continueWatching.isEmpty && model.isBootstrapped {
            MessageView(systemImage: "puzzlepiece.extension",
                        title: "Aucun catalogue",
                        message: model.installedAddons.isEmpty
                            ? "Aucun addon n'est disponible. Vérifiez la connexion réseau ou ajoutez des addons dans Réglages."
                            : "Vos addons ne proposent pas de catalogue affichable sur l'accueil.")
        }
        if !model.continueWatching.isEmpty {
            ShelfRow(title: "Continuer à regarder", items: model.continueWatching) { item in
                ContinueWatchingBackdrop(item: item, meta: home.enriched[item.id]) { focusChanged(item.previewMeta) }
                    .focused($focusedCard, equals: HomeCard(row: "cw", item: item.id))
            }
            .homeRow("cw")
        }
        if !thisWeek.isEmpty {
            ShelfRow(title: "Cette semaine", subtitle: "Épisodes de vos séries", items: thisWeek) { entry in
                BackdropCard(title: entry.series.name, imageURL: entry.video.thumbnail ?? entry.series.background,
                             fallbackURL: entry.series.poster, logoURL: entry.series.displayLogo,
                             nonLatinOrigin: entry.series.nonLatinOrigin,
                             subtitle: [entry.video.episodeCode, EpisodeCalendar.dayLabel(for: entry.released).capitalizedFirst]
                                .compactMap { $0 }.joined(separator: " · "),
                             stacksSubtitle: true,
                             badge: entry.released > Date() ? nil : "Disponible",
                             route: .meta(entry.series), onFocus: { focusChanged(entry.series) })
                    .focused($focusedCard, equals: HomeCard(row: "week", item: entry.id))
            }
            .homeRow("week")
        }
        if !model.libraryItems.isEmpty {
            ShelfRow(title: "Ma liste", items: Array(model.libraryItems.prefix(30))) { item in
                let rich = home.enriched[item.id]
                BackdropCard(title: rich?.name ?? item.name, imageURL: rich?.background, fallbackURL: item.poster, logoURL: rich?.displayLogo,
                             nonLatinOrigin: rich?.nonLatinOrigin ?? false, inCinema: rich?.isInCinema ?? false,
                             badge: rich.map { EpisodeCalendar.hasNewEpisode(series: $0, item: item) } == true ? "Nouvel épisode" : nil,
                             route: .meta(rich ?? item.previewMeta), onFocus: { focusChanged(item.previewMeta) })
                    .focused($focusedCard, equals: HomeCard(row: "list", item: item.id))
            }
            .homeRow("list")
        }
        recentRow("Films ajoutés dernièrement", recentMovies, key: "recent-films")
        recentRow("Séries ajoutées dernièrement", recentSeries, key: "recent-series")
        if let seed = becauseSeed, !becauseItems.isEmpty {
            ShelfRow(title: "Parce que vous avez regardé \(seed.name)", items: becauseItems, cardSize: Theme.Poster.rowSize) { item in
                RowPoster(meta: item.meta) { focusChanged(item.meta) }
                    .focused($focusedCard, equals: HomeCard(row: "because", item: item.id))
            }
            .homeRow("because")
        }
        ForEach(home.rows) { row in
            CatalogShelf(row: row, focus: $focusedCard) { meta in focusChanged(meta) }
                .homeRow(row.id)
        }
    }

    @ViewBuilder private func recentRow(_ title: String, _ list: AvailableTitlesModel, key: String) -> some View {
        let titles = model.visibleTitles(list.titles)
        if !titles.isEmpty {
            ShelfRow(title: title, items: titles, cardSize: Theme.Poster.rowSize,
                     onReachEnd: { list.loadMore(app: model) }) { meta in
                RowPoster(meta: meta) { focusChanged(meta) }
                    .focused($focusedCard, equals: HomeCard(row: key, item: meta.id))
            }
            .homeRow(key)
        }
    }

    private func loadRecent() async {
        guard model.isBootstrapped, !model.isUITest, let server = model.settings.trailers.server else { return }
        for (type, list) in [(ContentType.movie, recentMovies), (ContentType.series, recentSeries)] {
            if case .items(let items) = await model.discovery.recent(server: server, type: type), !Task.isCancelled {
                list.start(items.map(\.meta), app: model)
            }
        }
    }

    /// Dernier titre regardé (en cours, sinon historique) qui sert de point de départ.
    private var becauseSeed: LibraryItem? {
        (model.continueWatching + model.history).first {
            FilmographyClient.isIMDbID($0.id) && ($0.type == ContentType.movie || $0.type == ContentType.series)
        }
    }

    /// Sans les films déjà vus ni les titres en cours.
    private var becauseItems: [DiscoveryItem] {
        let inProgress = Set(model.continueWatching.map(\.id))
        return because.filter { !model.watchedMovieIDs.contains($0.imdbID) && !inProgress.contains($0.imdbID) }
    }

    private func loadBecause() async {
        guard let seed = becauseSeed, let server = model.settings.trailers.server, !model.isUITest || model.isDemo else {
            because = []
            return
        }
        because = await model.discovery.recommendations(server: server, id: seed.id, type: seed.type)
    }

    private func configure() {
        home.configure(addons: model.addons, settings: model.settings, aggregator: model.aggregator)
    }

    /// Focus sur une carte : le bandeau la suit. Le placement automatique du focus à
    /// l'arrivée sur l'onglet (tvOS) n'est pas un choix de l'utilisateur : ignoré, le
    /// bandeau garde son titre et continue de défiler (constaté au build 32).
    private func focusChanged(_ meta: MetaItem) {
        guard Date().timeIntervalSince(appearedAt) > 0.8 else { return }
        candidate = meta
    }

    /// Épisodes de la semaine des séries de la bibliothèque (fiches préchargées).
    private var thisWeek: [EpisodeCalendar.Entry] {
        let series = model.libraryItems.filter { $0.type == ContentType.series }.compactMap { home.enriched[$0.id] }
        return EpisodeCalendar.thisWeek(series: series)
    }

    private var rotationKey: String {
        "\(candidate?.id ?? "-")|\(shown?.id ?? "-")|\(trailerPlaying)|\(trailerURL != nil)|\(trailerEndedFor ?? "-")|\(model.settings.homeBillboardRotation)"
    }

    /// Titres du défilement du bandeau : première rangée, avec image de fond.
    private var rotationPool: [MetaItem] {
        Array((home.rows.first?.items ?? []).filter { $0.background != nil }.prefix(12))
    }

    /// Titre suivant de la première rangée (avec image de fond), en boucle.
    private func advanceBillboard() async {
        let pool = rotationPool
        guard !pool.isEmpty else { return }
        let index = pool.firstIndex { $0.id == shown?.id }.map { ($0 + 1) % pool.count } ?? 0
        let next = await home.resolve(pool[index], sheets: model.sheets)
        guard !Task.isCancelled else { return }
        trailerEndedFor = nil
        featured = next
    }

    private var trailerKey: String? {
        guard model.settings.trailers.onHome, model.settings.trailers.server != nil, model.playback == nil else { return nil }
        return shown?.id
    }

    private var trailerPrefetchKey: String {
        "\(home.rows.first?.items.count ?? 0)|\(home.enriched.count)|\(model.settings.trailers.serverURL)"
    }

    /// Prépare sur le NAS les bandes-annonces les plus probables : en cours, puis première rangée.
    private func prefetchTrailers() {
        let continuing = model.continueWatching.compactMap { home.enriched[$0.id] }
        let firstRow = home.rows.first?.items.prefix(10) ?? []
        TrailerService.prefetch(continuing + Array(firstRow), settings: model.settings)
    }

    private func prefetch() {
        let items = (model.continueWatching + model.libraryItems.prefix(24)).map(\.previewMeta)
        guard !model.addons.isEmpty else { return }
        home.prefetch(items, sheets: model.sheets)
    }
}

/// Carte de l'accueil : un même titre peut figurer dans plusieurs rangées.
struct HomeCard: Hashable {
    let row: String
    let item: String
}

private extension View {
    /// Rangée de l'accueil. La marge du haut lui appartient : amenée en haut de la zone, elle se
    /// place toujours à la même hauteur que la première.
    func homeRow(_ id: String) -> some View {
        padding(.top, 24).id(id)
    }
}

/// Rangée de catalogue (affiches).
struct CatalogShelf: View {
    @Environment(AppModel.self) private var model
    let row: CatalogRowModel
    var focus: FocusState<HomeCard?>.Binding
    var onFocus: (MetaItem) -> Void = { _ in }

    var body: some View {
        ShelfRow(title: row.title, subtitle: row.subtitle, items: model.visibleTitles(row.items), isLoading: row.isLoading, error: row.error,
                 cardSize: Theme.Poster.rowSize, onReachEnd: { row.loadNextPage() }) { meta in
            RowPoster(meta: meta) { onFocus(meta) }
                .focused(focus, equals: HomeCard(row: row.id, item: meta.id))
        }
        .onAppear { row.loadIfNeeded() }
    }
}

/// Affiche d'une rangée de l'accueil, sans légende : le bandeau présente le titre qui a le focus.
struct RowPoster: View {
    @Environment(AppModel.self) private var model
    let meta: MetaItem
    let onFocus: () -> Void

    var body: some View {
        PosterCard(title: meta.name, imageURL: meta.poster, fallbackURL: PosterFallback.url(id: meta.id, poster: meta.poster),
                   shape: meta.posterShape, badge: PlaylistAddon.owns(meta.id) ? "Playlist" : nil, inCinema: meta.isInCinema,
                   width: Theme.Poster.rowSize.width, captioned: false, route: .meta(meta), onFocus: onFocus)
            .opacity(model.isDimmed(meta) ? 0.45 : 1)
    }
}

/// Carte « Continuer à regarder » (paysage, avec progression) : un clic reprend la lecture.
struct ContinueWatchingBackdrop: View {
    @Environment(AppModel.self) private var model
    let item: LibraryItem
    /// Fiche complète préchargée (image de fond, logo), si disponible.
    var meta: MetaItem?
    var onFocus: () -> Void = {}

    var body: some View {
        BackdropCard(title: meta?.name ?? item.name, imageURL: meta?.background, fallbackURL: item.poster, logoURL: meta?.displayLogo,
                     nonLatinOrigin: meta?.nonLatinOrigin ?? false,
                     subtitle: ContinueWatchingCard.subtitle(for: item),
                     progress: item.state.progress, inCinema: meta?.isInCinema ?? false,
                     badge: meta.map { EpisodeCalendar.hasNewEpisode(series: $0, item: item) } == true ? "Nouvel épisode" : nil,
                     action: { model.quickPlay(meta ?? item.previewMeta) }, resuming: meta ?? item.previewMeta, onFocus: onFocus)
    }
}

/// Affiche d'un contenu qui ouvre sa fiche.
struct MetaPosterLink: View {
    @Environment(AppModel.self) private var model
    let meta: MetaItem
    var onFocus: ((MetaItem) -> Void)?

    var body: some View {
        PosterCard(title: meta.name, imageURL: meta.poster,
                   fallbackURL: PosterFallback.url(id: meta.id, poster: meta.poster), subtitle: meta.displayYear, shape: meta.posterShape,
                   badge: PlaylistAddon.owns(meta.id) ? "Playlist" : nil, inCinema: meta.isInCinema, route: .meta(meta),
                   onFocus: onFocus.map { callback in { callback(meta) } })
            .opacity(model.isDimmed(meta) ? 0.45 : 1)
    }
}

struct LibraryPosterCard: View {
    let item: LibraryItem
    var onFocus: ((MetaItem) -> Void)?

    var body: some View {
        PosterCard(title: item.name, imageURL: item.poster,
                   fallbackURL: PosterFallback.url(id: item.id, poster: item.poster), subtitle: item.type == ContentType.series ? "Série" : "Film",
                   shape: item.posterShape, route: .meta(item.previewMeta),
                   onFocus: { onFocus?(item.previewMeta) })
    }
}

struct ContinueWatchingCard: View {
    @Environment(AppModel.self) private var model
    let item: LibraryItem
    var onFocus: ((MetaItem) -> Void)?

    private var subtitle: String { Self.subtitle(for: item) }

    static func subtitle(for item: LibraryItem) -> String {
        if let video = item.state.videoID, item.type == ContentType.series {
            let parts = video.split(separator: ":")
            if parts.count >= 3, let s = Int(parts[parts.count - 2]), let e = Int(parts[parts.count - 1]) {
                return item.state.timeOffset <= 1 ? String(format: "Suivant S%02dE%02d", s, e) : String(format: "S%02dE%02d", s, e)
            }
        }
        if let remaining = FactLine.remaining(position: TimeInterval(item.state.timeOffset) / 1000,
                                              runtime: TimeInterval(item.state.duration) / 1000) {
            return remaining.capitalizedFirst
        }
        return ContentTypeLabel.label(for: item.type)
    }

    var body: some View {
        PosterCard(title: item.name, imageURL: item.poster,
                   fallbackURL: PosterFallback.url(id: item.id, poster: item.poster), subtitle: subtitle, shape: item.posterShape,
                   progress: item.state.progress, action: { model.quickPlay(item.previewMeta) }, resuming: item.previewMeta,
                   onFocus: { onFocus?(item.previewMeta) })
    }
}

extension LibraryItem {
    /// Aperçu minimal pour ouvrir la fiche (la fiche complète est rechargée).
    var previewMeta: MetaItem {
        MetaItem(id: id, type: type, name: name, poster: poster, posterShape: posterShape, defaultVideoID: defaultVideoID)
    }
}

extension String {
    /// Première lettre en majuscule (« jeudi » → « Jeudi »).
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
