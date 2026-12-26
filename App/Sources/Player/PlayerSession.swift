import Foundation
import Observation
import UIKit
import LanterneCore

/// Coordonne une lecture : moteur, jalons de démarrage, pistes, progression,
/// épisode suivant, changement de source. Toujours sur le fil principal.
@MainActor
@Observable
final class PlayerSession {
    enum Status: Equatable {
        case starting(String)
        case active
        /// L'horloge avance mais aucune image n'est signalée prête : on ne
        /// prétend pas que la vidéo est lisible.
        case noPicture
        case failed(String)
        case ended
    }

    enum FollowUp { case play(MetaItem), sheet(MetaItem) }

    enum Panel: Equatable { case tracks, subtitleSync, sources, timer, info }

    private(set) var context: PlaybackContext
    private(set) var snapshot = EngineSnapshot()
    private(set) var cues: [DisplayCue] = []
    private(set) var milestones = PlaybackMilestoneTracker()
    private(set) var status: Status = .starting("Ouverture…")
    private(set) var engineName = ""
    /// Essai automatique d'une autre source en cours (affiché pendant l'ouverture).
    private(set) var fallbackNotice: String?
    /// Position demandée à la source en cours d'ouverture (affichée pendant l'attente).
    private(set) var startsAt: TimeInterval?
    /// La source ne sait pas reprendre à la position voulue (affiché quelques secondes).
    private(set) var resumeNotice: String?
    private(set) var nextEpisode: MetaVideo?
    private(set) var nextCountdown: Int?
    /// Fin d'un film (ou d'une série) : suite de la saga ou titre proche, disponible avec les addons.
    private(set) var suggestion: AfterFilm.Suggestion?
    /// À ouvrir une fois le lecteur fermé (choix de l'écran de fin).
    @ObservationIgnored private(set) var followUp: FollowUp?
    /// Encart « Épisode suivant » affiché pendant le générique (avant la fin du fichier).
    private(set) var upNext: MetaVideo?
    private(set) var scrubTarget: TimeInterval?
    /// Vitesse du défilement rapide en cours (secondes de vidéo par seconde, signée).
    private(set) var shuttleRate: Double?
    /// Passage que l'on peut sauter maintenant (intro, résumé…) : bouton « Passer ».
    private(set) var activeSkip: SkipSegment?
    private(set) var subtitleDelay: TimeInterval
    /// Minuteur de mise en veille (conservé d'un épisode à l'autre).
    private(set) var sleepTimer: SleepTimerChoice?
    private(set) var sleepDeadline: Date?
    /// Fondu au noir avant l'arrêt (0 → 1) ; toute touche l'annule.
    private(set) var sleepFade: Double = 0
    /// « Êtes-vous toujours là ? » affiché (lecture en pause).
    private(set) var stillWatchingPrompt = false
    /// Synchronisation par réplique en cours : lecture en pause à `now`.
    private(set) var subtitleSync: (now: TimeInterval, lines: [SubtitleSyncLine])?
    /// Préférences d'affichage des sous-titres (la surcouche est hors de l'environnement SwiftUI).
    let languagePrefs: LanguagePreferences
    var chromeVisible = true
    var panel: Panel? {
        didSet {
            guard panel != oldValue else { return }
            if panel != .subtitleSync { endSubtitleSync() }
            onFocusContextChange?()
        }
    }

    @ObservationIgnored var onFocusContextChange: (() -> Void)?
    @ObservationIgnored var onEngineViewChange: ((UIView) -> Void)?
    @ObservationIgnored var onClose: (() -> Void)?

    @ObservationIgnored private(set) var engine: any PlaybackEngine
    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var auxTask: Task<Void, Never>?
    @ObservationIgnored private var openedAt = Date()
    /// Où en est la vidéo : seule référence pour reprendre et pour enregistrer (l'horloge du moteur
    /// revient à zéro pendant une ouverture ou après une panne).
    @ObservationIgnored private var resume: PlaybackPosition
    @ObservationIgnored private var resumeNoticeEnd = Date.distantPast
    @ObservationIgnored private var lastPosition: TimeInterval?
    @ObservationIgnored private var lastTick = Date()
    @ObservationIgnored private var playedSinceRecord: TimeInterval = 0
    @ObservationIgnored private var lastRecord = Date()
    @ObservationIgnored private var lastInteraction = Date()
    @ObservationIgnored private var lastScrubActivity = Date()
    @ObservationIgnored private var scrubOrigin: TimeInterval = 0
    @ObservationIgnored private var shuttleTask: Task<Void, Never>?
    @ObservationIgnored private var skipSegments: [SkipSegment] = []
    @ObservationIgnored private var skipLoaded = false
    /// Passages déjà sautés ou refusés (par début), pour ne pas reproposer le bouton.
    @ObservationIgnored private var skipHandled: Set<TimeInterval> = []
    @ObservationIgnored private var remoteCommands: RemoteCommands?
    @ObservationIgnored private var fallback: SourceFallback
    @ObservationIgnored private var lateSources: Task<Void, Never>?
    @ObservationIgnored private var waitingForLateSources = false
    @ObservationIgnored private var suggestionTask: Task<Void, Never>?
    /// Le moteur a accepté la source en cours : avant cela, son état (erreur, fin) peut encore
    /// être celui de la source précédente.
    @ObservationIgnored private var loadAccepted = false
    @ObservationIgnored private var tracksConfigured = false
    @ObservationIgnored private var userChoseSubtitle = false
    @ObservationIgnored private var externalAdded = false
    @ObservationIgnored private var streamRemembered = false
    @ObservationIgnored private var endHandled = false
    @ObservationIgnored private var upNextDismissed = false
    @ObservationIgnored private var closed = false
    @ObservationIgnored private var loggedMilestone: PlaybackMilestone?
    @ObservationIgnored private var sleepFadeStart: Date?
    @ObservationIgnored private var stillWatching: StillWatchingCounter
    @ObservationIgnored private var resumeAfterSync = false
    @ObservationIgnored private var nextPreparation: (id: String, started: Date, task: Task<PreparedNext, Never>)?
    @ObservationIgnored private let log = LogChannel("player")

