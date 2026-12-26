import Foundation
import Testing
@testable import LanterneCore

/// Position gardée par le lecteur, quoi que fassent la source et le moteur.
@Suite("Reprise : pendant la lecture")
struct PlaybackPositionTests {
    private let film: TimeInterval = 7200

    /// Lecture continue de `seconds` à partir de `from`, relevée quatre fois par seconde.
    @discardableResult
    private func play(_ p: inout PlaybackPosition, from: TimeInterval, seconds: TimeInterval, duration: TimeInterval = 7200) -> [PlaybackPosition.Advice] {
        stride(from: 0, through: seconds, by: 0.25).compactMap {
            let advice = p.observe(from + $0, duration: duration, playing: true, elapsed: 0.25)
            return advice == .none ? nil : advice
        }
    }

    @Test func anotherSourceStartsWhereTheFilmWasLeft() {
        var p = PlaybackPosition()
        #expect(p.start == nil)
        play(&p, from: 0.25, seconds: 2400)
        p.reopen()
        #expect(p.start == 2400.25)
    }

    @Test func aSecondChangeBeforeTheFirstOpensKeepsThePosition() {
        var p = PlaybackPosition(startingAt: 2400)
        play(&p, from: 2400, seconds: 60)
        p.reopen()
        // La nouvelle source n'a encore rien montré : le moteur est à zéro.
        _ = p.observe(0, duration: 0, playing: false, elapsed: 0.25)
        p.reopen()
        #expect(p.start == 2460)
    }

    @Test func nothingIsRecordedUntilThePositionIsReached() {
        var p = PlaybackPosition(startingAt: 2400)
        #expect(p.recordable == nil)
        _ = p.observe(0.3, duration: film, playing: false, elapsed: 0.25)
        #expect(p.recordable == nil, "écraserait la position enregistrée")
        _ = p.observe(2392, duration: film, playing: true, elapsed: 0.25)
        #expect(p.recordable == 2392, "image clé la plus proche")
    }

    @Test func aSourceThatStartsAtZeroIsMovedToThePosition() {
        var p = PlaybackPosition(startingAt: 2400)
        #expect(play(&p, from: 0.25, seconds: 3.5) == [.seek(2400)])
        #expect(p.recordable == nil)
        #expect(play(&p, from: 2400, seconds: 10).isEmpty)
        #expect(p.recordable == 2410)
    }

    @Test func aSourceThatCannotMoveNeverErasesThePosition() {
        var p = PlaybackPosition(startingAt: 2400)
        #expect(play(&p, from: 0.25, seconds: 600) == [.seek(2400), .seek(2400), .unreachable(2400)], "signalé une seule fois")
        #expect(p.recordable == nil)
        #expect(p.start == 2400, "la source suivante reprend au bon endroit")
        play(&p, from: 600, seconds: 1800)
        #expect(p.recordable == 2400, "rattrapée en regardant")
    }

    @Test func aSourceThatSnapsBackIsNotChasedForever() {
        var p = PlaybackPosition(startingAt: 2400)
        var advice: [PlaybackPosition.Advice] = []
        for _ in 0..<6 {
            advice += play(&p, from: 0.25, seconds: 4)
            advice += play(&p, from: 2400, seconds: 0)
        }
        #expect(advice == [.seek(2400), .seek(2400), .unreachable(2400)])
    }

    @Test func aRepairLongAfterTheOpeningIsStillPossible() {
        var p = PlaybackPosition(startingAt: 2400)
        for from in [2400.0, 2600, 2800, 3000] {
            #expect(play(&p, from: from, seconds: 200).isEmpty)
            #expect(play(&p, from: 1, seconds: 3.5) == [.seek(from + 200)])
        }
    }

    @Test func aShortErrorClipIsNotTheFilm() {
        var p = PlaybackPosition(startingAt: 2400)
        #expect(play(&p, from: 0.25, seconds: 29, duration: 30) == [.unreachable(2400)], "aucun saut au-delà de la fin")
        #expect(p.recordable == nil)
        #expect(!p.reachedEnd(duration: 30))
        #expect(p.start == 2400)
    }

    @Test func rewindingIsRespected() {
        var p = PlaybackPosition(startingAt: 3000)
        play(&p, from: 3000, seconds: 20)
        p.userMoved(to: 100)
        #expect(p.start == 100)
        // Le moteur annonce encore l'ancienne position un court moment.
        #expect(play(&p, from: 3020, seconds: 1).isEmpty)
        #expect(p.recordable == 100)
        #expect(play(&p, from: 100, seconds: 60).isEmpty)
        #expect(p.recordable == 160)
    }

    @Test func aSlowRewindIsRespectedToo() {
        var p = PlaybackPosition(startingAt: 3000)
        play(&p, from: 3000, seconds: 20)
        p.userMoved(to: 100)
        #expect(play(&p, from: 3020, seconds: 25).isEmpty)
        #expect(play(&p, from: 100, seconds: 30).isEmpty)
        #expect(p.recordable == 130)
    }

