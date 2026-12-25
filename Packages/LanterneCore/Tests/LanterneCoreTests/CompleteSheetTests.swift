import Foundation
import Testing
@testable import LanterneCore

/// « Primetime » (build 112) : titre affiché sans résumé ni logo, alors qu'ils existent ailleurs.
@Suite("Fiches complètes")
struct CompleteSheetTests {
    static let nas = URL(string: "http://192.168.1.20:8787")!
    static let logo = "https://images.metahub.space/logo/medium/tt34206385/img"
    static let preview = MetaItem(id: "tt34206385", type: "movie", name: "Primetime", releaseInfo: "2026")

    /// Réponses par serveur ; `nil` : erreur HTTP 500 ; serveur absent de la table : jamais de réponse.
    static func http(_ answers: [String: String?]) -> MockHTTPClient {
        MockHTTPClient { request in
            guard let answer = answers[request.url.host() ?? ""] else {
                try await Task.sleep(nanoseconds: 60_000_000_000)
                throw NetworkError.timeout
            }
            guard let json = answer else { return HTTPResponse(status: 500, data: Data(), url: request.url) }
            if json == "404" { return HTTPResponse(status: 404, data: Data(), url: request.url) }
            return MockHTTPClient.json(Data(json.utf8), url: request.url)
        }
    }

    static func loader(_ http: MockHTTPClient, hosts: [String], server: URL? = nil) -> SheetLoader {
        let addons = hosts.map { makeAddon(id: $0, host: $0, resources: [ManifestResource(name: "meta", types: ["movie"], idPrefixes: ["tt"])]) }
        return SheetLoader(aggregator: AddonAggregator(client: AddonClient(http: http)), addons: addons,
                           discovery: DiscoveryClient(http: http), server: server, patience: 0.4)
    }

    static func meta(_ fields: String) -> String {
        #"{"meta": {"id": "tt34206385", "type": "movie", "name": "Primetime"\#(fields.isEmpty ? "" : ", " + fields)}}"#
    }

    @Test func poorFirstAnswerIsCompletedByTheNextAddon() async throws {
        let http = Self.http(["pauvre.test": Self.meta(#""runtime": "101 min""#),
                              "complet.test": Self.meta(#""runtime": "99 min", "description": "En 2006…", "logo": "\#(Self.logo)""#)])
        let sheet = try #require(await Self.loader(http, hosts: ["pauvre.test", "complet.test"]).sheet(for: Self.preview, within: 3))
        #expect(sheet.runtime == "101 min")   // la première fiche garde la main
        #expect(sheet.description == "En 2006…")
        #expect(sheet.logo?.absoluteString == Self.logo)
    }

    @Test func completeFirstAnswerAsksNobodyElse() async throws {
        let http = Self.http(["complet.test": Self.meta(#""description": "En 2006…", "logo": "\#(Self.logo)""#)])
        _ = try #require(await Self.loader(http, hosts: ["complet.test", "autre.test"], server: Self.nas).sheet(for: Self.preview, within: 3))
        #expect(http.requests.map { $0.url.host() } == ["complet.test"])
    }

    @Test func theNASFillsWhatNoAddonKnows() async throws {
        let answer = #"{"description": "Résumé de TMDB.", "logo": "https://image.tmdb.org/t/p/original/l.png", "background": null}"#
        let http = Self.http(["addon.test": Self.meta(""), "192.168.1.20": answer])
        let sheet = try #require(await Self.loader(http, hosts: ["addon.test"], server: Self.nas).sheet(for: Self.preview, within: 3))
        #expect(sheet.name == "Primetime")
        #expect(sheet.description == "Résumé de TMDB.")
        #expect(sheet.logo?.absoluteString == "https://image.tmdb.org/t/p/original/l.png")
        #expect(http.requests.last?.url.absoluteString == "http://192.168.1.20:8787/tmdb/sheet/tt34206385.json?type=movie")
    }

    @Test func titleUnknownToTheAddonsStillGetsTheNASSheet() async throws {
        let http = Self.http(["addon.test": "404", "192.168.1.20": #"{"description": "Résumé de TMDB.", "logo": "https://image.tmdb.org/t/p/original/l.png"}"#])
        let sheet = try #require(await Self.loader(http, hosts: ["addon.test"], server: Self.nas).sheet(for: Self.preview, within: 3))
        #expect(sheet.description == "Résumé de TMDB.")
    }

    @Test func silentHelpersDoNotHoldTheSheet() async throws {
        let http = Self.http(["addon.test": Self.meta(#""runtime": "101 min""#)])  // autre addon et NAS muets
        let start = Date()
        let sheet = try #require(await Self.loader(http, hosts: ["addon.test", "muet.test"], server: Self.nas).sheet(for: Self.preview, within: 3))
        #expect(sheet.runtime == "101 min")
        #expect(Date().timeIntervalSince(start) < 2)
    }

    @Test func slowAddonsGiveNothingSoThatTheCallerCanAskAgain() async {
        let sheet = await Self.loader(Self.http([:]), hosts: ["muet.test"]).sheet(for: Self.preview, within: 0.2)
        #expect(sheet == nil)
    }

    @Test func failingHelpersAreHarmless() async throws {
        let http = Self.http(["addon.test": Self.meta(#""description": "En 2006…""#), "panne.test": nil, "192.168.1.20": nil])
        let sheet = try #require(await Self.loader(http, hosts: ["addon.test", "panne.test"], server: Self.nas).sheet(for: Self.preview, within: 3))
        #expect(sheet.description == "En 2006…")
        #expect(sheet.logo == nil)
    }

    @Test func aServiceTooOldIsNotAskedAgain() async {
        let http = Self.http(["192.168.1.20": "404"])
        let discovery = DiscoveryClient(http: http)
        #expect(await discovery.sheet(server: Self.nas, id: "tt34206385", type: "movie") == nil)
        #expect(await discovery.sheet(server: Self.nas, id: "tt0133093", type: "movie") == nil)
        #expect(http.requestCount == 1)
    }

    @Test func addressesFromTheNASAreChecked() {
        let json = #"{"description": "  ", "logo": "https://exemple.test/l.png", "background": "http://image.tmdb.org/b.jpg"}"#
        #expect(DiscoveryClient.parseSheet(Data(json.utf8), id: "tt1", type: "movie") == nil)
        #expect(DiscoveryClient.parseSheet(Data("[]".utf8), id: "tt1", type: "movie") == nil)
        #expect(DiscoveryClient.sheetURL(server: Self.nas, id: "../x", type: "movie") == nil)
    }
}
