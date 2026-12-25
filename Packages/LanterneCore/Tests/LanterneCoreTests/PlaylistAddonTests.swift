import Foundation
import Testing
@testable import LanterneCore

@Suite("Titres lus depuis la playlist")
struct PlaylistAddonTests {
    let server = URL(string: "http://192.168.1.20:8787")!

    @Test func onlyAnswersForItsOwnTitles() {
        let addon = PlaylistAddon.descriptor(server: server)
        #expect(addon.manifest.supports(resource: "stream", type: "movie", id: "aurora:m10"))
        #expect(addon.manifest.supports(resource: "meta", type: "series", id: "aurora:s42"))
        #expect(addon.manifest.supports(resource: "stream", type: "series", id: "aurora:s42:1:3"))
        #expect(!addon.manifest.supports(resource: "stream", type: "movie", id: "tt0133093"))
        #expect(!addon.manifest.supports(resource: "subtitles", type: "movie", id: "aurora:m10"))
        #expect(addon.manifest.catalogs.isEmpty)
    }

    @Test func requestsGoToTheNAS() throws {
        let addon = PlaylistAddon.descriptor(server: URL(string: "http://192.168.1.20:8787/")!)
        let url = try AddonURLBuilder.url(for: .stream(type: "series", id: "aurora:s42:1:3"), transportURL: addon.transportURL)
        #expect(url.absoluteString == "http://192.168.1.20:8787/playlist/addon/stream/series/aurora%3As42%3A1%3A3.json")
    }

    @Test func recognisesItsIdentifiers() {
        #expect(PlaylistAddon.owns("aurora:m10"))
        #expect(PlaylistAddon.owns("aurora:s42:1:3"))
        for id in ["tt0133093", "aurora:", "aurora:x1", "aurora:m", "aurora:m1/../x", "aurora:m１"] {
            #expect(!PlaylistAddon.owns(id), "\(id)")
        }
    }

    @Test func recentTitlesWithoutIMDbSheet() {
        let json = #"""
        {"items": [
          {"imdb": "tt40571622", "type": "movie", "title": "Les vacances de Golo & Ritchie", "year": 2026, "poster": null},
          {"imdb": null, "id": "aurora:m10", "type": "movie", "title": "Jamel Show", "year": 1999, "poster": "/playlist/image/aurora:m10.jpg"},
          {"imdb": null, "id": "aurora:m11", "type": "movie", "title": "Affiche ailleurs", "poster": "http://exemple.test/a.jpg"},
          {"imdb": null, "id": "../x", "type": "movie", "title": "Piège"},
          {"imdb": null, "type": "movie", "title": "Sans identifiant"}]}
        """#
        let items = DiscoveryClient.parseRecent(Data(json.utf8), server: server)
        #expect(items.map(\.id) == ["tt40571622", "aurora:m10", "aurora:m11"])
        #expect(items[1].poster?.absoluteString == "http://192.168.1.20:8787/playlist/image/aurora:m10.jpg")
        #expect(items[2].poster == nil)
        // Les autres listes (recommandations) restent limitées aux fiches IMDb.
        #expect(DiscoveryClient.parseRecommendations(Data(json.utf8)).map(\.id) == ["tt40571622"])
    }

    @Test func sourceFromTheNASIsPlayable() throws {
        let json = #"""
        {"name": "Playlist 1080p", "description": "Jamel Show FHD 1999",
         "url": "http://192.168.1.20:8787/playlist/play/aurora:m10/10.mkv",
         "behaviorHints": {"notWebReady": true, "bingeGroup": "aurora-playlist-aurora:m10", "filename": "Jamel Show FHD 1999.mkv"}}
        """#
        let stream = try JSONDecoder().decode(StreamItem.self, from: Data(json.utf8))
        let source = SourceRanker.analyze(stream, addon: PlaylistAddon.descriptor(server: server), addonIndex: 0, indexInAddon: 0, streamingServer: nil)
        #expect(AvailabilityChecker.isReady(source, hideCam: true))
        #expect(source.traits.resolution == .fhd1080)
        #expect(source.playability.playable?.url.path == "/playlist/play/aurora:m10/10.mkv")
    }

    @Test func neverSentToTheStremioAccount() {
        func item(_ id: String) -> LibraryItem {
            LibraryItem(id: id, type: "movie", name: "Titre")
        }
        #expect(item("tt0133093").shouldSync())
        #expect(!item("aurora:m10").shouldSync())
    }

    @Test func tailscaleNamesAreLocal() {
        #expect(URLPolicy.isLocalHost("nas.tail1234.ts.net"))
        #expect(URLPolicy.isLocalHost("nas_salon"))
        #expect(!URLPolicy.isLocalHost("exemple.com"))
        #expect(!URLPolicy.isLocalHost("evil-ts.net"))
    }
}