    init(context: PlaybackContext, app: AppModel) {
        self.context = context
        self.app = app
        self.resume = PlaybackPosition(startingAt: context.startPosition)
        self.subtitleDelay = app.settings.languages.subtitleDelay
        self.languagePrefs = app.settings.languages
        self.stillWatching = StillWatchingCounter(limit: app.settings.playback.stillWatchingAfter)
        self.fallback = SourceFallback(preferredAudioLanguage: app.settings.languages.preferredAudio)
        self.engine = app.usesDemoEngine ? DemoPlaybackEngine() : Self.makeEngine(choice: app.settings.playback.engine)
        self.engineName = engine.displayName
        followLateSources()
    }

    /// Lecture directe : ajoute les sources des addons qui n'avaient pas encore répondu.
    private func followLateSources() {
        guard let pending = context.lateAlternatives else { return }
        context.lateAlternatives = nil
        let videoID = context.videoID
        lateSources = Task { [weak self] in
            let all = await pending.value
            guard let self else { return }
            self.lateSources = nil
            if !all.isEmpty, self.context.videoID == videoID { self.context.alternatives = all }
        }
    }

    private static func makeEngine(choice: PlayerEngineChoice) -> any PlaybackEngine {
        if choice == .system { return SystemPlaybackEngine() }
        do {
            return try AetherPlaybackEngine.make()
        } catch {
            LogChannel("player").error("AetherEngine indisponible (\(error)) : repli sur AVPlayer")
            return SystemPlaybackEngine()
        }
    }

    // MARK: Interface de pilotage

    /// La surcouche doit recevoir le focus (panneau, erreur, fin).
    var needsInteractiveOverlay: Bool {
        if panel != nil || upNext != nil || stillWatchingPrompt { return true }
        switch status {
        case .failed, .ended, .noPicture: return true
        case .starting, .active: return false
        }
    }

    var title: String { context.meta.name }

    var subtitleLine: String? {
        if let test = context.localTest { return test.title }
        guard let video = context.video else { return nil }
        return [video.episodeCode, video.title.isEmpty ? nil : video.title].compactMap { $0 }.joined(separator: " · ")
    }

    var playableAlternatives: [RankedSource] {
        context.alternatives.filter { $0.playability.isPlayable && $0.id != context.source?.id }
    }

    var displayedPosition: TimeInterval { scrubTarget ?? snapshot.position }

    // MARK: Démarrage

