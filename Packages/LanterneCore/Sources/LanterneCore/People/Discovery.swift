import Foundation

/// Titre proposé par la découverte (TMDB via le service du NAS).
public struct DiscoveryItem: Sendable, Hashable, Identifiable {
    /// Identifiant IMDb, ou `aurora:…` pour un titre lu depuis la playlist (`PlaylistAddon`).
    public var imdbID: String
    public var type: String
    public var title: String
    public var year: Int?
    public var poster: URL?
    public var background: URL?
    public var id: String { imdbID }

    public var meta: MetaItem {
        MetaItem(id: imdbID, type: type, name: title, poster: poster, background: background,
                 releaseInfo: year.map(String.init))
    }
}

/// Découverte servie par le NAS (clé TMDB de l'utilisateur, jamais dans l'app) :
/// recommandations (« Parce que vous avez regardé… ») et collections (sagas TMDB).
/// Les réponses sont des données non fiables : identifiants IMDb et adresses d'images
/// TMDB (HTTPS) vérifiés un par un.
public actor DiscoveryClient {
    private let http: any HTTPClient
    private var recommendationsCache: [String: [DiscoveryItem]] = [:]
    private var collectionCache: [String: Saga?] = [:]
    private var creditsCache: [String: [CastMember]] = [:]

    private var sheetCache: [String: MetaItem?] = [:]
    /// Service éteint ou trop ancien pour donner des fiches : inutile de l'attendre à chaque titre.
    private var sheetsPausedUntil: Date?

    private var recentCache: [String: (at: Date, items: [DiscoveryItem])] = [:]

    public init(http: any HTTPClient) { self.http = http }

    public static func recommendationsURL(server: URL, id: String, type: String) -> URL? {
        titleURL(server: server, kind: "recommendations", id: id, type: type)
    }

    private static func titleURL(server: URL, kind: String, id: String, type: String) -> URL? {
        guard FilmographyClient.isIMDbID(id) else { return nil }
        let base = server.appendingPathComponent("tmdb").appendingPathComponent(kind).appendingPathComponent("\(id).json")
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "type", value: type == ContentType.series ? "series" : "movie")]
        return components?.url
    }

    /// « Ajoutés dernièrement » : réponse du NAS, qui lit la liste M3U de l'utilisateur.
    public enum RecentAdditions: Sendable, Equatable {
        case items([DiscoveryItem])
        /// Pas de liste sur le NAS, ou service trop ancien : la catégorie n'est pas proposée.
        case notConfigured
        case unreachable
    }

    public static func recentURL(server: URL, type: String) -> URL? {
        let base = server.appendingPathComponent("playlist").appendingPathComponent("recent.json")
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "type", value: type == ContentType.series ? "series" : "movie")]
        return components?.url
    }

    public func recent(server: URL, type: String) async -> RecentAdditions {
        let key = "\(server.absoluteString)|\(type)"
        if let cached = recentCache[key], Date().timeIntervalSince(cached.at) < 900 { return .items(cached.items) }
        guard let url = Self.recentURL(server: server, type: type),
              let response = try? await http.send(HTTPRequest(url: url, timeout: 10, maxBytes: 512 * 1024)) else {
            return .unreachable
        }
        switch response.status {
        case 200:
            let items = Self.parseRecent(response.data, server: server).filter { $0.type == type }
            // Liste vide : le NAS est peut-être encore en train de la lire, on redemandera.
            if !items.isEmpty { recentCache[key] = (Date(), items) }
            return .items(items)
        case 404, 503: return .notConfigured
        default: return .unreachable
        }
    }

    public static func collectionURL(server: URL, id: String) -> URL? {
        guard FilmographyClient.isIMDbID(id) else { return nil }
        return server.appendingPathComponent("tmdb").appendingPathComponent("collection").appendingPathComponent("\(id).json")
    }

    public func recommendations(server: URL, id: String, type: String) async -> [DiscoveryItem] {
        let key = "\(type):\(id)"
        if let cached = recommendationsCache[key] { return cached }
        guard let url = Self.recommendationsURL(server: server, id: id, type: type),
              let data = await fetch(url) else { return [] }
        let items = Self.parseRecommendations(data)
        recommendationsCache[key] = items
        return items
    }

    /// Réalisation et distribution avec photos ; vide si le NAS ne sait pas répondre.
    public func credits(server: URL, id: String, type: String) async -> [CastMember] {
        let key = "\(type):\(id)"
        if let cached = creditsCache[key] { return cached }
        guard let url = Self.titleURL(server: server, kind: "credits", id: id, type: type),
              let data = await fetch(url) else { return [] }
        let people = CastMember.parse(data)
        creditsCache[key] = people
        return people
    }

    public static func sheetURL(server: URL, id: String, type: String) -> URL? {
        titleURL(server: server, kind: "sheet", id: id, type: type)
    }

    /// Résumé, logo et image de fond selon TMDB ; `nil` si le NAS n'a rien à ajouter.
    public func sheet(server: URL, id: String, type: String) async -> MetaItem? {
        let key = "\(type):\(id)"
        if let cached = sheetCache[key] { return cached }
        guard (sheetsPausedUntil ?? .distantPast) < Date(), let url = Self.sheetURL(server: server, id: id, type: type) else { return nil }
        let start = Date()
        let response: HTTPResponse
        do {
            response = try await http.send(HTTPRequest(url: url, timeout: 8, maxBytes: 128 * 1024))
        } catch {
            if !Task.isCancelled {
                sheetsPausedUntil = Date().addingTimeInterval(300)
            } else if Date().timeIntervalSince(start) >= 2 {
                // Abandonnée après une vraie attente ; sinon c'est l'utilisateur qui est passé au titre suivant.
                sheetsPausedUntil = Date().addingTimeInterval(20)
            }
            return nil
        }
        // 404 : service d'avant le build 113 (un titre inconnu donne une fiche vide).
        if response.status == 404 || response.status == 503 { sheetsPausedUntil = Date().addingTimeInterval(1800) }
        guard response.status == 200 else { return nil }
        let sheet = Self.parseSheet(response.data, id: id, type: type)
        sheetCache[key] = .some(sheet)
        return sheet
    }

    /// Fiche partielle (ni nom ni affiche), ou `nil` si elle n'apporte rien.
    public static func parseSheet(_ data: Data, id: String, type: String) -> MetaItem? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let text = (object["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let sheet = MetaItem(id: id, type: type, name: "", background: image(object["background"]), logo: image(object["logo"]),
                             description: text.isEmpty ? nil : String(text.prefix(4000)))
        return sheet.description == nil && sheet.logo == nil && sheet.background == nil ? nil : sheet
    }

    public func collection(server: URL, id: String) async -> Saga? {
        if let cached = collectionCache[id] { return cached }
        guard let url = Self.collectionURL(server: server, id: id) else { return nil }
        // 404 = pas de collection (réponse gardée) ; autre échec : on réessaiera.
        let request = HTTPRequest(url: url, timeout: 20, maxBytes: 512 * 1024)
        guard let response = try? await http.send(request) else { return nil }
        if response.status == 404 { collectionCache[id] = .some(nil); return nil }
        guard response.status == 200 else { return nil }
        let saga = Self.parseCollection(response.data)
        collectionCache[id] = .some(saga)
        return saga
    }

    private func fetch(_ url: URL) async -> Data? {
        let request = HTTPRequest(url: url, timeout: 20, maxBytes: 512 * 1024)
        guard let response = try? await http.send(request), response.status == 200 else { return nil }
        return response.data
    }

    static func image(_ value: Any?) -> URL? {
        guard let string = value as? String, let url = URL(string: string), url.scheme == "https",
              url.host == "image.tmdb.org" else { return nil }
        return url
    }

    public static func parseRecommendations(_ data: Data) -> [DiscoveryItem] { parse(data, playlistServer: nil) }

    /// Ajouts récents : fiches IMDb, et titres sans fiche lus depuis la playlist.
    public static func parseRecent(_ data: Data, server: URL) -> [DiscoveryItem] { parse(data, playlistServer: server) }

    private static func parse(_ data: Data, playlistServer: URL?) -> [DiscoveryItem] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = object["items"] as? [[String: Any]] else { return [] }
        var seen = Set<String>()
        return items.compactMap { raw in
            guard let title = raw["title"] as? String, !title.isEmpty else { return nil }
            let imdb: String
            var poster = image(raw["poster"])
            if let id = raw["imdb"] as? String, FilmographyClient.isIMDbID(id) {
                imdb = id
            } else if let server = playlistServer, let id = raw["id"] as? String, PlaylistAddon.owns(id) {
                imdb = id
                // Affiche relayée par le NAS, jamais une adresse choisie par la réponse.
                let path = "/playlist/image/\(id).jpg"
                poster = raw["poster"] as? String == path
                    ? URL(string: server.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path) : nil
            } else {
                return nil
            }
            guard seen.insert(imdb).inserted else { return nil }
            let type = (raw["type"] as? String) == ContentType.series ? ContentType.series : ContentType.movie
            return DiscoveryItem(imdbID: imdb, type: type, title: String(title.prefix(200)),
                                 year: raw["year"] as? Int, poster: poster, background: image(raw["background"]))
        }
    }

    public static func parseCollection(_ data: Data) -> Saga? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let parts = object["parts"] as? [[String: Any]] else { return nil }
        let name = (object["name"] as? String).map { String($0.prefix(200)) } ?? "Saga"
        var seen = Set<String>()
        let sagaParts: [SagaPart] = parts.compactMap { raw in
            guard let imdb = raw["imdb"] as? String, FilmographyClient.isIMDbID(imdb), seen.insert(imdb).inserted,
                  let title = raw["title"] as? String, !title.isEmpty else { return nil }
            return SagaPart(imdbID: imdb, title: String(title.prefix(200)), year: raw["year"] as? Int,
                            ordinal: nil, isSeries: false)
        }
        guard sagaParts.count >= 2 else { return nil }
        // Ordre du NAS (date de sortie), conservé.
        return Saga(name: name, wikidataID: "", parts: sagaParts)
    }
}

