import Foundation
import Testing
@testable import LanterneCore

private let addon = AddonDescriptor(transportURL: URL(string: "https://addon.example/manifest.json")!,
                                    manifest: makeManifest(id: "flux", resources: [ManifestResource(name: "stream")]))

private func source(_ text: String, url: String = "https://cdn.example/a.mkv", filename: String? = nil, size: Int64? = nil,
                    index: Int = 0) -> RankedSource {
    let stream = StreamItem(source: .url(URL(string: url)!), name: nil, description: text,
                            behaviorHints: StreamBehaviorHints(filename: filename, videoSize: size))
    return SourceRanker.analyze(stream, addon: addon, addonIndex: 0, indexInAddon: index, streamingServer: nil)
}

// MARK: - Reprise en un clic

@Suite("Lecture directe")
struct DirectChoiceTests {
    private let good = source("Film.2026.1080p.WEB-DL.H264.AAC.VFF", url: "https://cdn.example/1080.mkv", index: 0)
    private let best = source("Film.2026.2160p.WEB-DL.HEVC.VFF", url: "https://cdn.example/2160.mkv", index: 1)

    private func ranker(previous: String?) -> SourceRanker {
        SourceRanker(preferences: SourcePreferences(), previouslyUsedFingerprint: previous)
    }

    @Test func previousSourceStartsWithoutWaitingForTheOtherAddons() {
        let r = ranker(previous: good.stream.fingerprint)
        #expect(r.directChoice([good, best], previousFile: nil, finished: false, waited: 0)?.id == good.id)
    }

    @Test func waitsForEveryAddonWhenThePreviousSourceIsMissing() {
        let r = ranker(previous: "url:https://cdn.example/expire.mkv")
        #expect(r.directChoice([good, best], previousFile: nil, finished: false, waited: 2) == nil)
        #expect(r.directChoice([good, best], previousFile: nil, finished: true, waited: 2)?.id == best.id)
    }

    @Test func aSlowAddonDoesNotHoldEverythingUp() {
        let r = ranker(previous: nil)
        #expect(r.directChoice([good], previousFile: nil, finished: false, waited: SourceRanker.directPatience)?.id == good.id)
        #expect(r.directChoice([], previousFile: nil, finished: false, waited: 60) == nil)
    }

    @Test func sameFileBehindANewLinkIsStillThePreviousSource() {
        // Un lien de débrideur change à chaque recherche ; le fichier, lui, reste le même.
        let renewed = source("Film.2026.1080p.VFF", url: "https://cdn.example/jeton-2", filename: "Film.2026.1080p.VFF.mkv", size: 4_000)
        let r = ranker(previous: "url:https://cdn.example/jeton-1")
        #expect(renewed.stream.fileKey == "Film.2026.1080p.VFF.mkv|4000")
        #expect(r.directChoice([best, renewed], previousFile: renewed.stream.fileKey, finished: false, waited: 0)?.id == renewed.id)
    }

    @Test func aPreviousSourceNowOutOfCacheIsNotLaunched() {
        let uncached = source("[AD download] Film.2026.2160p.HEVC.VFF", url: "https://cdn.example/lent.mkv")
        let r = ranker(previous: uncached.stream.fingerprint)
        #expect(r.directChoice([uncached, good], previousFile: nil, finished: false, waited: 0) == nil)
        #expect(r.directChoice([uncached, good], previousFile: nil, finished: true, waited: 0)?.id == good.id)
    }

    @Test func fileKeyNeedsAFileName() {
        #expect(source("Film.2026.1080p").stream.fileKey == nil)
    }

    @Test func theFileOfTheLastSourceSurvivesARestart() async {
        let mirror = InMemoryStore()
        let store = LibraryStore(file: InMemoryStore(), mirror: mirror, saveDelay: 60)
        await store.rememberStream(videoID: "tt1", fingerprint: "url:https://cdn.example/x", file: "Film.mkv|4000")
        await store.flush()
        let restored = LibraryStore(file: InMemoryStore(), mirror: mirror, saveDelay: 60)
        #expect(await restored.lastStreamFile(videoID: "tt1") == "Film.mkv|4000")
        // Source suivante sans nom de fichier : l'ancien ne doit pas rester associé.
        await restored.rememberStream(videoID: "tt1", fingerprint: "url:https://cdn.example/y")
        #expect(await restored.lastStreamFile(videoID: "tt1") == nil)
    }