    func start() {
        guard !closed else { return }
        if remoteCommands == nil {
            remoteCommands = RemoteCommands(session: self, skipInterval: app.settings.playback.skipInterval)
        }
        loadTask?.cancel()
        auxTask?.cancel()
        milestones.reset()
        loggedMilestone = nil
        loadAccepted = false
        tracksConfigured = false
        userChoseSubtitle = false
        externalAdded = false
        streamRemembered = false
        endHandled = false
        nextCountdown = nil
        nextEpisode = nil
        upNext = nil
        upNextDismissed = false
        stillWatchingPrompt = false
        subtitleSync = nil
        skipSegments = []
        skipLoaded = false
        skipHandled = []
        activeSkip = nil
        lastPosition = nil
        playedSinceRecord = 0
        lastRecord = Date()
        openedAt = Date()
        resume.reopen()
        startsAt = resume.start
        resumeNotice = nil
        status = .starting("Ouverture de la source…")
        chromeVisible = true
        panel = nil
        UIApplication.shared.isIdleTimerDisabled = true

        guard let request = makeRequest() else {
            sourceFailed("Cette source ne peut pas être lue.")
            return
        }
        milestones.mark(.sourceOpened, at: openedAt)
        log.info("ouverture [\(engine.displayName)] \(Redactor.redact(url: request.url)) départ=\(request.startPosition.map { TimeFormat.clock($0) } ?? "0") en-têtes=\(request.headers.count)")
        let engine = self.engine
        loadTask = Task { [weak self] in
            do {
                try await engine.load(request)
                guard !Task.isCancelled, let self else { return }
                self.loadAccepted = true
                self.log.info("chargement accepté par le moteur")
                self.afterLoad()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.sourceFailed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
        if ticker == nil {
            ticker = Task { [weak self] in
                while !Task.isCancelled {
                    self?.tick()
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
            }
        }
    }

    /// Série : identifiant de la fiche, pour mémoriser et reprendre les choix de pistes.
    private var seriesID: String? {
        isSeries && context.localTest == nil ? context.meta.id : nil
    }

    /// Langues de cet épisode : choix mémorisés de la série, sinon réglages généraux.
    private var languages: LanguagePreferences { app.languages(forSeries: seriesID) }

    private func makeRequest() -> EngineLoadRequest? {
        let prefs = app.settings
        let languages = self.languages
        let audioLangs = [languages.preferredAudio, languages.secondaryAudio].filter { !$0.isEmpty }
        if let test = context.localTest {
            guard let url = test.url else { return nil }
            var subs: [SubtitleItem] = []
            if let sub = test.subtitleURL {
                subs.append(SubtitleItem(id: "local", lang: "fre", url: sub, label: "Français (externe)", addonName: "Test"))
            }
            return EngineLoadRequest(url: url, headers: [:], startPosition: resume.start, preferredAudioLanguages: audioLangs,
                                     matchContent: prefs.playback.matchContent, panelSupportsDolbyVision: prefs.playback.panelSupportsDolbyVision,
                                     externalSubtitles: subs)
        }
        guard let playable = context.source?.playability.playable else { return nil }
        return EngineLoadRequest(url: playable.url, headers: playable.headers, startPosition: resume.start,
                                 preferredAudioLanguages: audioLangs, matchContent: prefs.playback.matchContent,
                                 panelSupportsDolbyVision: prefs.playback.panelSupportsDolbyVision,
                                 externalSubtitles: Array((context.source?.stream.subtitles ?? []).prefix(10)))
    }

    /// Après acceptation : sous-titres externes des addons (sans retarder le démarrage).
    private func afterLoad() {
        guard context.localTest == nil, !externalAdded else { return }
        let addons = app.addons
        let meta = context.meta
        let videoID = context.videoID
        let hints = context.source?.stream.behaviorHints
        let wanted = Set([app.settings.languages.preferredSubtitle, app.settings.languages.secondaryAudio, "en"].compactMap(LanguageCode.normalize))
        let aggregator = app.aggregator
        auxTask = Task { [weak self] in
            let subtitles = await aggregator.subtitles(type: meta.type, id: videoID, hints: hints, addons: addons)
            guard let self, !Task.isCancelled, !self.closed else { return }
            let selected = subtitles.filter { LanguageCode.normalize($0.lang).map(wanted.contains) ?? false }.prefix(12)
            var added = 0
            for sub in selected where self.engine.addExternalSubtitle(sub) != nil { added += 1 }
            self.externalAdded = true
            self.log.info("sous-titres externes : \(subtitles.count) proposés, \(added) ajoutés")
            if !self.userChoseSubtitle { self.tracksConfigured = false }
        }
    }

    // MARK: Boucle d'observation (4 Hz)

    private func tick() {
        guard !closed else { return }
        let now = Date()
        let s = engine.snapshot()
        snapshot = s

        if s.dataReceived { milestones.mark(.dataReceived, at: now) }
        if [.playing, .paused, .buffering, .seeking].contains(s.phase) || s.position > 0 {
            if s.dataReceived { milestones.mark(.decodingStarted, at: now) }
        }
        if s.firstFrameReady { milestones.mark(.firstFramePresented, at: now) }
        milestones.observe(position: s.position, isPlaying: s.phase == .playing, at: now)
        logMilestones()
        followPosition(now: now, s: s)

        cues = engine.rendersSubtitlesItself ? [] : engine.currentCues(delay: subtitleDelay)

        if !tracksConfigured, s.phase == .playing || s.phase == .paused, !s.audioTracks.isEmpty || !s.subtitleTracks.isEmpty {
            configureTracks(s)
        }

        switch s.phase {
        case .failed(let message):
            // Délai : un chargement qui échoue sans rendre la main doit tout de même être signalé.
            if loadAccepted || now.timeIntervalSince(openedAt) > 5, !isFailed {
                sourceFailed(message)
                return
            }
        case .ended:
            if loadAccepted, !isFailed { handleEnded() }
        default:
            if case .starting = status, milestones.highest.map({ $0 >= .playing }) == true {
                status = .active
                fallbackNotice = nil
                rememberStream()
            } else if status == .noPicture, s.firstFrameReady {
                status = .active
            }
        }
        watchdog(now: now, s: s)
        loadSkipSegmentsIfNeeded(s)
        updateSkip(s)
        updateSleepTimer(now: now, s: s)
        guard !closed else { return }
        prepareNextIfNeeded(s)
        prepareSuggestionIfNeeded(s)
        checkUpNext(s)
        accumulateProgress(now: now, s: s)
        autoHideChrome(now: now, s: s)
        if scrubTarget != nil, now.timeIntervalSince(lastScrubActivity) > 8 { cancelScrub() }
        publishNowPlaying()
        lastTick = now
    }

    /// Tient la position à jour, et y ramène la lecture si la source ou le moteur s'en est écarté.
    private func followPosition(now: Date, s: EngineSnapshot) {
        if resumeNotice != nil, now > resumeNoticeEnd { resumeNotice = nil }
        guard loadAccepted, !endHandled, [.playing, .paused, .buffering, .seeking].contains(s.phase) else { return }
        switch resume.observe(s.position, duration: s.duration, playing: s.phase == .playing, elapsed: now.timeIntervalSince(lastTick)) {
        case .none:
            break
        case .seek(let target):
            log.warning("lecture à \(TimeFormat.clock(s.position)) au lieu de \(TimeFormat.clock(target)) : retour à la position")
            lastPosition = nil
            let engine = self.engine
            Task { await engine.seek(to: target) }
        case .unreachable(let target):
            log.warning("position \(TimeFormat.clock(target)) impossible à atteindre avec cette source")
            resumeNotice = "Cette source ne permet pas de reprendre à \(TimeFormat.clock(target)). Votre position reste enregistrée : essayez une autre source."
            resumeNoticeEnd = now.addingTimeInterval(12)
        }
    }

    private var isFailed: Bool {
        if case .failed = status { return true }
        return false
    }

    private func logMilestones() {
        guard let highest = milestones.highest, highest != loggedMilestone else { return }
        loggedMilestone = highest
        let latency = milestones.latency(of: highest).map { String(format: "%.2f s", $0) } ?? "?"
        log.info("jalon : \(highest.label) (+\(latency))")
        if highest == .firstFramePresented || highest == .stable {
            let d = snapshot.detected
            let announced = context.source.map { t in
                [t.traits.resolution?.label, t.traits.hdr.first?.label, t.traits.videoCodec?.label].compactMap { $0 }.joined(separator: " ")
            } ?? "—"
            log.info("détecté : \(d.resolutionLabel ?? "?") \(d.videoCodec ?? "?") \(d.dynamicRange ?? "?") ; annoncé : \(announced)")
        }
    }

    private func watchdog(now: Date, s: EngineSnapshot) {
        guard case .starting = status else { return }
        let elapsed = now.timeIntervalSince(openedAt)
        if !s.firstFrameReady, s.phase == .playing, s.position > 3, elapsed > 20 {
            // Le son et l'horloge avancent sans image : échec silencieux typique.
            log.error("aucune image après \(Int(elapsed)) s alors que l'horloge avance (position \(TimeFormat.clock(s.position)))")
            status = .noPicture
        } else if elapsed > 60, !s.dataReceived {
            sourceFailed("La source ne répond pas (aucune donnée après 60 s).")
        } else {
            switch s.phase {
            case .loading: status = .starting(s.dataReceived ? "Analyse du média…" : "Connexion à la source…")
            case .buffering: status = .starting("Mise en mémoire tampon…")
            default: break
            }
        }
    }

    private func accumulateProgress(now: Date, s: EngineSnapshot) {
        defer { lastPosition = s.position }
        guard context.localTest == nil else { return }
        if s.phase == .playing, let last = lastPosition {
            let delta = s.position - last
            let wall = now.timeIntervalSince(lastTick)
            // Uniquement le temps réellement regardé (pas les sauts).
            if delta > 0, delta < max(1.5, wall * 2.5) { playedSinceRecord += delta }
        }
        let paused = s.phase == .paused
        if now.timeIntervalSince(lastRecord) >= 15 || (paused && playedSinceRecord > 0) {
            recordProgress()
        }
    }

    private func autoHideChrome(now: Date, s: EngineSnapshot) {
        guard chromeVisible, panel == nil, sleepFadeStart == nil, scrubTarget == nil, status == .active, s.phase == .playing else { return }
        if now.timeIntervalSince(lastInteraction) > 5 { chromeVisible = false }
    }

    // MARK: Pistes

    private func configureTracks(_ s: EngineSnapshot) {
        tracksConfigured = true
        let selector = TrackSelector(preferences: languages)
        if let seriesID, app.languages(forSeries: seriesID) != app.settings.languages {
            log.info("pistes : choix mémorisés pour cette série appliqués")
        }
        let audio = s.audioTracks.first { $0.id == s.selectedAudioID } ?? selector.audio(s.audioTracks)
        if engine is SystemPlaybackEngine, let wanted = selector.audio(s.audioTracks), wanted.id != s.selectedAudioID {
            engine.selectAudio(wanted.id)
        }
        guard !userChoseSubtitle else { return }
        let subtitle = selector.subtitle(s.subtitleTracks, selectedAudio: audio)
        if subtitle?.id != s.selectedSubtitleID {
            engine.selectSubtitle(subtitle?.id)
        }
        log.info("pistes : audio=\(audio?.displayName ?? "aucune") sous-titres=\(subtitle?.displayName ?? "désactivés") (\(s.audioTracks.count) audio, \(s.subtitleTracks.count) sous-titres)")
    }

    func selectAudio(_ id: Int) {
        engine.selectAudio(id)
        if let seriesID, let track = snapshot.audioTracks.first(where: { $0.id == id }) {
            app.rememberAudio(track, seriesID: seriesID)
        }
        touch()
    }

    func selectSubtitle(_ id: Int?) {
        userChoseSubtitle = true
        engine.selectSubtitle(id)
        if let seriesID {
            app.rememberSubtitle(id.flatMap { id in snapshot.subtitleTracks.first { $0.id == id } }, seriesID: seriesID)
        }
        touch()
    }

    func adjustSubtitleDelay(by delta: TimeInterval) {
        subtitleDelay = (subtitleDelay + delta).limited(to: -30...30)
        app.settings.languages.subtitleDelay = subtitleDelay
        touch()
    }

    // MARK: Transport

    func touch() {
        lastInteraction = Date()
        stillWatching.userInteracted()
        chromeVisible = sleepFadeStart == nil
    }

    func togglePlayPause() {
        touch()
        if snapshot.phase == .playing { engine.pause() } else { engine.play() }
        publishNowPlaying(force: true)
    }

    func play() {
        touch()
        engine.play()
        publishNowPlaying(force: true)
    }

    func pause() {
        touch()
        engine.pause()
        publishNowPlaying(force: true)
    }

    var isShuttling: Bool { shuttleTask != nil }

    /// Avance / retour rapide continu (touche maintenue) : la vitesse double toutes
    /// les 1,5 s, de ×8 à ×128. La lecture reprend au point atteint au relâchement.
    func startShuttle(forward: Bool) {
        guard snapshot.duration > 0, shuttleTask == nil, !closed else { return }
        beginScrub()
        guard scrubTarget != nil else { return }
        let sign: Double = forward ? 1 : -1
        let started = Date()
        shuttleRate = 8 * sign
        shuttleTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard let self, !Task.isCancelled, let target = self.scrubTarget else { return }
                let level = min(4, Int(Date().timeIntervalSince(started) / 1.5))
                let rate = 8 * pow(2, Double(level)) * sign
                self.shuttleRate = rate
                self.scrubTarget = (target + rate * 0.1).limited(to: 0...max(0, self.snapshot.duration - 1))
                self.lastScrubActivity = Date()
                self.touch()
            }
        }
    }

    func stopShuttle(commit: Bool) {
        guard shuttleTask != nil else { return }
        endShuttle()
        if commit { commitScrub() } else { cancelScrub() }
    }

    private func endShuttle() {
        shuttleTask?.cancel()
        shuttleTask = nil
        shuttleRate = nil
    }

    private func publishNowPlaying(force: Bool = false) {
        guard let remoteCommands else { return }
        let title = context.video.map { [context.meta.name, $0.episodeCode ?? $0.title].joined(separator: " · ") } ?? context.meta.name
        remoteCommands.publish(title: title, position: snapshot.position, duration: snapshot.duration,
                               playing: snapshot.phase == .playing, force: force)
    }

    func seek(by delta: TimeInterval) {
        touch()
        let target = max(0, min(snapshot.position + delta, snapshot.duration > 0 ? snapshot.duration - 1 : .greatestFiniteMagnitude))
        seek(to: target)
    }

    func seek(to target: TimeInterval) {
        lastPosition = nil
        resume.userMoved(to: target)
        let engine = self.engine
        Task { await engine.seek(to: target) }
    }

    func beginScrub() {
        guard snapshot.duration > 0 else { return }
        touch()
        if scrubTarget == nil { scrubTarget = snapshot.position }
        scrubOrigin = scrubTarget ?? snapshot.position
        lastScrubActivity = Date()
    }

    /// `fraction` : déplacement horizontal relatif (largeur de la surface tactile = 1).
    func updateScrub(fraction: Double) {
        guard scrubTarget != nil, snapshot.duration > 0 else { return }
        let start = scrubOrigin
        // Un balayage complet couvre 10 % de la durée (au moins 2 min, au plus 10 min).
        let span = min(max(snapshot.duration * 0.10, 120), 600)
        scrubTarget = (start + fraction * span).limited(to: 0...max(0, snapshot.duration - 1))
        lastScrubActivity = Date()
        touch()
    }

    // MARK: Toucher (iPad)

    /// Appui sur la vidéo : annule la mise en veille, sinon affiche ou masque l'interface.
    func handleTap() {
        if cancelSleepFadeIfNeeded() { return }
        if chromeVisible, panel == nil, scrubTarget == nil, status == .active {
            chromeVisible = false
        } else {
            touch()
        }
    }

    /// Glissement sur la barre de progression : position absolue (0 = début, 1 = fin),
    /// validée au relâchement par `commitScrub()`.
    func scrubTouch(fraction: Double) {
        guard snapshot.duration > 0 else { return }
        touch()
        scrubTarget = fraction.limited(to: 0...1) * snapshot.duration
        lastScrubActivity = Date()
    }

    func commitScrub() {
        endShuttle()
        guard let target = scrubTarget else { return }
        scrubTarget = nil
        seek(to: target)
    }

    func cancelScrub() {
        endShuttle()
        scrubTarget = nil
    }

    // MARK: Erreurs, fin, épisode suivant

    /// La source en cours a échoué. Si rien n'a encore été affiché, essaie la suivante ;
    /// pendant le film, l'écran d'erreur laisse choisir.
    private func sourceFailed(_ message: String) {
        guard !closed else { return }
        if case .starting = status, let lateSources {
            // Lecture directe : les autres addons répondent encore, on attend leur liste avant de
            // choisir la source suivante.
            guard !waitingForLateSources else { return }
            waitingForLateSources = true
            engine.stop()
            let failed = context.source?.id
            Task { [weak self] in
                await lateSources.value
                guard let self else { return }
                self.waitingForLateSources = false
                guard self.context.source?.id == failed else { return }
                self.sourceFailed(message)
            }
            return
        }
        if case .starting = status, context.localTest == nil, let source = context.source,
           let other = fallback.next(after: source, in: context.alternatives) {
            log.warning("source en échec (\(source.addonName)) : \(message) ; essai automatique \(fallback.attempts)/\(SourceFallback.maxAttempts) → \(other.addonName)")
            engine.stop()
            context.source = other
            fallbackNotice = "La source précédente ne s'ouvre pas : essai d'une autre (\(fallback.attempts) sur \(SourceFallback.maxAttempts))"
            start()
            return
        }
        fail(fallback.attempts > 0 ? "\(message)\n\(fallback.attempts + 1) sources ont été essayées." : message)
    }

    private func fail(_ message: String) {
        guard !closed else { return }
        fallbackNotice = nil
        status = .failed((endHandled ? nil : resume.start).map { "\(message)\nLa lecture reprendra à \(TimeFormat.clock($0))." } ?? message)
        chromeVisible = true
        log.error("échec de lecture : \(message) (jalon atteint : \(milestones.highest?.label ?? "aucun"))")
        onFocusContextChange?()
    }

    private func handleEnded() {
        guard !endHandled else { return }
        // Connexion coupée ou extrait trop court : ce n'est pas la fin du film.
        guard context.localTest != nil || resume.reachedEnd(duration: snapshot.duration) else {
            recordProgress()
            sourceFailed("La source s'est interrompue avant la fin.")
            return
        }
        recordProgress()
        endHandled = true
        let next = context.localTest == nil ? NextEpisode.after(videoID: context.videoID, in: context.meta.videos) : nil
        nextEpisode = next
        upNext = nil
        if let next, sleepTimer != .endOfItem { prepareNextEpisode(next) }
        if next == nil { findSuggestion() }
        if context.localTest == nil {
            let ref = LibraryMetaRef(context.meta)
            let s = snapshot
            let videoID = context.videoID
            Task { await app.library.finishPlayback(ref, videoID: videoID, position: s.position, duration: s.duration, nextVideoID: next?.id, ended: true) }
        }
        status = .ended
        log.info("fin de lecture\(next.map { " ; épisode suivant \($0.id)" } ?? "")")
        if sleepTimer == .endOfItem || sleepFadeStart != nil {
            finishSleep()
            return
        }
        onFocusContextChange?()
        if next != nil, app.settings.playback.autoPlayNextEpisode { startCountdown() }
    }

    /// Affiche l'encart « Épisode suivant » quand le générique commence
    /// (délai réglable avant la fin du fichier), sans attendre la fin.
    private func checkUpNext(_ s: EngineSnapshot) {
        guard upNext == nil, !upNextDismissed, !endHandled, status == .active, context.localTest == nil,
              s.phase == .playing, s.duration > 120, sleepFadeStart == nil, sleepTimer != .endOfItem else { return }
        let lead = max(10, app.settings.playback.nextEpisodeLeadTime)
        // Début du générique connu (TheIntroDB) : l'encart apparaît dès qu'il commence.
        let creditsStart = skipSegments.first { $0.kind == .credits && $0.start > s.duration * 0.6 }?.start
        let reached = s.duration - s.position <= lead || creditsStart.map { s.position >= $0 } == true
        guard reached, let next = NextEpisode.after(videoID: context.videoID, in: context.meta.videos) else { return }
        nextEpisode = next
        upNext = next
        panel = nil
        log.info("encart épisode suivant (\(Int(s.duration - s.position)) s avant la fin) : \(next.id)")
        onFocusContextChange?()
        if app.settings.playback.autoPlayNextEpisode { startCountdown(seconds: 15) }
    }

    // MARK: Passer l'intro / le résumé

    private func loadSkipSegmentsIfNeeded(_ s: EngineSnapshot) {
        guard !skipLoaded, context.localTest == nil, status == .active, s.duration > 60,
              app.settings.playback.skipButtons || app.settings.playback.autoSkipIntro else { return }
        skipLoaded = true
        let client = app.skipTimes
        let videoID = context.videoID
        let type = context.meta.type
        let durationMs = Int(s.duration * 1000)
        Task { [weak self] in
            let segments = await client.segments(videoID: videoID, type: type, durationMs: durationMs)
            guard let self, !self.closed, self.context.videoID == videoID else { return }
            self.skipSegments = segments
            if !segments.isEmpty {
                self.log.info("minutages TheIntroDB : \(segments.map { "\($0.kind.rawValue) \(Int($0.start))-\($0.end.map { String(Int($0)) } ?? "fin")" }.joined(separator: ", "))")
            }
        }
    }

    private func updateSkip(_ s: EngineSnapshot) {
        guard status == .active, upNext == nil, scrubTarget == nil, s.duration > 0 else {
            if activeSkip != nil { activeSkip = nil }
            return
        }
        let isSeries = context.meta.type == ContentType.series
        let current = skipSegments.first { segment in
            // Générique de fin d'un épisode : géré par l'encart « Épisode suivant ».
            !(isSeries && segment.kind == .credits) && !skipHandled.contains(segment.start)
                && segment.contains(s.position, duration: s.duration)
        }
        if let current, app.settings.playback.autoSkipIntro, current.kind == .intro || current.kind == .recap {
            log.info("\(current.kind.rawValue) sauté automatiquement")
            skip(current, duration: s.duration, byUser: false)
            return
        }
        let visible = app.settings.playback.skipButtons ? current : nil
        if visible != activeSkip { activeSkip = visible }
    }

    /// OK pendant un passage : saute à sa fin.
    func skipActive() {
        guard let segment = activeSkip else { return }
        skip(segment, duration: snapshot.duration, byUser: true)
    }

    /// Menu pendant le bouton « Passer » : on regarde le passage, le bouton disparaît.
    func dismissSkip() {
        guard let segment = activeSkip else { return }
        skipHandled.insert(segment.start)
        activeSkip = nil
    }

    private func skip(_ segment: SkipSegment, duration: TimeInterval, byUser: Bool) {
        skipHandled.insert(segment.start)
        activeSkip = nil
        let target = min(segment.end ?? duration, max(0, duration - 0.5))
        if byUser { touch() }
        seek(to: target)
    }

    /// « Regarder le générique » : masque l'encart, la lecture continue.
    func dismissUpNext() {
        guard upNext != nil else { return }
        upNext = nil
        upNextDismissed = true
        nextCountdown = nil
        auxTask?.cancel()
        onFocusContextChange?()
    }

    /// Menu : règles dans `PlayerBackState.backAction` (testées).
    func handleBack() {
        guard !closed else { return }
        let screen: PlayerBackState.Screen = switch status {
        case .starting: .starting
        case .active: .playing
        case .noPicture, .failed, .ended: .problem
        }
        let action = PlayerBackState(
            screen: screen, stillWatchingPrompt: stillWatchingPrompt, panelOpen: panel != nil, upNextVisible: upNext != nil,
            scrubbing: scrubTarget != nil, skipVisible: activeSkip != nil, chromeVisible: chromeVisible).backAction
        // Sert à comprendre une fermeture inattendue (Réglages › Diagnostics).
        log.info("Menu : \(action.rawValue)")
        switch action {
        case .dismissStillWatching: dismissStillWatching()
        case .closePanel:
            panel = nil
            // Le bandeau reste quelques secondes : l'appui suivant le masque, sans fermer le film.
            lastInteraction = Date()
        case .dismissUpNext: dismissUpNext()
        case .cancelScrub: cancelScrub()
        case .dismissSkip: dismissSkip()
        case .hideChrome: chromeVisible = false
        case .closePlayer: close()
        }
    }

    private func startCountdown(seconds: Int = 10) {
        nextCountdown = seconds
        auxTask?.cancel()
        auxTask = Task { [weak self] in
            while let self, let n = self.nextCountdown, n > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, self.nextCountdown != nil else { return }
                self.nextCountdown = n - 1
            }
            guard let self, !Task.isCancelled, self.nextCountdown == 0 else { return }
            self.autoAdvance()
        }
    }

