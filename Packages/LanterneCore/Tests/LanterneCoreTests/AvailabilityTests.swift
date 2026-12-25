import Foundation
import Synchronization
import Testing
@testable import LanterneCore

@Suite("Titres réellement disponibles")
struct AvailabilityTests {
    let ready = #"{"name":"Addon 1080p","description":"Film.2026.FRENCH.1080p.WEB.mkv\n4 GB","url":"https://cdn.example/f.mkv"}"#
    let uncached = #"{"name":"[TB⬇️] Addon 1080p","description":"Film.2026.FRENCH.1080p.WEB.mkv","url":"https://cdn.example/f.mkv"}"#
    let message = #"{"name":"Lumio","description":"3 sources trouvées, aucune prête chez TorBox","url":"https://lumio.example/message.mp4"}"#
    let torrent = #"{"name":"Torrent 1080p","description":"Film.1080p.mkv","infoHash":"0123456789abcdef0123456789abcdef01234567"}"#

    let first = makeAddon(id: "un", host: "un.example", resources: [ManifestResource(name: "stream")])
    let second = makeAddon(id: "deux", host: "deux.example", resources: [ManifestResource(name: "stream")])
    let metas = makeAddon(id: "fiches", host: "fiches.example", resources: [ManifestResource(name: "meta")])

    /// Réponses par « hôte/identifiant de vidéo » ; `nil` = panne de l'addon.
    func client(_ streams: [String: String?], meta: String = "{}") -> MockHTTPClient {
        MockHTTPClient { request in
            let url = request.url
            if url.path.contains("/meta/") { return MockHTTPClient.json(Data(meta.utf8), url: url) }
            let id = url.deletingPathExtension().lastPathComponent
            guard let body = streams["\(url.host ?? "")/\(id)"] else { return MockHTTPClient.json(Data(#"{"streams":[]}"#.utf8), url: url) }
            guard let body else { throw NetworkError.timeout }
            return MockHTTPClient.json(Data("{\"streams\":[\(body)]}".utf8), url: url)
        }
    }

    func checker(_ http: MockHTTPClient, store: any KeyValueStore = InMemoryStore()) -> AvailabilityChecker {
        AvailabilityChecker(aggregator: AddonAggregator(client: AddonClient(http: http)), store: store)
    }

    let film = MetaItem(id: "tt0000001", type: ContentType.movie, name: "Film")

    @Test func onlyAReadyPlayableSourceCounts() async {
        for (body, expected) in [(ready, Availability.available), (uncached, .unavailable), (message, .unavailable), (torrent, .unavailable)] {
            let result = await checker(client(["un.example/tt0000001": body])).check(film, addons: [first, second])
            #expect(result == expected, "\(body)")
        }
        #expect(await checker(client(["un.example/tt0000001": message, "deux.example/tt0000001": ready]))
            .check(film, addons: [first, second]) == .available)
    }

    @Test func anAddonOutageIsNotAnAnswer() async {
        let down: [String: String?] = ["un.example/tt0000001": nil]
        #expect(await checker(client(down)).check(film, addons: [first, second]) == .unknown)
        #expect(await checker(client(down.merging(["deux.example/tt0000001": ready]) { a, _ in a }))
            .check(film, addons: [first, second]) == .available)
    }

    @Test func seriesAreCheckedOnTheirLatestEpisodeThenTheFirst() async {
        let meta = #"{"meta":{"id":"tt9","type":"series","name":"Série","videos":[{"id":"tt9:0:1","season":0,"episode":1,"released":"2020-01-01T00:00:00Z"},{"id":"tt9:1:1","season":1,"episode":1,"released":"2020-01-01T00:00:00Z"},{"id":"tt9:2:1","season":2,"episode":1,"released":"2021-01-01T00:00:00Z"},{"id":"tt9:2:2","season":2,"episode":2,"released":"2999-01-01T00:00:00Z"}]}}"#
        let series = MetaItem(id: "tt9", type: ContentType.series, name: "Série")
        let latest = client(["un.example/tt9:2:1": ready], meta: meta)
        #expect(await checker(latest).check(series, addons: [metas, first]) == .available)
        #expect(!latest.requests.contains { $0.url.absoluteString.contains("tt9:1:1") || $0.url.absoluteString.contains("tt9%3A1%3A1") })
        #expect(await checker(client(["un.example/tt9:1:1": ready], meta: meta)).check(series, addons: [metas, first]) == .available)
        #expect(await checker(client([:], meta: meta)).check(series, addons: [metas, first]) == .unavailable)
        // Sans fiche, donc sans épisodes à ouvrir : rien à proposer.
        #expect(await checker(client(["un.example/tt9:1:1": ready])).check(series, addons: [first]) == .unavailable)
    }

    @Test func answersAreRememberedForAWhileAndForTheseAddons() async {
        let store = InMemoryStore()
        let http = client(["un.example/tt0000001": ready])
        let now = Date()
        _ = await checker(http, store: store).check(film, addons: [first], now: now)
        #expect(http.requestCount == 1)
        let relaunched = checker(http, store: store)
        #expect(await relaunched.check(film, addons: [first], now: now.addingTimeInterval(3600)) == .available)
        #expect(http.requestCount == 1)
        #expect(await relaunched.check(film, addons: [second], now: now) == .unavailable)
        #expect(http.requestCount == 2)
        #expect(await checker(http, store: store).check(film, addons: [first], now: now.addingTimeInterval(2 * 86_400)) == .available)
        #expect(http.requestCount == 3)
        // L'adresse des addons contient des clés : elle n'est jamais écrite.
        let saved = String(decoding: store.data(forKey: AvailabilityChecker.storeKey) ?? Data(), as: UTF8.self)
        #expect(!saved.isEmpty && !saved.contains("example"))
    }
}
