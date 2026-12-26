import Foundation
import Observation
import LanterneCore

@MainActor
@Observable
final class DetailModel {
    enum LoadState: Equatable { case loading, loaded, failed(String) }

    private(set) var meta: MetaItem
    private(set) var state: LoadState = .loading
    private(set) var libraryItem: LibraryItem?
    private(set) var watched: Set<String> = []
    var selectedSeason: Int?
    /// Position de reprise (s) pour la vidéo cible, si significative.
    private(set) var resumePosition: TimeInterval?
    /// Part vue de chaque épisode commencé.
    private var progress: [String: Double] = [:]
    /// Notes de la critique (Wikidata), si connues.
    private(set) var reviews: ReviewScores?
    /// Saga du film (Wikidata), si l'œuvre en fait partie.
    private(set) var saga: Saga?
    /// Titres proches (TMDB par le NAS).
    private(set) var similar: [DiscoveryItem] = []
    /// Réalisation et distribution avec photos ; `nil` tant que le NAS n'a pas répondu.
    private var credits: [CastMember]?
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    init(preview: MetaItem) {
        self.meta = preview
    }

    /// Avec photos si le NAS les connaît, sinon les noms donnés par l'addon.
    var people: [CastMember] { credits ?? CastMember.fallback(from: meta) }

    var isSeries: Bool { meta.type == ContentType.series || meta.isSeries }
    var isInLibrary: Bool { libraryItem?.isInLibrary ?? false }

    private var target: PlayTarget? { NextEpisode.playTarget(meta: meta, item: libraryItem, watched: watched) }

    /// Vidéo visée par le bouton principal (reprise, épisode suivant, ou premier épisode).
    var targetVideo: MetaVideo? { target?.video }

    /// Identifiant de la vidéo à lire : épisode cible, `defaultVideoId`, ou l'id du film.
    var targetVideoID: String? { target?.videoID }

    var episodesInSelectedSeason: [MetaVideo] {
        guard let season = selectedSeason ?? meta.seasons.first else { return [] }
        return meta.episodes(inSeason: season)
    }

    func load(app: AppModel) {
        loadTask?.cancel()
        state = .loading
        let preview = meta
        loadTask = Task { [weak self] in
            // « Reprendre » s'affiche sans attendre la réponse des addons.
            await self?.refreshLibrary(app: app)
            do {
                let detail = try await app.aggregator.meta(type: preview.type, id: preview.id, addons: app.addons)
                guard let self, !Task.isCancelled else { return }
                if let detail {
                    self.meta = preview.merged(withDetail: detail)
                    self.state = .loaded
                } else {
                    // Aucun addon ne connaît ce contenu : on garde l'aperçu exploitable.
                    self.state = preview.name.isEmpty ? .failed("Contenu introuvable chez vos addons.") : .loaded
                }
            } catch is CancellationError {
                return
            } catch {
                guard let self else { return }
                let message = (error as? LocalizedError)?.errorDescription ?? "Fiche indisponible."
                self.state = self.meta.name.isEmpty ? .failed(message) : .loaded
                LogChannel("detail").warning("fiche \(preview.id) : \(message)")
            }
            await self?.refreshLibrary(app: app)
            if let self, self.selectedSeason == nil {
                self.selectedSeason = self.targetVideo?.season ?? self.meta.seasons.first
            }
            guard let self, !Task.isCancelled else { return }
            async let completion: Void = self.complete(app: app)
            await self.loadSurroundings(app: app)
            await completion
        }
    }

    /// Résumé ou logo absent de la première réponse : la fiche, déjà affichée, est complétée.
    private func complete(app: AppModel) async {
        guard state == .loaded else { return }
        let sheet = await app.sheets.completed(meta)
        if !Task.isCancelled { meta = sheet }
    }

    /// Ce qui entoure le titre : distribution, critique, saga, titres similaires. Demandés
    /// ensemble, affichés dès qu'ils arrivent.
    private func loadSurroundings(app: AppModel) async {
        guard !app.isUITest || app.isDemo, FilmographyClient.isIMDbID(meta.id) else { return }
        let meta = self.meta
        async let scores = app.reviews.scores(imdbID: meta.id)
        async let saga = isSeries ? nil : app.saga(for: meta.id)
        async let similar = app.similar(to: meta)
        if let server = app.settings.trailers.server {
            let people = await app.discovery.credits(server: server, id: meta.id, type: meta.type)
            if !people.isEmpty { credits = people }
        }
        self.similar = await similar
        let notes = await scores
        if !notes.isEmpty { reviews = notes }
        self.saga = await saga
    }

    func refreshLibrary(app: AppModel) async {
        let item = await app.library.item(meta.id)
        libraryItem = item
        watched = await app.library.watchedVideoIDs(itemID: meta.id, videos: meta.videos)
        progress = await app.library.progress(itemID: meta.id)
        if let videoID = targetVideoID {
            resumePosition = await app.library.resumePosition(itemID: meta.id, videoID: videoID)
        } else {
            resumePosition = nil
        }
    }

    func toggleLibrary(app: AppModel) {
        let ref = LibraryMetaRef(meta)
        let inLibrary = isInLibrary
        Task {
            if inLibrary { await app.library.removeFromLibrary(ref.id) } else { await app.library.addToLibrary(ref) }
            await refreshLibrary(app: app)
        }
    }

    func setWatched(_ watched: Bool, video: MetaVideo?, app: AppModel) {
        let ref = LibraryMetaRef(meta)
        let videos = meta.videos
        Task {
            if let video {
                await app.library.setEpisodeWatched(ref, videoID: video.id, watched: watched, videos: videos)
            } else {
                await app.library.markWatched(ref, watched: watched)
            }
            await refreshLibrary(app: app)
        }
    }

    func progress(for video: MetaVideo) -> Double? {
        progress[video.id]
    }
}
