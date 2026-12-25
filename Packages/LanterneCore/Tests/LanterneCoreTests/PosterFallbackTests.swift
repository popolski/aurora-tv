import Foundation
import Testing
@testable import LanterneCore

@Suite("Affiche de secours")
struct PosterFallbackTests {
    let service = URL(string: "https://affiches.example/tt0111161.jpg")!

    @Test func metahubReplacesAnotherPosterService() {
        let expected = "https://images.metahub.space/poster/medium/tt0111161/img"
        #expect(PosterFallback.url(id: "tt0111161", poster: service)?.absoluteString == expected)
        #expect(PosterFallback.url(id: "tt0111161", poster: nil)?.absoluteString == expected)
        #expect(PosterFallback.url(id: "tt0111161:1:2", poster: service)?.absoluteString == expected)
    }

    @Test func nothingToTryForMetahubItselfOrOtherIdentifiers() {
        #expect(PosterFallback.url(id: "tt0111161", poster: URL(string: "https://images.metahub.space/poster/small/tt0111161/img")) == nil)
        #expect(PosterFallback.url(id: "kitsu:42", poster: service) == nil)
        #expect(PosterFallback.url(id: "tt/../x", poster: nil) == nil)
    }

    @Test func aSilentServiceIsSkippedForAWhileThenTriedAgain() {
        var health = HostHealth()
        let now = Date(timeIntervalSince1970: 1_000)
        for _ in 0..<2 { health.record("a", ok: false, at: now) }
        #expect(!health.isDown("a", at: now))
        health.record("a", ok: true, at: now)
        for _ in 0..<2 { health.record("a", ok: false, at: now) }
        #expect(!health.isDown("a", at: now))
        health.record("a", ok: false, at: now)
        #expect(health.isDown("a", at: now))
        #expect(!health.isDown("b", at: now))
        #expect(!health.isDown("a", at: now.addingTimeInterval(HostHealth.pause + 1)))
    }
}