/// Personne trouvée par la recherche (Wikidata, sans clé).
public struct PersonHit: Sendable, Hashable, Identifiable {
    public var wikidataID: String
    public var name: String
    public var description: String?
    public var id: String { wikidataID }
}

/// Recherche de personnes du cinéma par leur nom (API de recherche de Wikidata,
/// `wbsearchentities`) ; seules les descriptions qui évoquent le cinéma ou la télévision
/// sont gardées (acteur, réalisatrice, scénariste…).
public enum PeopleSearch {
    public static let endpoint = URL(string: "https://www.wikidata.org/w/api.php")!

    public static func requestURL(query: String) -> URL? {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 3, text.count <= 80 else { return nil }
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "action", value: "wbsearchentities"), URLQueryItem(name: "search", value: text),
            URLQueryItem(name: "language", value: "fr"), URLQueryItem(name: "uselang", value: "fr"),
            URLQueryItem(name: "type", value: "item"), URLQueryItem(name: "limit", value: "20"),
            URLQueryItem(name: "format", value: "json"),
        ]
        return components?.url
    }

    static let screenWords = ["acteur", "actrice", "réalisat", "cinéaste", "comédien", "comédienne", "scénariste",
                              "metteur en scène", "metteuse en scène", "humoriste", "doubleur", "doubleuse",
                              "actor", "actress", "director", "filmmaker", "screenwriter", "comedian"]

    public static func parse(_ data: Data) -> [PersonHit] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = object["search"] as? [[String: Any]] else { return [] }
        return results.compactMap { raw in
            guard let id = raw["id"] as? String, FilmographyClient.isEntityID(id),
                  let label = raw["label"] as? String, !label.isEmpty,
                  let description = raw["description"] as? String else { return nil }
            let lower = description.lowercased()
            guard screenWords.contains(where: lower.contains) else { return nil }
            return PersonHit(wikidataID: id, name: String(label.prefix(120)), description: String(description.prefix(160)))
        }
    }
}