    func cancelCountdown() {
        nextCountdown = nil
    }

    /// « Lire » choisi par l'utilisateur : compte comme une action à la télécommande.
    func playNext() {
        stillWatching.userInteracted()
        startNextEpisode()
    }

    /// Fin du compte à rebours : enchaîne, sauf s'il faut d'abord demander
    /// « Êtes-vous toujours là ? ».
    private func autoAdvance() {
        stillWatching.limit = app.settings.playback.stillWatchingAfter
        if stillWatching.allowAutoAdvance() {
            startNextEpisode()
        } else {
            showStillWatching()
        }
    }

    /// Sources de l'épisode suivant, cherchées pendant le générique.
    nonisolated struct PreparedNext: Sendable {
        var choice: RankedSource?
        var ranked: [RankedSource]
        var sameGroup: Bool
    }

    /// Recherche les sources d'un épisode (même `bingeGroup` en priorité, comme Stremio).
    private func searchSources(for next: MetaVideo) -> Task<PreparedNext, Never> {
        let addons = app.addons
        let meta = context.meta
        let binge = context.source?.stream.behaviorHints.bingeGroup
        let server = app.settings.playback.streamingServer
        let prefs = app.settings
        let aggregator = app.aggregator
        return Task {
            var found: [RankedSource] = []
            let index = Dictionary(addons.enumerated().map { ($1.manifest.id, $0) }, uniquingKeysWith: { a, _ in a })
            for await outcome in aggregator.streams(type: meta.type, id: next.id, addons: addons) {
                for (i, stream) in (outcome.value ?? []).enumerated() {
                    found.append(SourceRanker.analyze(stream, addon: outcome.addon, addonIndex: index[outcome.addon.manifest.id] ?? 99,
                                                      indexInAddon: i, streamingServer: server))
                }
            }
            let ranker = SourceRanker(preferences: prefs.sources, preferredAudioLanguage: prefs.languages.preferredAudio)
            let choice = ranker.nextEpisodeChoice(found, bingeGroup: binge)
            let sameGroup = binge != nil && choice?.stream.behaviorHints.bingeGroup == binge
            return PreparedNext(choice: choice, ranked: ranker.rank(found), sameGroup: sameGroup)
        }
    }

