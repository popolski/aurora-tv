import Foundation
import Testing
@testable import LanterneCore

@Suite("Bouton Menu du lecteur")
struct PlayerBackButtonTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    /// Lecteur simulé : applique l'action comme le fait l'app.
    func apply(_ action: PlayerBackAction, to s: inout PlayerBackState) {
        switch action {
        case .closePanel: s.panelOpen = false
        case .dismissUpNext: s.upNextVisible = false
        case .dismissStillWatching: s.stillWatchingPrompt = false
        case .cancelScrub: s.scrubbing = false
        case .dismissSkip: s.skipVisible = false
        case .hideChrome: s.chromeVisible = false
        case .none, .closePlayer: break
        }
    }

    @Test func afterAudioSettingsMenuClosesPanelThenBannerThenPlayer() {
        var button = PlayerBackButton()
        var state = PlayerBackState(screen: .playing, panelOpen: true, chromeVisible: true)
        var actions: [PlayerBackAction] = []
        for i in 0..<3 {
            let action = button.press(from: .remote, state: state, at: t0.addingTimeInterval(Double(i) * 2))
            apply(action, to: &state)
            actions.append(action)
        }
        #expect(actions == [.closePanel, .hideChrome, .closePlayer])
    }

    @Test(arguments: [[PlayerBackRoute.overlay, .remote], [.remote, .overlay]])
    func onePressDeliveredTwiceActsOnce(routes: [PlayerBackRoute]) {
        var button = PlayerBackButton()
        var state = PlayerBackState(screen: .playing, panelOpen: true, chromeVisible: false)
        let first = button.press(from: routes[0], state: state, at: t0)
        apply(first, to: &state)
        #expect(first == .closePanel)
        #expect(button.press(from: routes[1], state: state, at: t0.addingTimeInterval(0.05)) == .none)
    }

    @Test func quickSecondPressStillCountsAfterADuplicate() {
        var button = PlayerBackButton()
        var state = PlayerBackState(screen: .playing, panelOpen: true, chromeVisible: true)
        apply(button.press(from: .overlay, state: state, at: t0), to: &state)
        _ = button.press(from: .remote, state: state, at: t0.addingTimeInterval(0.05))
        #expect(button.press(from: .remote, state: state, at: t0.addingTimeInterval(0.4)) == .hideChrome)
    }

    @Test func otherRouteIsHonouredOnceTheDelayHasPassed() {
        var button = PlayerBackButton()
        var state = PlayerBackState(screen: .playing, panelOpen: true, chromeVisible: true)
        apply(button.press(from: .overlay, state: state, at: t0), to: &state)
        #expect(button.press(from: .remote, state: state, at: t0.addingTimeInterval(1)) == .hideChrome)
    }

    @Test func innermostElementIsClosedFirst() {
        func action(_ state: PlayerBackState) -> PlayerBackAction {
            var button = PlayerBackButton()
            return button.press(from: .remote, state: state, at: t0)
        }
        #expect(action(.init(screen: .playing, stillWatchingPrompt: true, panelOpen: true)) == .dismissStillWatching)
        #expect(action(.init(screen: .playing, upNextVisible: true, chromeVisible: true)) == .dismissUpNext)
        #expect(action(.init(screen: .playing, scrubbing: true, skipVisible: true, chromeVisible: true)) == .cancelScrub)
        #expect(action(.init(screen: .playing, skipVisible: true, chromeVisible: true)) == .dismissSkip)
    }

    @Test func loadingAndErrorScreensCloseThePlayer() {
        for screen in [PlayerBackState.Screen.starting, .problem] {
            var button = PlayerBackButton()
            #expect(button.press(from: .remote, state: .init(screen: screen, chromeVisible: true), at: t0) == .closePlayer)
        }
        // « Autre source… » ouvert depuis l'écran d'erreur : on revient d'abord à l'erreur.
        var button = PlayerBackButton()
        #expect(button.press(from: .overlay, state: .init(screen: .problem, panelOpen: true), at: t0) == .closePanel)
    }
}

@Suite("Source de secours")
struct SourceFallbackTests {
    let addon = makeAddon(id: "a", host: "a.example.com", resources: [.init(name: "stream")])

    func source(_ text: String, _ index: Int, url: String? = nil) -> RankedSource {
        let stream = StreamItem(source: .url(URL(string: url ?? "https://example.com/\(index).mkv")!), name: "A", description: text)
        return SourceRanker.analyze(stream, addon: addon, addonIndex: 0, indexInAddon: index, streamingServer: nil)
    }

    @Test func triesFollowingSourcesThenGivesUp() {
        let list = (0..<5).map { source("Movie 1080p VFF", $0) }
        var fallback = SourceFallback(preferredAudioLanguage: "fr")
        #expect(fallback.next(after: list[1], in: list)?.indexInAddon == 2)
        #expect(fallback.next(after: list[2], in: list)?.indexInAddon == 3)
        #expect(fallback.next(after: list[3], in: list) == nil, "deux essais automatiques au plus")
        #expect(fallback.attempts == 2)
    }

    @Test func goesBackToTheTopAfterTheLastSource() {
        let list = (0..<3).map { source("Movie 1080p VFF", $0) }
        var fallback = SourceFallback(preferredAudioLanguage: "fr")
        #expect(fallback.next(after: list[2], in: list)?.indexInAddon == 0)
    }

