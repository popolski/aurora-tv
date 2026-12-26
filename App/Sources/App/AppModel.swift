import Foundation
import Observation
import SwiftUI
import LanterneCore

/// Ce qu'il faut lire : contenu, vidéo (épisode), source choisie.
nonisolated struct PlaybackContext: Identifiable {
    let id = UUID()
    var meta: MetaItem
    /// Identifiant de la vidéo lue (`tt…` pour un film, `tt…:S:E` pour un épisode).
    var videoID: String
    var video: MetaVideo?
    var source: RankedSource?
    /// Lecture d'un fichier local (diagnostic) sans addon.
    var localTest: LocalTestMedia?
    var startPosition: TimeInterval?
    /// Toutes les sources trouvées pour cette vidéo (changement de source en cours de lecture).
    var alternatives: [RankedSource] = []
    /// Lecture directe : liste complète, quand la lecture a commencé avant la réponse de tous les addons.
    var lateAlternatives: Task<[RankedSource], Never>?
}

/// Médias de test embarqués (mires générées avec FFmpeg, libres de droits).
nonisolated struct LocalTestMedia: Identifiable, Hashable {
    let id: String
    let title: String
    let detail: String
    let fileName: String
    let externalSubtitle: String?

    var url: URL? { Bundle.main.url(forResource: fileName, withExtension: nil, subdirectory: "TestMedia") }
    var subtitleURL: URL? {
        externalSubtitle.flatMap { Bundle.main.url(forResource: $0, withExtension: nil, subdirectory: "TestMedia") }
    }

    static let all: [LocalTestMedia] = [
        .init(id: "h264", title: "MP4 · H.264 · AAC", detail: "Chemin natif AVFoundation. Mire mobile, horodatage, bip et flash blanc chaque seconde.",
              fileName: "test-h264-aac.mp4", externalSubtitle: "test-external-fr.srt"),
        .init(id: "hevc", title: "MKV · HEVC 10 bits · E-AC-3 + AAC", detail: "Deux pistes audio (fr 440 Hz, en 660 Hz), sous-titres SRT (fr) et ASS (en) intégrés.",
              fileName: "test-hevc10-multi.mkv", externalSubtitle: nil),
        .init(id: "dts", title: "MKV · H.264 · DTS", detail: "Audio DTS décodé par le moteur FFmpeg (non natif sur Apple TV).",
              fileName: "test-h264-dts.mkv", externalSubtitle: nil),
    ]
}

/// État global de l'application et accès aux services.
@MainActor
@Observable
final class AppModel {
    // Services (non observés).
    @ObservationIgnored let addonClient: AddonClient
    @ObservationIgnored let aggregator: AddonAggregator
    @ObservationIgnored let registry: AddonRegistry
    @ObservationIgnored let library: LibraryStore
    @ObservationIgnored let account: AccountService
    /// Minutages communautaires (intro, résumé, générique).
    @ObservationIgnored let skipTimes: SkipTimesClient
    /// Notes Rotten Tomatoes / Metacritic (Wikidata).
    @ObservationIgnored let reviews: ReviewScoresClient
    @ObservationIgnored let filmography: FilmographyClient
    /// Sagas des films (Wikidata).
    @ObservationIgnored let sagas: SagaClient
    /// Recommandations et collections TMDB, servies par le NAS (clé TMDB du NAS).
    @ObservationIgnored let discovery: DiscoveryClient
    @ObservationIgnored let availability: AvailabilityChecker
    /// Client HTTP des services publics (Wikidata…), pour les requêtes ponctuelles.
    @ObservationIgnored let webHTTP: any HTTPClient
    @ObservationIgnored let defaults: any KeyValueStore
    @ObservationIgnored let isUITest: Bool
    /// Mode démonstration (`-uitest -demo`) : catalogue inventé pour les captures d'écran.
    @ObservationIgnored let isDemo = ProcessInfo.processInfo.arguments.contains("-demo")
    /// Démonstration sans vidéo, pour vérifier le lecteur dans un simulateur (`DemoPlaybackEngine`).
    @ObservationIgnored let usesDemoEngine = Set(ProcessInfo.processInfo.arguments).isSuperset(of: ["-demo", "-lecteur-factice"])
    @ObservationIgnored private var observers: [Task<Void, Never>] = []
    /// Pistes choisies à la main, par série (reprises aux épisodes suivants).
    @ObservationIgnored private var seriesTracks = SeriesTrackMemory()
    @ObservationIgnored private var lastForegroundSync = Date.distantPast
    @ObservationIgnored let log = LogChannel("app")