    /// Lance la recherche des sources de l'épisode suivant avant la fin (générique),
    /// pour enchaîner sans attente. Une préparation de plus de 30 min est refaite
    /// (les liens de certaines sources expirent).
    private func prepareNextEpisode(_ next: MetaVideo) {
        if let current = nextPreparation, current.id == next.id, Date().timeIntervalSince(current.started) < 1800 { return }
        nextPreparation?.task.cancel()
        nextPreparation = (next.id, Date(), searchSources(for: next))
        log.info("épisode suivant \(next.episodeCode ?? next.id) : sources recherchées pendant le générique")
    }

    private func prepareNextIfNeeded(_ s: EngineSnapshot) {
        guard status == .active, context.localTest == nil, !endHandled, s.duration > 120,
              context.meta.type == ContentType.series else { return }
        let lead = max(10, app.settings.playback.nextEpisodeLeadTime)
        let creditsStart = skipSegments.first { $0.kind == .credits && $0.start > s.duration * 0.6 }?.start
        // Un peu avant l'encart « Épisode suivant » (début du générique ou délai réglé).
        let soon = s.duration - s.position <= lead + 45 || creditsStart.map { s.position >= $0 - 30 } == true
        guard soon, let next = NextEpisode.after(videoID: context.videoID, in: context.meta.videos) else { return }
        prepareNextEpisode(next)
    }