    @Test func quickBackwardPressesAreNotAnAccident() {
        var p = PlaybackPosition()
        play(&p, from: 0.25, seconds: 1000)
        for target in stride(from: 990.0, through: 900, by: -10) {
            p.userMoved(to: target)
            #expect(play(&p, from: 1000, seconds: 0.25).isEmpty)
        }
        #expect(play(&p, from: 900, seconds: 40).isEmpty)
        #expect(p.recordable == 940)
    }

    @Test func backToTheVeryBeginningStaysThere() {
        var p = PlaybackPosition(startingAt: 3000)
        play(&p, from: 3000, seconds: 5)
        p.userMoved(to: 0)
        play(&p, from: 0.25, seconds: 2)
        p.reopen()
        #expect(p.start == nil)
    }

    @Test func anUnexpectedFallIsRepaired() {
        var p = PlaybackPosition(startingAt: 3000)
        play(&p, from: 3000, seconds: 20)
        #expect(play(&p, from: 0.5, seconds: 4) == [.seek(3020)], "par exemple après un rechargement du moteur")
        #expect(p.recordable == nil)
        play(&p, from: 3020, seconds: 5)
        #expect(p.recordable == 3025)
    }

    @Test func movingDuringTheRepairWins() {
        var p = PlaybackPosition(startingAt: 3000)
        play(&p, from: 0.25, seconds: 1)
        p.userMoved(to: 600)
        #expect(play(&p, from: 600, seconds: 20).isEmpty)
        #expect(p.recordable == 620)
    }

    @Test func liveChannelsAreLeftAlone() {
        var p = PlaybackPosition()
        #expect(play(&p, from: 5000, seconds: 5, duration: 0).isEmpty)
        #expect(play(&p, from: 10, seconds: 10, duration: 0).isEmpty)
    }

    @Test func aCutIsNotTheEnd() {
        var p = PlaybackPosition(startingAt: 2400)
        play(&p, from: 2400, seconds: 60)
        #expect(!p.reachedEnd(duration: film))
        play(&p, from: 7100, seconds: 95)
        #expect(p.reachedEnd(duration: film))
        #expect(p.reachedEnd(duration: 0), "durée inconnue : on croit le moteur")
    }
}

/// Position enregistrée : une par vidéo, retrouvée quel que soit le chemin.
@Suite("Reprise : bibliothèque")
struct ResumeLibraryTests {
    private let film = LibraryMetaRef(id: "tt0111161", type: "movie", name: "Film")
    private let show = LibraryMetaRef(id: "tt0944947", type: "series", name: "Série")
    private let e3 = "tt0944947:1:3", e4 = "tt0944947:1:4"

    private func makeStore(file: InMemoryStore = InMemoryStore(), mirror: InMemoryStore = InMemoryStore()) -> LibraryStore {
        LibraryStore(file: file, mirror: mirror, saveDelay: 0.05)
    }

    @Test func anEpisodeLeftHalfwayIsKeptWhenAnotherIsStarted() async {
        let store = makeStore()
        await store.recordProgress(show, videoID: e3, position: 1500, duration: 3400, played: 60)
        await store.recordProgress(show, videoID: e4, position: 300, duration: 3400, played: 60)
        #expect(await store.resumePosition(itemID: show.id, videoID: e3) == 1500)
        #expect(await store.resumePosition(itemID: show.id, videoID: e4) == 300)
        let progress = await store.progress(itemID: show.id)
        #expect(Set(progress.keys) == [e3, e4])
        #expect(abs((progress[e3] ?? 0) - 1500.0 / 3400) < 0.001)
    }

    @Test func theNextEpisodeAlreadyStartedIsResumed() async {
        let store = makeStore()
        await store.recordProgress(show, videoID: e4, position: 900, duration: 3400, played: 60)
        await store.recordProgress(show, videoID: e3, position: 3350, duration: 3400, played: 60)
        await store.finishPlayback(show, videoID: e3, position: 3350, duration: 3400, nextVideoID: e4, ended: false)
        #expect(await store.resumePosition(itemID: show.id, videoID: e4) == 900)
        #expect(await store.resumePosition(itemID: show.id, videoID: e3) == nil, "terminé")
    }

    @Test func positionFromAnotherDeviceSurvivesAnotherEpisode() async {
        let store = makeStore()
        var remote = LibraryItem(id: show.id, type: "series", name: "Série", mtime: Date())
        remote.state.videoID = e3
        remote.state.timeOffset = 1_500_000
        remote.state.duration = 3_400_000
        await store.merge(remote: [remote])
        await store.recordProgress(show, videoID: e4, position: 30, duration: 3400, played: 10)
        #expect(await store.resumePosition(itemID: show.id, videoID: e3) == 1500)
    }