    // État observé par l'interface.
    /// Addons installés par l'utilisateur.
    private(set) var installedAddons: [AddonDescriptor] = []
    /// Addons interrogés : ceux de l'utilisateur, puis les titres sans fiche IMDb de sa playlist,
    /// servis par le NAS (jamais enregistrés ni envoyés au compte Stremio).
    var addons: [AddonDescriptor] {
        guard !isUITest, let server = settings.trailers.server else { return installedAddons }
        return installedAddons + [PlaylistAddon.descriptor(server: server)]
    }
    var addonStatuses: [AddonRegistry.Status] = []
    var continueWatching: [LibraryItem] = []
    var libraryItems: [LibraryItem] = []
    var history: [LibraryItem] = []
    /// Films déjà vus (bibliothèque et historique), pour estomper ou masquer dans les catalogues.
    private(set) var watchedMovieIDs: Set<String> = []
    /// Titres de Ma liste, pour le menu des affiches.
    private(set) var libraryIDs: Set<String> = []
    /// Page à ouvrir dans l'onglet affiché (demandée depuis un menu ou la lecture directe).
    var pendingRoute: Route?
    /// Message bref à montrer (« Pas de bande-annonce pour ce titre »).
    var notice: String?
    var session: StremioSession?
    var syncState: AccountService.SyncState = .idle
    var isBootstrapped = false
    /// Incrémenté à chaque changement de bibliothèque (pour rafraîchir les fiches).
    var libraryRevision = 0
    var playback: PlaybackContext?
    /// Bande-annonce affichée en plein écran (la bande-annonce de fond se met en pause).
    var isTrailerPresented = false
    var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            defaults.encode(settings, forKey: Self.settingsKey)
            if !isUITest { publishTopShelf() }
        }
    }

    /// Préférences de langue pour un épisode : choix mémorisés de la série, sinon réglages.
    func languages(forSeries seriesID: String?) -> LanguagePreferences {
        guard let seriesID, let choice = seriesTracks.choice(for: seriesID) else { return settings.languages }
        return choice.applied(to: settings.languages)
    }

    func rememberAudio(_ track: TrackDescriptor, seriesID: String) {
        seriesTracks.rememberAudio(track, seriesID: seriesID)
        defaults.encode(seriesTracks, forKey: SeriesTrackMemory.key)
    }

    func rememberSubtitle(_ track: TrackDescriptor?, seriesID: String) {
        seriesTracks.rememberSubtitle(track, seriesID: seriesID)
        defaults.encode(seriesTracks, forKey: SeriesTrackMemory.key)
    }

    /// Transmet au carrousel Top Shelf l'adresse du NAS, le contenu choisi et, pour
    /// « Continuer à regarder » ou « Ma liste », les titres de la bibliothèque.
    func publishTopShelf(force: Bool = false) {
        let entries = TopShelfEntry.entries(for: settings.topShelfSource, continueWatching: continueWatching,
                                            library: libraryItems)
        TopShelfBridge.publish(settings, entries: entries, force: force)
    }

    static let settingsKey = "settings.v1"

    init(addonClient: AddonClient, registry: AddonRegistry, library: LibraryStore, account: AccountService,
         skipTimes: SkipTimesClient, reviews: ReviewScoresClient, filmography: FilmographyClient, titles: TitleLocalizer?,
         defaults: any KeyValueStore, cache: any KeyValueStore, isUITest: Bool, wikidataHTTP: any HTTPClient) {
        self.skipTimes = skipTimes
        self.reviews = reviews
        self.filmography = filmography
        self.sagas = SagaClient(http: wikidataHTTP)
        self.discovery = DiscoveryClient(http: wikidataHTTP)
        self.webHTTP = wikidataHTTP
        self.addonClient = addonClient
        var aggregator = AddonAggregator(client: addonClient)
        aggregator.titles = titles
        self.aggregator = aggregator
        self.availability = AvailabilityChecker(aggregator: aggregator, store: cache)
        self.registry = registry
        self.library = library
        self.account = account
        self.defaults = defaults
        self.isUITest = isUITest
        self.settings = defaults.decode(AppSettings.self, forKey: Self.settingsKey) ?? AppSettings()
        self.seriesTracks = defaults.decode(SeriesTrackMemory.self, forKey: SeriesTrackMemory.key) ?? SeriesTrackMemory()
        if !isUITest { publishTopShelf(force: true) }
    }

    static func make() -> AppModel {
        let arguments = ProcessInfo.processInfo.arguments
        let isUITest = arguments.contains("-uitest")
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let isDemo = arguments.contains("-demo")
        let http: any HTTPClient
        if isDemo {
            http = DemoHTTPClient()
        } else if isUITest {
            http = UITestHTTPClient()
        } else {
            http = URLSessionHTTPClient(userAgent: "Aurora/\(version) (tvOS)")
        }
        let secrets: any SecretStore = isUITest ? InMemorySecretStore() : KeychainSecretStore(service: "io.github.popolski.lanterne")
        let defaults: any KeyValueStore = isUITest ? InMemoryStore() : UserDefaultsStore()
        let fileCache: any KeyValueStore = isUITest ? InMemoryStore() : FileStore.caches(subdirectory: "Lanterne")
        let client = AddonClient(http: http)
        let registry = AddonRegistry(secrets: secrets, cache: fileCache, client: client)
        let library = LibraryStore(file: fileCache, mirror: defaults)
        let account = AccountService(api: StremioAPI(http: http), secrets: secrets, library: library, registry: registry)
        LogSetup.configure(uiTest: isUITest)
        return AppModel(addonClient: client, registry: registry, library: library, account: account,
                        skipTimes: SkipTimesClient(http: http), reviews: ReviewScoresClient(http: http),
                        filmography: FilmographyClient(http: http),
                        titles: isUITest ? nil : TitleLocalizer(http: http),
                        defaults: defaults, cache: fileCache, isUITest: isUITest, wikidataHTTP: http)
    }

    // MARK: Cycle de vie

    func bootstrap() async {
        guard !isBootstrapped else { return }
        log.info("démarrage \(AppInfo.versionString)")
        startObservers()
        if isDemo { await DemoHTTPClient.seed(library) }
        await reloadAddons()
        await reloadLibrary()
        await reloadAccount()
        isBootstrapped = true
        await registry.refreshManifests()
        if session != nil {
            await account.syncAll()
            lastForegroundSync = Date()
        }
    }

    func refreshOnForeground() async {
        // Une minute : la position laissée sur un autre appareil est là dès le retour dans l'app.
        guard isBootstrapped, session != nil, Date().timeIntervalSince(lastForegroundSync) > 60 else { return }
        lastForegroundSync = Date()
        await account.syncAll()
    }

    func flushPersistentState() async {
        await PlayerPresenter.savePosition()
        await library.flush()
    }

    private func startObservers() {
        let registry = self.registry, library = self.library, account = self.account
        observers.append(Task { [weak self] in
            for await _ in await registry.updates() { await self?.reloadAddons() }
        })
        observers.append(Task { [weak self] in
            for await _ in await library.updates() { await self?.reloadLibrary() }
        })
        observers.append(Task { [weak self] in
            for await _ in await account.updates() { await self?.reloadAccount() }
        })
    }

    func reloadAddons() async {
        installedAddons = await registry.activeDescriptors(hideAdult: settings.hideAdultContent)
        addonStatuses = await registry.statuses()
    }

    func reloadLibrary() async {
        continueWatching = await library.continueWatching()
        libraryItems = await library.libraryItems()
        history = await library.history()
        watchedMovieIDs = Set((libraryItems + history + continueWatching)
            .filter { $0.type == ContentType.movie && $0.isWatched }.map(\.id))
        libraryIDs = Set(libraryItems.map(\.id))
        libraryRevision &+= 1
        if !isUITest, settings.topShelfSource != .latest { publishTopShelf() }
    }

    func reloadAccount() async {
        session = await account.session
        syncState = await account.syncState
    }

    // MARK: Titres déjà vus

    /// Titres à afficher dans un catalogue (réglage « Masquer » : films vus retirés).
    func visibleTitles(_ metas: [MetaItem]) -> [MetaItem] {
        guard settings.watchedTitles == .hide, !watchedMovieIDs.isEmpty else { return metas }
        return metas.filter { !watchedMovieIDs.contains($0.id) }
    }

    /// Réglage « Estomper » : ce titre est-il un film déjà vu ?
    func isDimmed(_ meta: MetaItem) -> Bool {
        settings.watchedTitles == .dim && watchedMovieIDs.contains(meta.id)
    }

    // MARK: Lecture

    func play(_ context: PlaybackContext) {
        guard playback == nil else { return }
        log.info("lecture demandée : \(context.meta.name) [\(context.videoID)]")
        playback = context
        PlayerPresenter.present(context, app: self)
    }

    /// Lecture directe : reprend la dernière source utilisée, ou choisit la meilleure.
    func quickPlay(_ meta: MetaItem) {
        guard playback == nil else { return }
        log.info("lecture directe demandée : \(meta.name)")
        LaunchPresenter.present(meta, app: self)
    }

    /// Appelé à la fermeture du lecteur : envoie la progression au compte.
    func playbackDidEnd() {
        playback = nil
        Task {
            await library.flush()
            await account.pushLibraryChanges()
        }
    }

    // MARK: Actions des affiches (menu d'appui long)

    func setInLibrary(_ inLibrary: Bool, _ meta: MetaItem) {
        Task {
            if inLibrary { await library.addToLibrary(LibraryMetaRef(meta)) } else { await library.removeFromLibrary(meta.id) }
        }
    }

    func setWatched(_ watched: Bool, _ meta: MetaItem) {
        Task { await library.markWatched(LibraryMetaRef(meta), watched: watched) }
    }

    func dismissFromContinueWatching(_ id: String) {
        Task { await library.dismissFromContinueWatching(id) }
    }

    /// Bande-annonce plein écran d'une affiche : les catalogues ne donnent pas toujours son
    /// identifiant, la fiche est alors demandée.
    func showTrailer(_ meta: MetaItem) {
        Task {
            var full = meta
            if TrailerLink.firstValidID(in: meta) == nil {
                let aggregator = self.aggregator, addons = self.addons
                let detail = try? await withDeadline(seconds: 6) {
                    try await aggregator.meta(type: meta.type, id: meta.id, addons: addons)
                }
                if let detail { full = meta.merged(withDetail: detail) }
            }
            guard let url = TrailerService.url(for: full, settings: settings) else {
                notice = "Pas de bande-annonce connue pour « \(full.name) »."
                return
            }
            ScreenPresenter.whenSettled { _ in TrailerPresenter.present(url, title: full.name, app: self) }
        }
    }

    // MARK: Découverte

    /// Fiches prêtes à afficher : addons, complétés par TMDB (NAS) s'il manque le résumé ou le logo.
    var sheets: SheetLoader {
        SheetLoader(aggregator: aggregator, addons: addons, discovery: discovery,
                    server: isUITest ? nil : settings.trailers.server)
    }

    /// Saga d'un film : Wikidata d'abord, sinon collection TMDB (service du NAS, clé requise).
    func saga(for id: String) async -> Saga? {
        if let saga = await sagas.saga(forIMDb: id) { return saga }
        guard let server = settings.trailers.server else { return nil }
        return await discovery.collection(server: server, id: id)
    }

    /// Titres proches (TMDB, par le NAS).
    func similar(to meta: MetaItem) async -> [DiscoveryItem] {
        guard let server = settings.trailers.server else { return [] }
        return await discovery.recommendations(server: server, id: meta.id, type: meta.type)
    }
}

enum AppInfo {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?" }
    static var versionString: String { "Aurora \(version) (\(build))" }
}
