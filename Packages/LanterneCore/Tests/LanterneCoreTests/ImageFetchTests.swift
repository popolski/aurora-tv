import Foundation
import Testing
@testable import LanterneCore

@Suite("Chargement des affiches")
struct ImageFetchTests {
    /// Réponses servies dans l'ordre ; retient si le cache était autorisé à chaque essai.
    actor Script {
        var steps: [Result<(Data, Int), NetworkError>]
        var ignoredCache: [Bool] = []
        init(_ steps: [Result<(Data, Int), NetworkError>]) { self.steps = steps }
        func next(_ ignoringCache: Bool) throws -> (Data, Int) {
            ignoredCache.append(ignoringCache)
            return try steps.removeFirst().get()
        }
    }

    func run(_ script: Script) async -> ImageFetch.Outcome<String> {
        await ImageFetch.run(retryDelay: 0, fetch: { try await script.next($0) },
                             decode: { String(data: $0, encoding: .utf8).flatMap { $0 == "html" ? nil : $0 } })
    }

    let ok: Result<(Data, Int), NetworkError> = .success((Data("affiche".utf8), 200))

    @Test func firstAttemptMayUseTheCache() async {
        let script = Script([ok])
        #expect(await run(script) == .image("affiche"))
        #expect(await script.ignoredCache == [false])
    }

    @Test(arguments: [404, 503])
    func badAnswerIsAskedAgainWithoutTheCache(status: Int) async {
        // Une erreur gardée dans le cache disque était resservie indéfiniment.
        let script = Script([.success((Data(), status)), ok])
        #expect(await run(script) == .image("affiche"))
        #expect(await script.ignoredCache == [false, true])
    }

    @Test func networkErrorAndUnreadableImageAreRetried() async {
        #expect(await run(Script([.failure(.timeout), ok])) == .image("affiche"))
        #expect(await run(Script([.success((Data("html".utf8), 200)), ok])) == .image("affiche"))
    }

    @Test func missingImageIsNotAFailure() async {
        #expect(await run(Script([.success((Data(), 404)), .success((Data(), 404))])) == .missing)
        #expect(await run(Script([.success((Data(), 503)), .success((Data(), 503))])) == .failed("HTTP 503"))
        #expect(await run(Script([.success((Data("html".utf8), 200)), .success((Data("html".utf8), 200))])) == .failed("image illisible"))
    }
}