    /// Commencé ici, avancé sur l'iPad, puis un autre épisode lancé ici.
    @Test func theMostRecentPositionOfAnEpisodeWins() async {
        let store = makeStore()
        let monday = Date(timeIntervalSince1970: 1_800_000_000), tuesday = monday.addingTimeInterval(86_400)
        await store.recordProgress(show, videoID: e3, position: 600, duration: 3400, played: 60, now: monday)
        var remote = LibraryItem(id: show.id, type: "series", name: "Série", mtime: tuesday)
        remote.state.videoID = e3
        remote.state.timeOffset = 1_800_000
        remote.state.duration = 3_400_000
        remote.state.lastWatched = tuesday
        await store.merge(remote: [remote])
        #expect(await store.resumePosition(itemID: show.id, videoID: e3) == 1800)
        await store.recordProgress(show, videoID: e4, position: 30, duration: 3400, played: 10, now: tuesday.addingTimeInterval(3600))
        #expect(await store.resumePosition(itemID: show.id, videoID: e3) == 1800)
    }

    @Test func aFilmHasOnePositionWhateverItsVideoID() async {
        let store = makeStore()
        await store.recordProgress(film, videoID: film.id, position: 2400, duration: 7200, played: 60)
        #expect(await store.resumePosition(itemID: film.id, videoID: "autre-identifiant") == 2400)
    }

    @Test func aLongFilmLeftFifteenMinutesBeforeTheEndIsNotFinished() async {
        let store = makeStore()
        let long: TimeInterval = 3 * 3600
        await store.recordProgress(film, videoID: film.id, position: long - 900, duration: long, played: 60)
        await store.finishPlayback(film, videoID: film.id, position: long - 900, duration: long, nextVideoID: nil, ended: false)
        #expect(await store.resumePosition(itemID: film.id, videoID: film.id) == long - 900)
        #expect(await store.item(film.id)?.isInContinueWatching == true)
        await store.finishPlayback(film, videoID: film.id, position: long - 300, duration: long, nextVideoID: nil, ended: false)
        #expect(await store.resumePosition(itemID: film.id, videoID: film.id) == nil)
    }

    /// « Reprendre depuis le début », puis une autre source de la même liste.
    @Test func fromTheBeginningOnlyCountsWhatWasWatchedSince() async {
        let store = makeStore()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        await store.recordProgress(film, videoID: film.id, position: 3000, duration: 7200, played: 60, now: start)
        let opened = start.addingTimeInterval(60)
        #expect(await store.resumePosition(itemID: film.id, videoID: film.id, recordedAfter: opened) == nil)
        await store.recordProgress(film, videoID: film.id, position: 700, duration: 7200, played: 60, now: opened.addingTimeInterval(700))
        #expect(await store.resumePosition(itemID: film.id, videoID: film.id, recordedAfter: opened) == 700)
    }

    @Test func watchedOrDismissedStartsAgainFromTheBeginning() async {
        let store = makeStore()
        await store.recordProgress(film, videoID: film.id, position: 2400, duration: 7200, played: 60)
        await store.dismissFromContinueWatching(film.id)
        #expect(await store.resumePosition(itemID: film.id, videoID: film.id) == nil)
        await store.recordProgress(film, videoID: film.id, position: 2400, duration: 7200, played: 60)
        await store.markWatched(film, watched: true)
        #expect(await store.resumePosition(itemID: film.id, videoID: film.id) == nil)
        await store.recordProgress(show, videoID: e3, position: 1500, duration: 3400, played: 60)
        await store.recordProgress(show, videoID: e4, position: 300, duration: 3400, played: 60)
        await store.setEpisodeWatched(show, videoID: e3, watched: true, videos: [])
        #expect(await store.resumePosition(itemID: show.id, videoID: e3) == nil)
    }

    @Test func liveChannelsAreNeverResumed() async {
        let store = makeStore()
        let channel = LibraryMetaRef(id: "tv:1", type: "tv", name: "Chaîne")
        await store.recordProgress(channel, videoID: channel.id, position: 900, duration: 0, played: 60)
        #expect(await store.resumePosition(itemID: channel.id, videoID: channel.id) == nil)
    }

    @Test func everyPositionSurvivesACachePurge() async {
        let file = InMemoryStore(), mirror = InMemoryStore()
        let store = makeStore(file: file, mirror: mirror)
        await store.recordProgress(show, videoID: e3, position: 1500, duration: 3400, played: 60)
        await store.recordProgress(show, videoID: e4, position: 300, duration: 3400, played: 60)
        await store.flush()
        file.set(nil, forKey: LibraryStore.fileKey)
        let restored = makeStore(file: file, mirror: mirror)
        #expect(await restored.resumePosition(itemID: show.id, videoID: e3) == 1500)
        #expect(await restored.resumePosition(itemID: show.id, videoID: e4) == 300)
    }
}