    // MARK: Après le film

    /// Dix minutes avant la fin : la proposition est prête quand le film se termine.
    private func prepareSuggestionIfNeeded(_ s: EngineSnapshot) {
        guard suggestionTask == nil, status == .active, s.duration > 600, s.duration - s.position < 600,
              NextEpisode.after(videoID: context.videoID, in: context.meta.videos) == nil else { return }
        findSuggestion()
    }

    /// Premier titre de la liste (suite de la saga, puis titres proches) que les addons proposent.
    private func findSuggestion() {
        guard suggestionTask == nil, context.localTest == nil, !app.isUITest,
              FilmographyClient.isIMDbID(context.meta.id) else { return }
        let meta = context.meta
        let app = self.app
        suggestionTask = Task { [weak self] in
            async let similar = app.similar(to: meta)
            let saga = meta.type == ContentType.movie ? await app.saga(for: meta.id) : nil
            let list = AfterFilm.suggestions(after: meta.id, saga: saga, similar: await similar, watched: app.watchedMovieIDs)
            for candidate in list.prefix(6) {
                let answer = await app.availability.check(candidate.meta, addons: app.installedAddons,
                                                          streamingServer: app.settings.playback.streamingServer,
                                                          hideCam: app.settings.sources.hideCam)
                guard let self, !self.closed, !Task.isCancelled else { return }
                guard answer == .available else { continue }
                self.suggestion = candidate
                self.log.info("après ce titre : \(candidate.meta.name) (\(candidate.reason == .similar ? "proche" : "saga"))")
                return
            }
        }
    }

