import Foundation

/// Affiche de secours : certains addons donnent des affiches venant d'un service tiers (notes
/// incrustées, par exemple). S'il ne répond plus, l'affiche de Cinemeta (metahub) la remplace.
public enum PosterFallback {
    static let host = "images.metahub.space"

    public static func url(id: String, poster: URL?) -> URL? {
        let imdb = String(id.prefix { $0 != ":" })
        guard FilmographyClient.isIMDbID(imdb), poster?.host != host else { return nil }
        return URL(string: "https://\(host)/poster/medium/\(imdb)/img")
    }
}

/// Serveurs d'images qui ne répondent plus : après trois échecs de suite, on passe directement
/// à l'image de secours pendant quelques minutes, sans attendre un délai par affiche.
public struct HostHealth: Sendable {
    public static let pause: TimeInterval = 300
    static let limit = 3
    private var failures: [String: (count: Int, last: Date)] = [:]

    public init() {}

    public mutating func record(_ host: String, ok: Bool, at date: Date = Date()) {
        failures[host] = ok ? nil : ((failures[host]?.count ?? 0) + 1, date)
    }

    public func isDown(_ host: String, at date: Date = Date()) -> Bool {
        guard let entry = failures[host], entry.count >= Self.limit else { return false }
        return date.timeIntervalSince(entry.last) < Self.pause
    }
}