    @Test func neverReplacesFrenchWithAnotherLanguage() {
        var fallback = SourceFallback(preferredAudioLanguage: "fr")
        let vf = source("Movie 1080p VFF", 0), vost = source("Movie 1080p VOSTFR", 1)
        let english = source("Movie 2160p ENG", 2), multi = source("Movie 720p MULTi", 3)
        #expect(fallback.next(after: vf, in: [vf, vost, english, multi])?.indexInAddon == 3)
        var other = SourceFallback(preferredAudioLanguage: "fr")
        #expect(other.next(after: vf, in: [vf, vost, english]) == nil)
        var subtitled = SourceFallback(preferredAudioLanguage: "fr")
        #expect(subtitled.next(after: vost, in: [vost, english, vf])?.indexInAddon == 0, "VOSTFR : l'anglais seul est sauté")
    }

    @Test func skipsUncachedUnplayableAndIdenticalLinks() {
        let failed = source("[AD+] Movie 1080p VFF", 0)
        let sameLink = source("Movie 1080p VFF", 1, url: "https://example.com/0.mkv")
        let uncached = source("[AD download] Movie 1080p VFF", 2)
        let youtube = SourceRanker.analyze(StreamItem(source: .youtube("x"), description: "Movie VFF"), addon: addon,
                                           addonIndex: 0, indexInAddon: 3, streamingServer: nil)
        let good = source("Movie 720p VFF", 4)
        var fallback = SourceFallback(preferredAudioLanguage: "fr")
        #expect(fallback.next(after: failed, in: [failed, sameLink, uncached, youtube, good])?.indexInAddon == 4)
    }

    @Test func changesDebridServiceAfterTwoFailures() {
        // Abonnement expiré : tous les liens du même service échouent.
        let list = [source("[AD+] Movie 2160p VFF", 0), source("[AD+] Movie 1080p VFF", 1),
                    source("[AD+] Movie 720p VFF", 2), source("[TB+] Movie 720p VFF", 3)]
        var fallback = SourceFallback(preferredAudioLanguage: "fr")
        #expect(fallback.next(after: list[0], in: list)?.indexInAddon == 1)
        #expect(fallback.next(after: list[1], in: list)?.indexInAddon == 3)
    }

    @Test func manualChoiceGivesNewAttemptsButKeepsFailuresInMind() {
        let list = (0..<5).map { source("Movie 1080p VFF", $0) }
        var fallback = SourceFallback(preferredAudioLanguage: "fr")
        _ = fallback.next(after: list[0], in: list)
        _ = fallback.next(after: list[1], in: list)
        fallback.userActed()
        #expect(fallback.attempts == 0)
        #expect(fallback.next(after: list[4], in: list)?.indexInAddon == 2, "0 et 1 ont déjà échoué")
    }
}

@Suite("Lien annoncé hors cache")
struct UncachedLinkTests {
    func uncached(_ text: String) -> Bool {
        StreamTraitsParser.parse(StreamItem(source: .url(URL(string: "https://e.com/x")!), name: text)).debridUncached
    }

    @Test func recognisesAddonLabels() {
        for text in ["[RD download] Torrentio\n4k", "[AD download] Movie", "[TB⬇️] Comet 1080p", "[RD ⏳] MediaFusion", "RD ⏳ 1080p", "Movie (uncached)"] {
            #expect(uncached(text), "\(text)")
        }
    }

    @Test func ignoresCachedAndOrdinaryLinks() {
        for text in ["[RD+] Torrentio 4k", "[AD⚡] Comet", "⚡ Les Évadés\nFrenchio", "Movie.2026.1080p.WEB-DL", "⏳ 2h10 · 1080p", "⬇️ 4,2 Go", "Movie WEB-DL ⬇️ 4,2 Go"] {
            #expect(!uncached(text), "\(text)")
        }
    }
}

@Suite("Source de l'épisode suivant")
struct NextEpisodeChoiceTests {
    let addon = makeAddon(id: "a", host: "a.example.com", resources: [.init(name: "stream")])

    func source(_ text: String, _ index: Int, group: String?) -> RankedSource {
        var stream = StreamItem(source: .url(URL(string: "https://example.com/\(index).mkv")!), name: "A", description: text)
        stream.behaviorHints.bingeGroup = group
        return SourceRanker.analyze(stream, addon: addon, addonIndex: 0, indexInAddon: index, streamingServer: nil)
    }

    @Test func sameGroupFirstUnlessItIsNotReady() {
        let ranker = SourceRanker(preferences: SourcePreferences())
        let best = source("[RD+] S01E02 2160p VFF", 0, group: "x")
        let same = source("[RD+] S01E02 1080p VFF", 1, group: "g")
        let sameUncached = source("[RD download] S01E02 1080p VFF", 2, group: "g")
        #expect(ranker.nextEpisodeChoice([best, same], bingeGroup: "g")?.indexInAddon == 1)
        #expect(ranker.nextEpisodeChoice([best, sameUncached], bingeGroup: "g")?.indexInAddon == 0)
        #expect(ranker.nextEpisodeChoice([best, same], bingeGroup: nil)?.indexInAddon == 0)
    }
}