    /// Ferme le lecteur, puis lance le titre proposé ou ouvre sa fiche.
    func followSuggestion(play: Bool) {
        guard let meta = suggestion?.meta else { return }
        followUp = play ? .play(meta) : .sheet(meta)
        close()
    }

    private func startNextEpisode() {
        guard let next = nextEpisode else { return }
        stillWatchingPrompt = false
        nextCountdown = nil
        upNext = nil
        let reuse = nextPreparation.flatMap { $0.id == next.id && Date().timeIntervalSince($0.started) < 1800 ? $0.task : nil }
        let preparation = reuse ?? searchSources(for: next)
        nextPreparation = nil
        status = .starting(reuse != nil ? "Ouverture de \(next.episodeCode ?? next.title)…"
                                        : "Recherche de sources pour \(next.episodeCode ?? next.title)…")
        onFocusContextChange?()
        auxTask?.cancel()
        auxTask = Task { [weak self] in
            let prepared = await preparation.value
            guard let self, !Task.isCancelled, !self.closed else { return }
            guard let choice = prepared.choice else {
                self.fail("Aucune source lisible trouvée pour l'épisode suivant.")
                return
            }
            self.log.info("épisode suivant : source \(prepared.sameGroup ? "du même groupe" : "la mieux classée")\(reuse != nil ? " (préparée pendant le générique)" : "")")
            // Passer à la suite termine l'épisode, même quitté dès le début du générique.
            self.finishCurrent(ended: true)
            // Déjà commencé un autre jour : il reprend où il en était.
            let position = await self.app.library.resumePosition(itemID: self.context.meta.id, videoID: next.id)
            guard !Task.isCancelled, !self.closed else { return }
            var ctx = self.context
            ctx.videoID = next.id
            ctx.video = next
            ctx.source = choice
            ctx.startPosition = position
            ctx.alternatives = prepared.ranked
            self.context = ctx
            self.resume = PlaybackPosition(startingAt: position)
            self.resetFallback()
            self.start()
        }
    }

    /// Change de source en conservant la position.
    func switchSource(_ source: RankedSource) {
        recordProgress()
        context.source = source
        fallback.userActed()
        fallbackNotice = nil
        log.info("changement de source → \(source.addonName)")
        start()
    }

    /// Relance avec l'autre moteur (diagnostic : HLS/MP4 avec AVPlayer).
    func retryWithOtherEngine() {
        recordProgress()
        engine.stop()
        engine = engine is SystemPlaybackEngine ? Self.makeEngine(choice: .automatic) : SystemPlaybackEngine()
        engineName = engine.displayName
        onEngineViewChange?(engine.renderView)
        fallback.userActed()
        start()
    }

    func retry() {
        fallback.userActed()
        start()
    }

    /// Nouvelle vidéo : aucun échec connu.
    private func resetFallback() {
        fallback = SourceFallback(preferredAudioLanguage: languages.preferredAudio)
        fallbackNotice = nil
    }

    /// L'utilisateur choisit de continuer malgré l'absence d'image signalée.
    func acknowledgeNoPicture() {
        guard status == .noPicture else { return }
        status = .active
        onFocusContextChange?()
    }

    // MARK: Êtes-vous toujours là ?

    private func showStillWatching() {
        log.info("« êtes-vous toujours là ? » après \(stillWatching.chained) épisodes enchaînés")
        nextCountdown = nil
        upNext = nil
        panel = nil
        engine.pause()
        stillWatchingPrompt = true
        chromeVisible = false
        // Personne ne regarde peut-être : l'Apple TV peut de nouveau se mettre en veille.
        UIApplication.shared.isIdleTimerDisabled = false
        onFocusContextChange?()
    }

    func continueWatching() {
        UIApplication.shared.isIdleTimerDisabled = true
        playNext()
    }

    /// Menu sur la question : on reste sur l'épisode en cours, sans enchaîner.
    func dismissStillWatching() {
        guard stillWatchingPrompt else { return }
        stillWatchingPrompt = false
        stillWatching.userInteracted()
        UIApplication.shared.isIdleTimerDisabled = true
        upNextDismissed = true
        if status == .active { engine.play() }
        touch()
        onFocusContextChange?()
    }

    // MARK: Minuteur de mise en veille

    var sleepTimerStatus: String? {
        SleepTimerChoice.status(sleepTimer, deadline: sleepDeadline, now: Date(), isSeries: isSeries)
    }

    var isSeries: Bool { context.meta.type == ContentType.series }

    func setSleepTimer(_ choice: SleepTimerChoice?) {
        sleepTimer = choice
        sleepDeadline = choice?.deadline(from: Date())
        resetSleepFade()
        log.info("minuteur : \(choice?.label(isSeries: isSeries) ?? "désactivé")")
        touch()
    }