    @Test func sourcesRememberedByOlderVersionsAreKept() async {
        let mirror = InMemoryStore()
        mirror.set(Data(#"{"map":{"tt1":"url:https://cdn.example/x"},"order":["tt1"]}"#.utf8), forKey: LibraryStore.streamsKey)
        let store = LibraryStore(file: InMemoryStore(), mirror: mirror, saveDelay: 60)
        #expect(await store.lastStreamFingerprint(videoID: "tt1") == "url:https://cdn.example/x")
        #expect(await store.lastStreamFile(videoID: "tt1") == nil)
    }
}

// MARK: - Écran Sources

@Suite("Libellé d'une source")
struct SourceHeadlineTests {
    private func headline(_ text: String) -> String? { source(text).headline }

    @Test func saysDefinitionLanguageAndPicture() {
        #expect(headline("Film.2026.2160p.WEB-DL.DV.HDR10.HEVC.VFF") == "4K · VF · Dolby Vision")
        #expect(headline("Film.2026.1080p.BluRay.x264.TRUEFRENCH") == "1080p · VF")
        #expect(headline("Film.2026.2160p.HDR10+.HEVC.VFQ") == "4K · VF québécoise · HDR10+")
    }

    @Test func distinguishesMultiAudioSubtitledAndForeign() {
        #expect(headline("Film.2026.1080p.MULTi.VFF.x264") == "1080p · VF + VO")
        #expect(headline("Film.2026.1080p.MULTi.x264") == "1080p · Plusieurs langues")
        #expect(headline("Film.2026.720p.VOSTFR") == "720p · VOSTFR")
        #expect(headline("Film.2026.1080p.English") == "1080p · Anglais")
        #expect(headline("Film.2026.1080p.x264") == "1080p")
    }

    @Test func nothingIsInventedWhenNothingIsAnnounced() {
        #expect(headline("Aucune source prête pour ce film") == nil)
    }

    @Test func detailsGiveEachInformationOnce() {
        let s = source("Film.2026.2160p.REMUX.HEVC.TrueHD.Atmos.7.1.VFF\n💾 54.2 GB 👤 31")
        #expect(s.details.prefix(4) == ["REMUX", "HEVC", "TrueHD Atmos 7.1", s.traits.sizeLabel ?? ""])
        #expect(s.details.filter { $0 == s.traits.sizeLabel }.count == 1)
    }

    @Test func fileNameIsKeptWithoutTheSymbolsAlreadyShownElsewhere() {
        #expect(source("Film.2026.1080p.VFF 💾 4 GB 👤 12").technicalName == "Film.2026.1080p.VFF")
        #expect(source("Frenchio 1080p", filename: "Film.2026.1080p.mkv").technicalName == "Film.2026.1080p.mkv")
    }
}

// MARK: - Tri de Ma liste

@Suite("Tri de Ma liste")
struct LibrarySortTests {
    private let items = ["tt1", "tt2", "tt3", "tt4"].map { LibraryItem(id: $0, type: "movie", name: $0) }
    private let details: [String: MetaItem] = [
        "tt1": MetaItem(id: "tt1", type: "movie", name: "A", runtime: "2h10min", imdbRating: "6.9"),
        "tt2": MetaItem(id: "tt2", type: "movie", name: "B", runtime: "88 min", imdbRating: "8.1"),
        "tt3": MetaItem(id: "tt3", type: "movie", name: "C"),
        "tt4": MetaItem(id: "tt4", type: "movie", name: "D", runtime: "95 min", imdbRating: "8.1"),
    ]

    @Test func recentKeepsTheOrderOfTheList() {
        #expect(LibrarySort.recent.apply(to: items, details: details).map(\.id) == ["tt1", "tt2", "tt3", "tt4"])
    }

    @Test func ratingPutsTheBestFirstAndUnknownLast() {
        #expect(LibrarySort.rating.apply(to: items, details: details).map(\.id) == ["tt2", "tt4", "tt1", "tt3"])
    }

    @Test func durationPutsTheShortestFirstAndUnknownLast() {
        #expect(LibrarySort.duration.apply(to: items, details: details).map(\.id) == ["tt2", "tt4", "tt1", "tt3"])
    }
}

// MARK: - Fin de film

@Suite("Après le film")
struct AfterFilmTests {
    private let saga = Saga(name: "Matrix", wikidataID: "", parts: [
        SagaPart(imdbID: "tt0133093", title: "Matrix", year: 1999, ordinal: nil, isSeries: false),
        SagaPart(imdbID: "tt0234215", title: "Matrix Reloaded", year: 2003, ordinal: nil, isSeries: false),
        SagaPart(imdbID: "tt0242653", title: "Matrix Revolutions", year: 2003, ordinal: nil, isSeries: false),
    ])
    private let similar = [
        DiscoveryItem(imdbID: "tt0234215", type: "movie", title: "Matrix Reloaded", year: 2003, poster: nil, background: nil),
        DiscoveryItem(imdbID: "tt0083658", type: "movie", title: "Blade Runner", year: 1982, poster: nil, background: nil),
        DiscoveryItem(imdbID: "tt1375666", type: "movie", title: "Inception", year: 2010, poster: nil, background: nil),
    ]

    @Test func nextFilmOfTheSagaComesFirst() {
        let list = AfterFilm.suggestions(after: "tt0133093", saga: saga, similar: similar, watched: [])
        #expect(list.map(\.meta.id) == ["tt0234215", "tt0083658", "tt1375666"])
        #expect(list.first?.reason == .saga("Matrix"))
        #expect(list.last?.reason == .similar)
    }

    @Test func filmsAlreadySeenAreSkipped() {
        let list = AfterFilm.suggestions(after: "tt0133093", saga: saga, similar: similar, watched: ["tt0234215", "tt0083658"])
        #expect(list.map(\.meta.id) == ["tt0242653", "tt1375666"])
    }

    @Test func lastFilmOfTheSagaFallsBackToSimilarTitles() {
        let list = AfterFilm.suggestions(after: "tt0242653", saga: saga, similar: Array(similar.dropFirst()), watched: [])
        #expect(list.map(\.meta.id) == ["tt0083658", "tt1375666"])
        #expect(AfterFilm.suggestions(after: "tt9", saga: nil, similar: [], watched: []).isEmpty)
    }
}

// MARK: - Distribution avec photos

@Suite("Distribution")
struct CastTests {
    private let server = URL(string: "http://nas.local:8787")!

    @Test func readsPeopleSentByTheNAS() async {
        let body = Data("""
        {"items":[{"name":"Lana Wachowski","role":"director","photo":"https://image.tmdb.org/t/p/w185/lana.jpg"},
                  {"name":"Keanu Reeves","role":"cast","character":"Neo","photo":"https://evil.example/x.jpg"},
                  {"name":"","role":"cast"},{"name":"Inconnu","role":"cascadeur"}]}
        """.utf8)
        let http = MockHTTPClient { request in MockHTTPClient.json(body, url: request.url) }
        let client = DiscoveryClient(http: http)
        let people = await client.credits(server: server, id: "tt0133093", type: "movie")
        #expect(people.map(\.name) == ["Lana Wachowski", "Keanu Reeves"])
        #expect(people[0].role == .director)
        #expect(people[0].photo?.absoluteString == "https://image.tmdb.org/t/p/w185/lana.jpg")
        #expect(people[1].character == "Neo")
        #expect(people[1].photo == nil, "image hors TMDB refusée")
        #expect(http.requests.first?.url.absoluteString == "http://nas.local:8787/tmdb/credits/tt0133093.json?type=movie")
        _ = await client.credits(server: server, id: "tt0133093", type: "movie")
        #expect(http.requestCount == 1, "réponse gardée")
    }

    @Test func olderNASGivesNobody() async {
        let http = MockHTTPClient { HTTPResponse(status: 404, data: Data(), url: $0.url) }
        #expect(await DiscoveryClient(http: http).credits(server: server, id: "tt0133093", type: "movie").isEmpty)
    }

    @Test func namesOfTheSheetAreUsedWithoutTheNAS() {
        let meta = MetaItem(id: "tt1", type: "movie", name: "Film", cast: ["Léa Martin", "Hugo Bernard"], directors: ["Claire Lefèvre"])
        let people = CastMember.fallback(from: meta)
        #expect(people.map(\.name) == ["Claire Lefèvre", "Léa Martin", "Hugo Bernard"])
        #expect(people.map(\.role) == [.director, .cast, .cast])
        #expect(people[0].initials == "CL")
        #expect(CastMember(name: "Cher", role: .cast).initials == "C")
    }
}

// MARK: - Que lire, et durée lisible

@Suite("Vidéo à lire")
struct PlayTargetTests {
    private func video(_ s: Int, _ e: Int) -> MetaVideo {
        MetaVideo(id: "tt1:\(s):\(e)", title: "E\(e)", released: Date(timeIntervalSince1970: 0), season: s, episode: e)
    }

    @Test func aFilmIsItsOwnVideo() {
        let film = MetaItem(id: "tt9", type: "movie", name: "Film")
        #expect(NextEpisode.playTarget(meta: film, item: nil, watched: []) == PlayTarget(videoID: "tt9", video: nil))
    }

    @Test func aSeriesStartsAtTheFirstUnseenEpisode() {
        let series = MetaItem(id: "tt1", type: "series", name: "Série", videos: [video(1, 1), video(1, 2)])
        #expect(NextEpisode.playTarget(meta: series, item: nil, watched: ["tt1:1:1"])?.videoID == "tt1:1:2")
    }

    @Test func aSeriesWithoutEpisodesCannotBePlayed() {
        #expect(NextEpisode.playTarget(meta: MetaItem(id: "tt1", type: "series", name: "Série"), item: nil, watched: []) == nil)
    }

    @Test func durationIsWrittenTheFrenchWay() {
        func label(_ raw: String?) -> String? { MetaItem(id: "tt1", type: "movie", name: "F", runtime: raw).runtimeLabel }
        #expect(label("2h12min") == "2 h 12")
        #expect(label("125 min") == "2 h 05")
        #expect(label("2h") == "2 h")
        #expect(label("45 min") == "45 min")
        #expect(label(nil) == nil)
        #expect(label("inconnue") == "inconnue", "texte libre gardé tel quel")
    }
}