    /// Toute touche pendant le fondu annule l'arrêt (et le minuteur).
    /// Renvoie `true` si l'appui a servi à cela.
    func cancelSleepFadeIfNeeded() -> Bool {
        guard sleepFadeStart != nil else { return false }
        log.info("mise en veille annulée")
        sleepTimer = nil
        sleepDeadline = nil
        resetSleepFade()
        touch()
        return true
    }

    private func resetSleepFade() {
        sleepFadeStart = nil
        sleepFade = 0
    }

    private func updateSleepTimer(now: Date, s: EngineSnapshot) {
        if let started = sleepFadeStart {
            sleepFade = min(1, now.timeIntervalSince(started) / Self.sleepFadeDuration)
            if sleepFade >= 1 { finishSleep() }
            return
        }
        // En pause aussi : l'échéance d'un minuteur à durée fixe n'attend pas la reprise.
        guard let timer = sleepTimer, status == .active, s.phase == .playing || s.phase == .paused,
              !stillWatchingPrompt else { return }
        let due: Bool
        switch timer {
        case .minutes:
            due = sleepDeadline.map { now >= $0 } ?? false
        case .endOfItem:
            let creditsStart = skipSegments.first { $0.kind == .credits }?.start
            due = SleepTimerChoice.endOfItemReached(position: s.position, duration: s.duration, creditsStart: creditsStart)
        }
        guard due else { return }
        log.info("minuteur écoulé : fondu avant l'arrêt")
        sleepFadeStart = now
        panel = nil
        upNext = nil
        nextCountdown = nil
        activeSkip = nil
        if scrubTarget != nil { cancelScrub() }
        chromeVisible = false
        onFocusContextChange?()
    }

    static let sleepFadeDuration: TimeInterval = 12

    /// Arrêt du minuteur : progression enregistrée, lecteur fermé ; l'Apple TV
    /// se met ensuite en veille selon ses propres réglages.
    private func finishSleep() {
        log.info("minuteur : lecture arrêtée")
        engine.pause()
        sleepTimer = nil
        sleepDeadline = nil
        close()
    }

    // MARK: Synchronisation des sous-titres par réplique

    var canSyncSubtitles: Bool {
        !engine.rendersSubtitlesItself && snapshot.selectedSubtitleID != nil
    }

    /// Met en pause et fige les répliques proches : l'utilisateur choisit celle
    /// qu'il vient d'entendre.
    func beginSubtitleSync() {
        guard subtitleSync == nil, let window = engine.subtitleSyncLines() else { return }
        resumeAfterSync = snapshot.phase == .playing
        if resumeAfterSync { engine.pause() }
        subtitleSync = window
        log.info("synchronisation par réplique : \(window.lines.count) répliques proposées")
        touch()
    }

    func applySubtitleSync(_ line: SubtitleSyncLine) {
        guard let window = subtitleSync else { return }
        subtitleDelay = SubtitleSync.delay(for: line, heardAt: window.now)
        app.settings.languages.subtitleDelay = subtitleDelay
        log.info(String(format: "sous-titres synchronisés : décalage %+.2f s", subtitleDelay))
        panel = nil  // referme le panneau et reprend la lecture (endSubtitleSync)
    }

    /// Fin de la synchronisation (choix fait, annulée ou panneau fermé) : reprise.
    func endSubtitleSync() {
        guard subtitleSync != nil else { return }
        subtitleSync = nil
        if resumeAfterSync, !closed { engine.play() }
        resumeAfterSync = false
        touch()
    }

    // MARK: Progression

    private func rememberStream() {
        guard !streamRemembered, let source = context.source, context.localTest == nil else { return }
        streamRemembered = true
        let videoID = context.videoID
        Task { await app.library.rememberStream(videoID: videoID, fingerprint: source.stream.fingerprint,
                                                file: source.stream.fileKey) }
    }

    /// Rien n'est écrit tant que la lecture n'a pas rejoint la position attendue, ni après la fin :
    /// la position enregistrée serait remplacée par une fausse.
    @discardableResult private func recordProgress() -> Task<Void, Never>? {
        lastRecord = Date()
        guard context.localTest == nil, !endHandled, let position = resume.recordable else { return nil }
        let duration = snapshot.duration
        let played = playedSinceRecord
        playedSinceRecord = 0
        let ref = LibraryMetaRef(context.meta)
        let videoID = context.videoID
        let videos = context.meta.videos
        return Task {
            await app.library.recordProgress(ref, videoID: videoID, position: position, duration: duration,
                                             played: played, videos: videos)
        }
    }

    /// L'app passe en arrière-plan et peut être tuée : la position exacte est écrite tout de suite.
    func savePosition() async { await recordProgress()?.value }

    /// Clôt la vidéo courante côté bibliothèque (sans arrêter le moteur).
    private func finishCurrent(ended: Bool = false) {
        guard context.localTest == nil, !endHandled else { return }
        recordProgress()
        let duration = snapshot.duration
        guard let position = resume.recordable, ended || duration > 0 else { return }
        let next = NextEpisode.after(videoID: context.videoID, in: context.meta.videos)
        let ref = LibraryMetaRef(context.meta)
        let videoID = context.videoID
        Task {
            await app.library.finishPlayback(ref, videoID: videoID, position: position, duration: duration,
                                             nextVideoID: next?.id, ended: ended)
        }
    }

    // MARK: Fermeture

    /// Le contrôleur a disparu sans que l'app l'ait demandé (tvOS).
    func closeAfterDisappearing() {
        guard !closed else { return }
        log.warning("lecteur retiré de l'écran par le système")
        close()
    }

    /// Arrête tout et libère les ressources. Idempotent.
    func close() {
        guard !closed else { return }
        finishCurrent()
        closed = true
        loadTask?.cancel()
        auxTask?.cancel()
        nextPreparation?.task.cancel()
        nextPreparation = nil
        suggestionTask?.cancel()
        ticker?.cancel()
        ticker = nil
        endShuttle()
        remoteCommands?.invalidate()
        remoteCommands = nil
        engine.stop()
        cues = []
        UIApplication.shared.isIdleTimerDisabled = false
        log.info("lecteur fermé (jalon max : \(milestones.highest?.label ?? "aucun"), blocages : \(milestones.stallCount))")
        onClose?()
    }
}

extension Comparable {
    func limited(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}
